import AppKit
import WebRTC

final class Controls:RemoteInputView, RTCVideoViewDelegate {
    var input:RTCDataChannel?
    var touchOnly=false
    // Android replays the start/end of each stroke and has no hover cursor.
    // Keep every press, release and scroll in order on the reliable channel.
    static func forwardsPointer(_ type:UInt8,touchOnly:Bool)->Bool {
        !touchOnly || type != 1
    }
    private(set) var size=CGSize.zero
    var firstPicture:(()->Void)?
    private var sequence:UInt32=0
    private var pressed: [UInt8: Data] = [:]
    nonisolated func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
        DispatchQueue.main.async { [weak self] in
            self?.size=size
            if size.width>0 && size.height>0 {self?.firstPicture?()}
        }
    }
    private func mods(_ event:NSEvent)->UInt8 {
        var flags:UInt8=0
        if event.modifierFlags.contains(.shift){flags |= 1}
        if event.modifierFlags.contains(.control){flags |= 2}
        if event.modifierFlags.contains(.option){flags |= 4}
        if event.modifierFlags.contains(.command){flags |= 8}
        return flags
    }
    private func send(_ data:Data){
        guard let input,input.readyState == .open else {return}
        input.sendData(RTCDataBuffer(data:data,isBinary:true))
    }
    private func mouse(_ event:NSEvent,_ type:UInt8){
        guard Self.forwardsPointer(type,touchOnly:touchOnly) else{return}
        if type==2 && inputReady {window?.makeFirstResponder(self)}
        guard captured,size.width>0,size.height>0 else{return}
        let p=convert(event.locationInWindow,from:nil)
        let scale=min(bounds.width/size.width,bounds.height/size.height)
        guard scale>0 else{return}
        let x=(p.x-bounds.midX)/(size.width*scale)+0.5
        let y=0.5-(p.y-bounds.midY)/(size.height*scale)
        if type != 3 && (!(0...1).contains(x) || !(0...1).contains(y)){return}
        var data=Data([type,mods(event)])
        if type==2 || type==3 {
            guard (0...4).contains(event.buttonNumber) else{return}
            let button:[UInt8]=[0,2,1,3,4] // Convert AppKit button numbers to DOM codes.
            let code=button[event.buttonNumber]
            guard type != 3 || pressed[code] != nil else{return}
            data.append(code)
        }
        if type==4 {data.append(3)}
        func append<T:FixedWidthInteger>(_ v:T){withUnsafeBytes(of:v.littleEndian){data.append(contentsOf:$0)}}
        append(UInt16(max(0,min(1,x))*65535));append(UInt16(max(0,min(1,y))*65535))
        if type==4 {
            append(Float(-event.scrollingDeltaX).bitPattern);append(Float(-event.scrollingDeltaY).bitPattern)
        }else{sequence &+= 1;append(sequence)}
        if type==2 { pressed[data[2]]=data }
        if type==3 { pressed[data[2]]=nil }
        send(data)
    }
    override func mouseDown(with e:NSEvent){mouse(e,2)}
    override func mouseUp(with e:NSEvent){mouse(e,3)}
    override func rightMouseDown(with e:NSEvent){mouse(e,2)}
    override func rightMouseUp(with e:NSEvent){mouse(e,3)}
    override func otherMouseDown(with e:NSEvent){mouse(e,2)}
    override func otherMouseUp(with e:NSEvent){mouse(e,3)}
    override func mouseMoved(with e:NSEvent){mouse(e,1)}
    override func mouseDragged(with e:NSEvent){mouse(e,1)}
    override func rightMouseDragged(with e:NSEvent){mouse(e,1)}
    override func otherMouseDragged(with e:NSEvent){mouse(e,1)}
    override func scrollWheel(with e:NSEvent){mouse(e,4)}
    override func releasePointer() {
        for var packet in pressed.values { packet[0]=3;send(packet) }
        pressed.removeAll()
    }
    override func sendKey(_ key: DesktopKey, down: Bool, bits: UInt8, repeating: Bool) {
        guard !touchOnly else{return}
        send(key.packet(down:down,modifiers:bits,repeating:repeating))
    }
    override func sendText(_ text: String) {
        guard !touchOnly, let input, input.readyState == .open else{return}
        var chunk = ""
        func flush() {
            if !chunk.isEmpty,let data=try? JSONSerialization.data(withJSONObject:["type":"text","text":chunk]) {
                input.sendData(RTCDataBuffer(data:data,isBinary:false))
            }
            chunk=""
        }
        for scalar in text.unicodeScalars {
            if chunk.utf8.count >= 1024 { flush() }
            chunk.unicodeScalars.append(scalar)
        }
        flush()
    }
}
