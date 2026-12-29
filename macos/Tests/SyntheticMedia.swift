// Standalone test via test-viewer.sh. Dummy frames never access a display,
// a camera or a microphone. The only input sink counts bytes in memory.
import AppKit
import WebRTC

struct AlertMessage:LocalizedError {let errorDescription:String?;init(_ reason:String){errorDescription=reason}}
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
