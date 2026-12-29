// Standalone test via test-viewer.sh. Dummy frames never access a display,
// a camera or a microphone. The only input sink counts bytes in memory.
import AppKit
import WebRTC

struct AlertMessage:Error {init(_ reason:String){}}
@MainActor final class KiwyShareSource {
 let selectedDisplay:CGDirectDisplayID?=77
 let deliveringFrames=true
 static var whenChoosing:(()->Void)?
 private var frames:Task<Void,Never>?
 func start(factory: RTCPeerConnectionFactory, control:Bool=false, onEnded:@escaping()->Void) async throws -> RTCVideoTrack {
     Self.whenChoosing?()
     let source=factory.videoSource(forScreenCast:true)
     let capturer=RTCVideoCapturer(delegate:source)
     let video=factory.videoTrack(with:source,trackId:"synthetic-test")
     frames=Task {
         var pixel:CVPixelBuffer?
         guard CVPixelBufferCreate(nil,320,180,kCVPixelFormatType_32BGRA,nil,&pixel)==kCVReturnSuccess,let pixel else{return}
         CVPixelBufferLockBaseAddress(pixel,[])
         if let address=CVPixelBufferGetBaseAddress(pixel){memset(address,0,CVPixelBufferGetDataSize(pixel))}
         CVPixelBufferUnlockBaseAddress(pixel,[])
         while !Task.isCancelled {
             let stamp=Int64(ProcessInfo.processInfo.systemUptime*1e9)
             let frame=RTCVideoFrame(buffer:RTCCVPixelBuffer(pixelBuffer:pixel),rotation:._0,timeStampNs:stamp)
             source.capturer(capturer,didCapture:frame)
             try? await Task.sleep(nanoseconds:100_000_000)
         }
     }
     return video
 }
 func stop(){frames?.cancel();frames=nil}
}

