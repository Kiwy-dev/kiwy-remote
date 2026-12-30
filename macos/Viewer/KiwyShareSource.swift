import AppKit
import ScreenCaptureKit
import WebRTC

/// Explicitly authorized display or single-window capture for one assistance session.
/// This source never reads keyboard input, microphone, clipboard, or system audio.
@MainActor
final class KiwyShareSource {
    enum Target: Hashable {
        case display(CGDirectDisplayID)
        case window(CGWindowID)
    }

    private var generation = 0
    private var profile = PairVideo.automatic
    private var dimensions = (width:0,height:0)
    private(set) var target: Target?
    var selectedDisplay: CGDirectDisplayID? {
        guard case let .display(id) = target else {return nil}
        return id
    }
    var displayLimit:Int {
        let screens=NSScreen.screens
        if let id=selectedDisplay {
            return PairVideo.screenLimit(screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id
            })
        }
        // An independent window can span or move between displays during capture.
        return screens.map {PairVideo.screenLimit($0)}.min() ?? 60
    }
    var deliveringFrames:Bool {output?.live == true}
    private var active: SCStream?
    private var video: RTCVideoTrack?
    private var source: RTCVideoSource?
    private var onEnded: (() -> Void)?
    private var output: ShareFrames?
    private var chooser: NSAlert?
    private let queue = DispatchQueue(label:"dev.kiwy.remote.assistance.screen",qos:.userInitiated)

    init() {}

    private static func content() async throws -> SCShareableContent {
        try Task.checkCancellation()
        do {
            return try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        } catch {
            try Task.checkCancellation()
            throw AlertMessage("No se pudo consultar la pantalla. Revisa Grabación de pantalla en Privacidad y seguridad y vuelve a abrir Kiwy.")
        }
    }

    private static func displayName(_ display: SCDisplay) -> String {
        let label=NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==display.displayID
        }?.localizedName ?? "Monitor"
        return "\(label) · \(display.width) × \(display.height)"
    }

    private static func windowName(_ window: SCWindow) -> String? {
        guard window.isOnScreen,window.windowLayer==0,
              window.frame.width.isFinite,window.frame.height.isFinite,
              window.frame.width>=48,window.frame.height>=32,
              let app=window.owningApplication,app.processID != getpid(),
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {return nil}
        let name=app.applicationName.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty else {return nil}
        let title=(window.title ?? "").split(whereSeparator: { $0.isNewline }).joined(separator:" ")
            .trimmingCharacters(in:.whitespaces)
        return title.isEmpty || title==name ? name : "\(name) · \(title.prefix(120))"
    }

    static func targets() async throws -> [(target: Target, title: String)] {
        let available=try await content()
        try Task.checkCancellation()
        let primary=CGMainDisplayID()
        var result:[(target: Target, title: String)]=[]
        for display in available.displays where display.width>=2 && display.height>=2 {
            let label=displayName(display)
            if display.displayID==primary {
                result.insert((.display(primary),"Pantalla principal · \(label)"),at:0)
            } else {
                result.append((.display(display.displayID),"Pantalla · \(label)"))
            }
        }
        for window in available.windows {
            if let label=windowName(window) {
                result.append((.window(window.windowID),label))
            }
        }
        return result
    }

    private func chooseDisplay(_ available: SCShareableContent, control: Bool, ticket: Int) throws -> Target {
        let choices=available.displays.filter { $0.width>=2 && $0.height>=2 }
        guard !choices.isEmpty else {throw AlertMessage("Conecta una pantalla y vuelve a intentarlo.")}
        let prompt=NSAlert()
        prompt.messageText="¿Compartir esta pantalla?"
        prompt.informativeText="El otro equipo verá todo el monitor seleccionado, incluidas las notificaciones. Cierra primero cualquier contenido privado. Esta asistencia solo transmite imagen, sin audio ni control remoto."
        if control {
            prompt.messageText="¿Compartir pantalla y permitir el control?"
            prompt.informativeText="El otro equipo verá el monitor elegido y podrá usar el mouse y el teclado de esta Mac. Podrá abrir apps, modificar archivos y ver tus notificaciones. Cierra el contenido privado. Para volver a solo imagen, pulsa Retirar control en la barra de menús."
        }
        let picker=NSPopUpButton(frame:NSRect(x:0,y:0,width:328,height:32),pullsDown:false)
        picker.setAccessibilityLabel("Pantalla que deseas compartir")
        for (i,display) in choices.enumerated() {
            picker.addItem(withTitle:"\(i+1). \(Self.displayName(display))")
            if display.displayID==CGMainDisplayID() {picker.selectItem(at:i)}
        }
        prompt.accessoryView=picker
        prompt.addButton(withTitle:"Cancelar")
        prompt.addButton(withTitle:control ? "Compartir y permitir control":"Compartir pantalla")
        chooser=prompt
        let choice=prompt.runModal()
        if chooser === prompt {chooser=nil}
        try Task.checkCancellation()
        guard ticket==generation,choice == .alertSecondButtonReturn,choices.indices.contains(picker.indexOfSelectedItem) else {
            throw CancellationError()
        }
        return .display(choices[picker.indexOfSelectedItem].displayID)
    }

    func start(factory: RTCPeerConnectionFactory, control:Bool=false, target:Target?=nil,
               onEnded: @escaping () -> Void) async throws -> RTCVideoTrack {
        stop()
        let ticket=generation
        let available=try await Self.content()
        try Task.checkCancellation()
        guard ticket==generation else {throw CancellationError()}
        let choice=try target ?? chooseDisplay(available,control:control,ticket:ticket)
        if control,case .window=choice {throw AlertMessage("Una ventana solo se puede compartir en modo de vista.")}
        let source=factory.videoSource(forScreenCast:true)
        let track=factory.videoTrack(with:source,trackId:"screen-"+UUID().uuidString)
        self.source=source
        self.video=track
        self.onEnded=onEnded
        do {
            try await capture(choice,in:available,ticket:ticket)
            return track
        } catch {
            if ticket==generation {stop()}
            throw error
        }
    }

    /// Replace only the local capture. The negotiated WebRTC track stays attached.
    func switchTarget(_ target: Target) async throws {
        guard let current=self.target,active != nil else {throw CancellationError()}
        guard target != current else {return}
        generation+=1
        let ticket=generation
        let previous=detach()
        do {
            try await previous?.stopCapture()
            guard ticket==generation else {throw CancellationError()}
            let available=try await Self.content()
            try Task.checkCancellation()
            guard ticket==generation else {throw CancellationError()}
            try await capture(target,in:available,ticket:ticket)
        } catch {
            if ticket==generation {stop()}
            throw error
        }
    }

    private func capture(_ choice: Target, in available: SCShareableContent, ticket: Int) async throws {
        guard let source,let video,ticket==generation else {throw CancellationError()}
        let filter:SCContentFilter
        let width:Int,height:Int
        let config=SCStreamConfiguration()
        switch choice {
        case .display(let id):
            guard let display=available.displays.first(where: {$0.displayID==id && $0.width>=2 && $0.height>=2}) else {
                throw AlertMessage("La pantalla seleccionada ya no está disponible.")
            }
            filter=SCContentFilter(display:display,excludingWindows:[])
            width=display.width
            height=display.height
        case .window(let id):
            guard let window=available.windows.first(where: {$0.windowID==id}),Self.windowName(window) != nil else {
                throw AlertMessage("La ventana ya no está disponible. Elige otra ventana para compartir.")
            }
            filter=SCContentFilter(desktopIndependentWindow:window)
            width=Int(window.frame.width)
            height=Int(window.frame.height)
            if #available(macOS 14.0,*) {
                config.ignoreShadowsSingleWindow=true
                config.preservesAspectRatio=true
            }
        }
        configure(config,profile,width,height)
        let frames=ShareFrames(source:source) { [weak self] in
            Task { @MainActor in
                guard let self,self.generation==ticket else{return}
                let ended=self.onEnded
                self.stop()
                ended?()
            }
        }
        let stream=SCStream(filter:filter,configuration:config,delegate:frames)
        try stream.addStreamOutput(frames,type:.screen,sampleHandlerQueue:queue)
        active=stream;output=frames
        do {
            try await stream.startCapture()
            try Task.checkCancellation()
            guard ticket==generation else {throw CancellationError()}
            dimensions=(width,height)
            target=choice
            video.isEnabled=true
        } catch {
            if generation != ticket {try? await stream.stopCapture()}
            throw error
        }
    }

    private func configure(_ config:SCStreamConfiguration, _ value:PairVideo, _ width:Int, _ height:Int) {
        let size=value.fit(width,height)
        config.width=size.width
        config.height=size.height
        config.minimumFrameInterval=CMTime(value:1,timescale:value.macFPS)
        config.queueDepth=3
        config.showsCursor=true
        config.capturesAudio=false
        config.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    }
    func applyVideo(_ value:PairVideo) async throws {
        guard let stream=active,let target else {throw CancellationError()}
        guard value != profile else {return}
        let ticket=generation
        let config=SCStreamConfiguration()
        if #available(macOS 14.0,*),case .window=target {
            config.ignoreShadowsSingleWindow=true
            config.preservesAspectRatio=true
        }
        configure(config,value,dimensions.width,dimensions.height)
        try await stream.updateConfiguration(config)
        guard ticket==generation,stream===active,!Task.isCancelled else {throw CancellationError()}
        profile=value
    }

    private func detach() -> SCStream? {
        target=nil
        output?.disable()
        video?.isEnabled=false
        let previous=active
        if let output {try? previous?.removeStreamOutput(output,type:.screen)}
        active=nil;output=nil
        return previous
    }

    func stop() {
        generation+=1
        if let chooser,NSApp.modalWindow === chooser.window {NSApp.abortModal()}
        detach()?.stopCapture(completionHandler:{ _ in })
        profile = .automatic
        video=nil;source=nil;onEnded=nil
    }
    deinit {
        output?.disable()
        active?.stopCapture(completionHandler:{ _ in })
    }
}

