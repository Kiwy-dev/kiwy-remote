// Standalone test via test-viewer.sh. Dummy frames never access a display,
// a camera or a microphone. The only input sink counts bytes in memory.
import AppKit
import WebRTC

struct AlertMessage:LocalizedError {let errorDescription:String?;init(_ reason:String){errorDescription=reason}}
@MainActor final class KiwyShareSource {
 enum Target:Hashable {case display(CGDirectDisplayID),window(CGWindowID)}
 private(set) var target:Target?
 var selectedDisplay:CGDirectDisplayID? {
     guard case let .display(id)=target else{return nil}
     return id
 }
 var deliveringFrames:Bool {target != nil && frames != nil}
 static func targets() async throws -> [(target:Target,title:String)] {
     [(.display(77),"Pantalla principal"),(.display(78),"Otra pantalla"),(.window(54),"Ventana")]
 }
 static var whenChoosing:(()->Void)?
 static var whenSwitching:(()->Void)?
 private var frames:Task<Void,Never>?
 func start(factory: RTCPeerConnectionFactory, control:Bool=false, target:Target?=nil, onEnded:@escaping()->Void) async throws -> RTCVideoTrack {
     Self.whenChoosing?()
     let choice=target ?? .display(77)
     if case .window=choice,control {throw AlertMessage("Una ventana solo admite imagen.")}
     guard try await Self.targets().contains(where:{$0.target==choice}) else{throw AlertMessage("Vista no disponible.")}
     self.target=choice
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
 static var holdingVideo=false
 static var rejectedVideo:PairVideo?
 static var changingVideo=false
 func applyVideo(_ value:PairVideo) async throws {
     guard target != nil else {throw CancellationError()}
     precondition(!Self.changingVideo)
     Self.changingVideo=true
     defer {Self.changingVideo=false}
     while Self.holdingVideo {try await Task.sleep(nanoseconds:10_000_000)}
     if value==Self.rejectedVideo {throw CancellationError()}
 }
 func switchTarget(_ target:Target) async throws {
     guard frames != nil,self.target != nil else{throw CancellationError()}
     self.target=nil
     Self.whenSwitching?()
     guard try await Self.targets().contains(where:{$0.target==target}),frames != nil else{
         stop();throw AlertMessage("Vista no disponible.")
     }
     self.target=target
 }
 func stop(){frames?.cancel();frames=nil;target=nil}
}

// No session APIs, no global shortcut, no injection. Only a memory sink.
@MainActor final class PairControlSafety {
    static func readyMainDisplay()->(id:CGDirectDisplayID,uuid:String)? {(77,"display-77")}
    var available=true
    var canResume:Bool {available}
    init(display:CGDirectDisplayID,stop:@escaping()->Void) {}
    func arm()->Bool {true}
    func keyboardOnDisplay()->Bool {true}
    func stop(){}
}
