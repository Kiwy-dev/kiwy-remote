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
        let session=DirectSession(.create)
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
        session.files.event={ event,file in emit(event,["sha":file.sha]) }
        while let line=await Task.detached(operation:{readLine()}).value {
            guard let item=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any],
                  let command=item["cmd"] as? String else{emit("error");continue}
            switch command {
            case "invite":session.role = .create;session.begin()
            case "join":session.role = .join;session.input=item["code"] as? String ?? "";session.begin()
            case "apply":session.input=item["code"] as? String ?? "";session.apply()
            case "confirm":session.confirm()
            case "send" where session.allowFiles:
                let url=folder.appendingPathComponent("sample.bin")
                let content=Data((0..<(256*1024)).map{UInt8(truncatingIfNeeded:$0)})
                try content.write(to:url);session.files.choose(url)
            case "accept" where session.allowFiles:
                session.files.accept(folder.appendingPathComponent("received-"+UUID().uuidString+".bin"))
            case "screen":session.share(control:item["control"] as? Bool ?? false)
            case "revoke":session.revoke()
            case "close":session.stop();return
            default:emit("error")
            }
        }
    }
}
