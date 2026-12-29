import AppKit
import ScreenCaptureKit
import WebRTC

/// Explicitly authorized display capture for one assistance session.
/// This source never reads keyboard input, microphone, clipboard, or system audio.
@MainActor
final class KiwyShareSource {
    private var generation = 0
    private(set) var selectedDisplay: CGDirectDisplayID?
    var deliveringFrames:Bool {output?.live == true}
    private var active: SCStream?
    private var video: RTCVideoTrack?
    private var output: ShareFrames?
    private var chooser: NSAlert?
    private let queue = DispatchQueue(label:"dev.kiwy.remote.assistance.screen",qos:.userInitiated)

    init() {}

    func start(factory: RTCPeerConnectionFactory, control:Bool=false, onEnded: @escaping () -> Void) async throws -> RTCVideoTrack {
        stop()
        let ticket=generation
        try Task.checkCancellation()
        let available:SCShareableContent
        do {
            available=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        } catch {
            throw AlertMessage("No se pudo consultar la pantalla. Revisa Grabación de pantalla en Privacidad y seguridad y vuelve a abrir Kiwy.")
        }
        try Task.checkCancellation()
        guard ticket==generation else {throw CancellationError()}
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
            let label=NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==display.displayID
            }?.localizedName ?? "Monitor"
            picker.addItem(withTitle:"\(i+1). \(label) · \(display.width) × \(display.height)")
            if display.displayID==CGMainDisplayID() {picker.selectItem(at:i)}
        }
        prompt.accessoryView=picker
        prompt.addButton(withTitle:"Cancelar")
        prompt.addButton(withTitle:control ? "Compartir y permitir control":"Compartir pantalla")
        chooser=prompt
        let choice=prompt.runModal()
        chooser=nil
        try Task.checkCancellation()
        guard ticket==generation,choice == .alertSecondButtonReturn,choices.indices.contains(picker.indexOfSelectedItem) else {
            throw CancellationError()
        }
        let display=choices[picker.indexOfSelectedItem]
        let filter=SCContentFilter(display:display,excludingWindows:[])
        let config=SCStreamConfiguration()
        let scale=min(1.0,1920.0/Double(max(display.width,display.height)),1080.0/Double(min(display.width,display.height)))
        config.width=max(2,Int(Double(display.width)*scale)/2*2)
        config.height=max(2,Int(Double(display.height)*scale)/2*2)
        config.minimumFrameInterval=CMTime(value:1,timescale:24)
        config.queueDepth=4
        config.showsCursor=true
        config.capturesAudio=false
        config.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let source=factory.videoSource(forScreenCast:true)
        let track=factory.videoTrack(with:source,trackId:"screen-"+UUID().uuidString)
        let frames=ShareFrames(source:source) { [weak self] in
            Task { @MainActor in
                guard let self,self.generation==ticket else{return}
                self.stop()
                onEnded()
            }
        }
        let stream=SCStream(filter:filter,configuration:config,delegate:frames)
        try stream.addStreamOutput(frames,type:.screen,sampleHandlerQueue:queue)
        active=stream;video=track;output=frames
        do {
            try await stream.startCapture()
            try Task.checkCancellation()
            guard ticket==generation else {throw CancellationError()}
            selectedDisplay=display.displayID
            return track
        } catch {
            if generation==ticket {stop()}
            else {try? await stream.stopCapture()}
            throw error
        }
    }

    func stop() {
        generation+=1
        selectedDisplay=nil
        if let chooser,NSApp.modalWindow === chooser.window {NSApp.abortModal()}
        video?.isEnabled=false
        output?.disable()
        if let active {
            if let output {try? active.removeStreamOutput(output,type:.screen)}
            active.stopCapture(completionHandler:{ _ in })
        }
        active=nil;video=nil;output=nil
    }
    deinit {
        output?.disable()
        active?.stopCapture(completionHandler:{ _ in })
    }
}

private final class ShareFrames:NSObject,SCStreamOutput,SCStreamDelegate {
    private let source:RTCVideoSource
    private let capturer:RTCVideoCapturer
    private let ended:()->Void
    private let lock=NSLock()
    private var enabled=true
    private var lastImage: CVPixelBuffer?
    private var lastTimestamp: Int64 = 0
    private var delivered:TimeInterval?
    var live:Bool {
        lock.lock();defer{lock.unlock()}
        guard enabled,let delivered else{return false}
        return ProcessInfo.processInfo.systemUptime-delivered < 5
    }

    init(source:RTCVideoSource, ended:@escaping ()->Void) {
        self.source=source
        self.ended=ended
        capturer=RTCVideoCapturer(delegate:source)
    }
    func disable() {lock.lock();enabled=false;lastImage=nil;lock.unlock()}
    func stream(_ stream:SCStream,didStopWithError error:Error) {disable();ended()}
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType) {
        guard type == .screen,sampleBuffer.isValid,
              let details=CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let raw=details.first?[.status] as? Int else{return}
        let timestamp=CMTimeConvertScale(sampleBuffer.presentationTimeStamp,timescale:1_000_000_000,method:.default)
        guard timestamp.isNumeric else{return}
        guard let buffer=nextFrame(sampleBuffer,raw,timestamp.value) else{return}
        let frame=RTCVideoFrame(buffer:RTCCVPixelBuffer(pixelBuffer:buffer),rotation:._0,timeStampNs:timestamp.value)
        source.capturer(capturer,didCapture:frame)
    }
    private func nextFrame(_ sampleBuffer:CMSampleBuffer,_ raw:Int,_ timestamp:Int64)->CVPixelBuffer? {
        lock.lock();defer{lock.unlock()}
        guard enabled else{return nil}
        switch SCFrameStatus(rawValue:raw) {
        case .complete,.started:
            lastImage=sampleBuffer.imageBuffer
        case .idle:
            // A viewer joining a still desktop needs an image after negotiation.
            guard timestamp - lastTimestamp >= 1_000_000_000 else{return nil}
        default:
            lastImage=nil;delivered=nil
            return nil
        }
        guard let buffer=lastImage else{return nil}
        lastTimestamp=timestamp
        delivered=ProcessInfo.processInfo.systemUptime
        return buffer
    }
}