// No session APIs, no global shortcut, no injection. Only a memory sink.
@MainActor final class PairControlSafety {
    var available=true
    init(display:CGDirectDisplayID,stop:@escaping()->Void) {}
    func arm()->Bool {true}
    func keyboardOnDisplay()->Bool {true}
    func stop(){}
}
@main enum PairMediaChecks {
    @MainActor static func main() async throws {
        let area=CGRect(x:0,y:34,width:640,height:320)
        let phone=PairRemoteSurface.fit(CGSize(width:1080,height:2160),inside:area)
        precondition(phone==CGRect(x:240,y:34,width:160,height:320))
        let desktop=PairRemoteSurface.fit(CGSize(width:2400,height:900),inside:area)
        precondition(desktop==CGRect(x:0,y:74,width:640,height:240))
        precondition(!phone.contains(CGPoint(x:64,y:77)))
        for server in ["stun:example.test:3478","turn:example.test:3478?transport=udp","turns:relay.example.test:443?transport=tcp","stun:[2001:db8::1]:3478"] {
            let auth=server.hasPrefix("turn")
            let settings=KiwyICE(url:server,username:auth ? "example":nil,credential:auth ? "example":nil)
            precondition((try? settings.validated()) != nil)
        }
        for invalid in ["https://example.test","stun:host:0","turns:bad:65536","stun://example.test","stun:a..b","stun:foo@bar","stun:example.test?transport=tcp","turn:example.test","stun:example.test/"] {
            precondition((try? KiwyICE(url:invalid,username:nil,credential:nil).validated()) == nil)
        }
        let video="v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n"
        try KiwyPairMedia.validate(video)
        for invalid in ["",video+video,video+"m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n",video+"m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"] {
            precondition((try? KiwyPairMedia.validate(invalid)) == nil)
        }
        print("PASS · validación ICE y asistencia exclusivamente de video")
        let host=KiwyPairMedia()
        let client=KiwyPairMedia()
        defer {host.stop();client.stop()}
        // Two peers in the same process. No signaling service or STUN/TURN.
        let offer=try await host.offer(ice:[])
        precondition(offer.contains("a=sendonly") && offer.contains("a=candidate:"))
        let answer=try await client.answer(sdp:offer,ice:[])
        precondition(answer.contains("a=recvonly") && answer.contains("a=candidate:"))
        try await host.finish(sdp:answer)
        for _ in 0..<30 {
            if !client.view.subviews.isEmpty {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        precondition(client.view.subviews.count==1)
        client.stop()
        precondition(client.view.subviews.isEmpty)
        host.stop()
        do {try await host.finish(sdp:answer);preconditionFailure("Unexpected late answer")}
        catch is CancellationError {}
        print("PASS · oferta y respuesta WebRTC locales y cancelación")
        var input=InputEnvelope()
        precondition(input.decode(Data([5,2,0,6,65]),binary:true)==nil)
        precondition(input.decode(Data(#"{"type":"clipboard","text":"demo"}"#.utf8),binary:false)==nil)
        precondition(input.decode(Data(#"{"type":"release"}"#.utf8),binary:false) == .release)
        let click=Data([2,0,0,180,13,33,7,0,0,0,0])
        precondition(input.decode(click,binary:true) == .pointer(click))
        let ctrl=Data([5,2,0,4])+Data("KeyC".utf8)
        precondition(input.decode(ctrl,binary:true) == .keys(ctrl))
        let message=Data(#"{"type":"text","text":"¡Hola!"}"#.utf8)
        guard case .keys = input.decode(message,binary:false) else{preconditionFailure("Expected text")}
        var hostOn=false,clientOn=false,releaseCount=0
        var grants=0
        var events=[Data]()
        KiwyPairInput.make={ display in
            precondition(display==77)
            return KiwyPairInput(receive:{events.append($0)},release:{releaseCount+=1})
        }
        host.controlChanged={hostOn=$0;if $0 {grants+=1}}
        client.controlChanged={clientOn=$0;if $0 {grants+=1}}
        KiwyShareSource.whenChoosing={host.revokeControl()}
        let withdrawn=try await host.offer(ice:[],control:true)
        KiwyShareSource.whenChoosing=nil
        precondition(!withdrawn.contains("m=application") && grants==0)
        host.stop()

        let early=try await host.offer(ice:[],control:true)
        precondition(early.contains("m=application"))
        host.revokeControl()
        let late=try await client.answer(sdp:early,ice:[])
        try await host.finish(sdp:late)
        try await Task.sleep(nanoseconds:1_500_000_000)
        precondition(grants==0 && releaseCount==0 && events.isEmpty)
        precondition(client.view.subviews.count==1)
        host.stop();client.stop()
        print("PASS · retirada durante selección y antes de ICE sin reactivar control")
        let interactive=try await host.offer(ice:[],control:true)
        precondition(interactive.contains("m=application"))
        precondition((try? KiwyPairMedia.validate(interactive))==nil)
        let allowed=try await client.answer(sdp:interactive,ice:[])
        try await host.finish(sdp:allowed)
        for _ in 0..<80 {
            if hostOn && clientOn {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        guard hostOn && clientOn else{print("FAILED grant, host:",hostOn,"client:",clientOn);exit(2)}
        precondition(events.isEmpty)
        guard let surface=client.view.subviews.first as? PairRemoteSurface,
              let controls=surface.subviews.compactMap({$0 as? Controls}).first else{preconditionFailure("Missing receiver")}
        for _ in 0..<50 {
            if controls.inputReady {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        guard controls.inputReady,let channel=controls.input else{print("FAILED synthetic image");exit(3)}
        controls.sendText("ñ")
        controls.sendKey(DesktopKey("KeyC",46),down:true,bits:2,repeating:false)
        channel.sendData(RTCDataBuffer(data:click,isBinary:true))
        channel.sendData(RTCDataBuffer(data:Data(#"{"type":"clipboard","text":"demo"}"#.utf8),isBinary:false))
        channel.sendData(RTCDataBuffer(data:Data(#"{"type":"release"}"#.utf8),isBinary:false))
        for _ in 0..<40 {
            if releaseCount>0 {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        precondition(grants==2 && events.count==3 && events[1]==ctrl && events[2]==click && releaseCount==1)
        surface.updatePicture(now:ProcessInfo.processInfo.systemUptime+10)
        precondition(!controls.inputReady && controls.input==nil)
        controls.sendText("stale")
        surface.updatePicture()
        precondition(controls.inputReady && controls.input != nil)
        for _ in 0..<40 {
            if releaseCount>1 {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        precondition(releaseCount==2 && events.count==3)
        host.revokeControl()
        for _ in 0..<40 {
            if !clientOn {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        precondition(!hostOn && !clientOn && releaseCount==3 && !controls.inputReady)
        precondition(client.view.subviews.count==1)
        host.revokeControl()
        controls.sendText("late")
        precondition(releaseCount==3 && events.count==3 && controls.input==nil)
        print("PASS · canal de asistencia, validación de entrada, revocación sin perder video")
    }
}