private final class ShareFrames:NSObject,SCStreamOutput,SCStreamDelegate {
    private struct Sample {
        let buffer: CVPixelBuffer
        let timestamp: Int64
    }
    private enum Action {
        case skip
        case invalidate
        case send(CVPixelBuffer)
    }

    private let ended:()->Void
    private let lock=NSLock()
    private let mailbox:LatestFrameMailbox<Sample>
    private let health:Health
    private var enabled=true
    private var lastImage: CVPixelBuffer?
    private var lastTimestamp: Int64 = 0
    private final class Health {
        private let lock=NSLock()
        private var last:TimeInterval?
        var delivered:TimeInterval? {
            get {lock.withLock {last}}
            set {lock.withLock {last=newValue}}
        }
    }
    var live:Bool {
        lock.lock();defer{lock.unlock()}
        guard enabled,lastImage != nil,let delivered=health.delivered else{return false}
        return ProcessInfo.processInfo.systemUptime-delivered < 5
    }

    init(source:RTCVideoSource, ended:@escaping ()->Void) {
        self.ended=ended
        let health=Health()
        self.health=health
        let capturer=RTCVideoCapturer(delegate:source)
        self.mailbox=LatestFrameMailbox(label:"dev.kiwy.remote.assistance.frames") { sample in
            let frame=RTCVideoFrame(buffer:RTCCVPixelBuffer(pixelBuffer:sample.buffer),rotation:._0,timeStampNs:sample.timestamp)
            source.capturer(capturer,didCapture:frame)
            health.delivered=ProcessInfo.processInfo.systemUptime
        }
    }
    func disable() {
        lock.lock()
        enabled=false
        lastImage=nil
        lock.unlock()
        mailbox.disable()
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) {disable();ended()}
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType) {
        guard type == .screen,sampleBuffer.isValid,
              let details=CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let raw=details.first?[.status] as? Int else{return}
        let timestamp=CMTimeConvertScale(sampleBuffer.presentationTimeStamp,timescale:1_000_000_000,method:.default)
        guard timestamp.isNumeric else{return}
        lock.lock()
        let action=nextFrame(sampleBuffer,raw,timestamp.value)
        lock.unlock()
        switch action {
        case .skip:
            break
        case .invalidate:
            mailbox.invalidate()
            health.delivered=nil
        case .send(let buffer):
            mailbox.submit(Sample(buffer:buffer,timestamp:timestamp.value))
        }
    }
    private func nextFrame(_ sampleBuffer:CMSampleBuffer,_ raw:Int,_ timestamp:Int64)->Action {
        guard enabled else{return .skip}
        switch SCFrameStatus(rawValue:raw) {
        case .complete,.started:
            lastImage=sampleBuffer.imageBuffer
        case .idle:
            // A viewer joining a still desktop needs an image after negotiation.
            guard timestamp - lastTimestamp >= 1_000_000_000 else{return .skip}
        default:
            lastImage=nil
            return .invalidate
        }
        guard let buffer=lastImage else{return .skip}
        lastTimestamp=timestamp
        return .send(buffer)
    }
}
