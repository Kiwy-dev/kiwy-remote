// swiftc -parse-as-library Viewer/{SessionPolicy,RemoteInput}.swift Tests/SessionPolicyChecks.swift -o /tmp/kiwy-session-checks
import AppKit

@main enum SessionPolicyChecks {
    @MainActor static func main() throws {
        ProbeInput.main()
        let control=DesktopKey.modifiers[1].1
        let c=DesktopKey.keys[8]!
        let keys=[control.packet(down:true,modifiers:2,repeating:false),
                  c.packet(down:true,modifiers:2,repeating:false),
                  c.packet(down:false,modifiers:2,repeating:false),
                  control.packet(down:false,modifiers:0,repeating:false)]
        precondition(keys.map{$0[0]} == [5,5,6,6])
        precondition(keys.map{String(decoding:$0.dropFirst(4),as:UTF8.self)} == ["ControlLeft","KeyC","KeyC","ControlLeft"])
        precondition(keys.allSatisfy{Int($0[3]) == $0.count-4})
        precondition(DesktopKey.keys[122] == .init("F1",59))
        precondition(DesktopKey.keys[111] == .init("F12",88))
        precondition(DesktopKey.keys[47] == .init("Period",52))
        precondition(DesktopKey.keys[116] == .init("PageUp",0xe049))
        precondition(DesktopKey.keys[117] == .init("Delete",0xe053))
        let json=#"{"displays":[{"id":"ext","pixelWidth":1080,"pixelHeight":1920},{"id":"main","primary":true}]}"#
        var desktop=try JSONDecoder().decode(DesktopStatus.self,from:Data(json.utf8))
        precondition(desktop.selection("ext")?.portrait == true)
        precondition(desktop.selection("lost")?.id == "main")
        precondition(desktop.selection(nil)?.id == "main")
        precondition(desktop.problem(windows:true) == nil)
        desktop.screenRecording=false
        precondition(desktop.problem(windows:false)?.contains("Grabación") == true)
        precondition(DesktopStatus(displays:[]).problem(windows:true)?.contains("Windows") == true)
        let low=StreamProfile.automatic.parameters(portrait:true,degraded:true)
        precondition(low["maxHeight"] as? Int == 1280 && low["maxWidth"] as? Int == 720)
        precondition(StreamProfile.high.parameters(portrait:false,degraded:false)["fps"] as? Int == 60)
        var health=SessionHealth(start:0)
        precondition(health.state(now:19,connected:true,input:true) == .waiting)
        precondition(health.state(now:20,connected:true,input:true) == .retry)
        health.receivedFrame(at:22)
        precondition(health.state(now:22,connected:true,input:true) == .ready)
        precondition(health.state(now:22,connected:false,input:true) == .interrupted)
        precondition(health.state(now:27,connected:false,input:true) == .retry)
        health.sampleRemote(42,now:25)
        health.sampleRemote(43,now:26)
        precondition(health.state(now:29,connected:true,input:true) == .interrupted)
        precondition(health.state(now:37,connected:true,input:true) == .retry)
        health.receivedFrame(at:40)
        precondition(health.state(now:40,connected:true,input:false) == .videoOnly)
        health.receivedFrame(at:50)
        precondition(health.state(now:50,connected:true,input:false) == .retry)
        precondition(health.state(now:51,connected:true,input:true) == .ready)
        health.sampleRemote(43,now:60)
        health.sampleRemote(43,now:85)
        precondition(health.state(now:90,connected:true,input:true) == .ready)
        var sound=SoundMeter()
        precondition(sound.update(packets:1,energy:0,muted:false,negotiated:false)=="Sin audio del anfitrión")
        precondition(sound.update(packets:1,energy:0,muted:true,negotiated:true)=="Silenciado")
        precondition(sound.update(packets:0,energy:0,muted:false,negotiated:true)=="Sin señal de audio")
        _=sound.update(packets:1,energy:0,muted:false,negotiated:true)
        precondition(sound.update(packets:2,energy:0,muted:false,negotiated:true)=="Audio en silencio")
        precondition(sound.update(packets:3,energy:1,muted:false,negotiated:true)=="Recibiendo audio")
        print("PASS · teclado, monitores, ventanas sin video, recuperación, audio")
    }
}

@MainActor final class Probe:RemoteInputView {
    var keys:[String]=[]
    var output=""
    override var captured:Bool { inputReady }
    override func sendKey(_ key:DesktopKey,down:Bool,bits:UInt8,repeating:Bool) {
        keys.append((down ? "D":"U")+key.name)
    }
    override func sendText(_ text:String){output+=text}
}
enum ProbeInput {
    @MainActor static func main() {
        _=NSApplication.shared
        let target=Probe()
        target.inputReady=true
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:360),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView=target
        window.makeFirstResponder(target)
        func event(_ key:UInt16,_ chars:String,_ flags:NSEvent.ModifierFlags=[],_ type:NSEvent.EventType = .keyDown)->NSEvent {
            NSEvent.keyEvent(with:type,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:window.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:key)!
        }
        target.keyDown(with:event(8,"c",.control))
        target.keyUp(with:event(8,"c",.control,.keyUp))
        target.flagsChanged(with:event(59,"",[],.flagsChanged))
        precondition(target.keys==["DControlLeft","DKeyC","UKeyC","UControlLeft"])
        for (key,chars):(UInt16,String) in [(41,"ñ"),(0,"á"),(47,"."),(30,"¿")] {
            target.keyDown(with:event(key,chars))
            target.keyUp(with:event(key,chars,[],.keyUp))
        }
        precondition(target.output=="ñá.¿")
        target.setMarkedText("é",selectedRange:NSRange(location:1,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        precondition(target.output=="ñá.¿" && target.hasMarkedText())
        target.insertText("Mañana, café. ¿Sí?",replacementRange:NSRange(location:NSNotFound,length:0))
        precondition(target.output=="ñá.¿Mañana, café. ¿Sí?" && !target.hasMarkedText())
        target.keyDown(with:event(122,"\u{F704}"))
        target.clearKeys()
        precondition(target.keys.suffix(2)==["DF1","UF1"])
        var released=false
        target.releaseToToolbar={released=true}
        let count=target.keys.count
        target.keyDown(with:event(target.releaseKey,""))
        precondition(released && target.keys.count==count)
        target.inputReady=false
        target.keyDown(with:event(8,"c",.control))
        precondition(target.keys.count==count)
        print("PASS · eventos AppKit en memoria, IME, liberación de teclado y bloqueo sin video")
    }
}
