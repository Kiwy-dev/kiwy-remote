// Synthetic, LAN-only interoperability harness. This test executable has no real
// capture, no input posting, no system permissions and no caller-supplied paths.
import AppKit
import WebRTC

@main enum DirectFixture {
    private static func emit(_ event:String,_ fields:[String:String]=[:]) {
        var message=fields
        message["event"]=event
        if let data=try? JSONSerialization.data(withJSONObject:message) {
            FileHandle.standardOutput.write(data+Data([10]))
        }
    }
    @MainActor static func main() async throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let pinStore=TransferPIN(url:folder.appendingPathComponent("test-pin.json"))
        var session=DirectSession(.create,pinStore:pinStore)
        var quick:QuickSession?
        defer{session.event=nil;session.stop();try? FileManager.default.removeItem(at:folder)}
        session.internet=false
        KiwyPairInput.make={ _ in KiwyPairInput(receive:{ _ in },release:{}) }
        session.event={ [weak session] event in
            guard let session else{return}
            switch event {
            case "invite","reply":emit(event,["code":session.code])
            case "open":emit(event,["check":session.check])
            case "offered":session.viewScreen()
            case "error":emit(event,["reason":session.notice])
            default:emit(event)
            }
        }
        session.files.event={ event,file in emit(event,["sha":file.sha ?? ""]) }
        while let line=await Task.detached(operation:{readLine()}).value {
            guard let item=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any],
                  let command=item["cmd"] as? String else{emit("error");continue}
            switch command {
            case "quick":
                guard quick==nil,session.phase == .entry else{emit("error");continue}
                let live=QuickSession(history:DirectHistory(url:nil),credential:try VolatileIdentity(),pinStore:pinStore,policy:{QuickLocalPolicy()})
                quick=live
                live.direct.files.event=session.files.event
                session=live.direct
                session.internet=false
                live.event={ [weak live] event in
                    guard let live else{return}
                    switch event {
                    case "number":emit(event,["id":live.number])
                    case "ring","calling","automatic":emit(event,["id":live.peer?.id ?? ""])
                    case "offered":live.direct.viewScreen()
                    case "error":emit(event,["reason":live.notice])
                    default:emit(event)
                    }
                }
                live.origin=item["origin"] as? String ?? "https://localhost:18765"
                live.name=item["name"] as? String ?? "Mac de prueba"
                live.enable()
            case "again":
                guard let quick else{emit("error");continue}
                if quick.stage != .idle {quick.stop()}
                quick.enable()
            case "temporary":quick?.startTemporary(duration:item["seconds"] as? Double ?? 600)
            case "fixed":quick?.returnToFixed()
            case "visibleID":
                if let quick {emit(quick.displayedNumber == nil ? "hidden":"displayed",["id":quick.displayedNumber ?? ""])}
            case "reveal":quick?.concealFixed(false)
            case "background":quick?.setBackground(true)
            case "pause":quick?.setBackground(false)
            case "sleep":quick?.prepareForSleep()
            case "wake":quick?.checkListener()
            case "restore":quick?.restartListener()
            case "hangup":quick?.stop()
            case "save":
                if let quick,let id=quick.recordID {quick.history.setSaved(id,true);emit("starred")}
            case "trust","untrust":
                guard let quick,let record=quick.recordID,
                      let contact=quick.history.entries.first(where:{$0.id==record}),
                      quick.setTrust(contact,enabled:command=="trust") else{emit("error");continue}
                emit(command=="trust" ? "trusted":"untrusted")
            case "redial":
                if let quick,let first=quick.history.entries.first(where:{$0.saved}) {quick.reconnect(first)}
            case "call":quick?.dial=item["id"] as? String ?? "";quick?.call()
            case "take":quick?.accept()
            case "allowControl":
                guard let quick,let peer=quick.peer else{emit("error");continue}
                quick.allowControl(for:peer)
            case "reject":quick?.reject()
            case "invite":session.role = .create;session.begin()
            case "join":session.role = .join;session.input=item["code"] as? String ?? "";session.begin()
            case "apply":session.input=item["code"] as? String ?? "";session.apply()
            case "confirm":session.confirm()
            case "send" where session.allowFiles:
                let url=folder.appendingPathComponent("sample.bin")
                var remaining=item["size"] as? Int ?? 256*1024
                guard (1...33554432).contains(remaining) else{emit("error");continue}
                let block=Data((0..<65536).map{UInt8(truncatingIfNeeded:$0)})
                try Data().write(to:url)
                let handle=try FileHandle(forWritingTo:url)
                while remaining>0 {
                    let size=min(block.count,remaining)
                    try handle.write(contentsOf:block.prefix(size))
                    remaining-=size
                }
                try handle.close()
                session.files.choose(url)
            case "accept" where session.allowFiles:
                session.files.accept(folder.appendingPathComponent("received-"+UUID().uuidString+".bin"))
            case "screen":session.share(control:item["control"] as? Bool ?? false)
            case "revoke":session.revoke()
            case "close":if let quick {quick.stop()} else {session.stop()};return
            default:emit("error")
            }
        }
    }
}
