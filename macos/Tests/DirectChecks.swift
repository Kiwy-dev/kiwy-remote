// Two in-process, no-STUN peers. Synthetic media and local temporary files only.
import AppKit
import WebRTC

@main enum DirectChecks {
    @MainActor private static func wait(_ description:String,_ ready:()->Bool)async throws {
        for _ in 0..<240 {
            if ready(){return}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        preconditionFailure("Timeout: "+description)
    }
    @MainActor static func main()async throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let bytes=Data((0..<319499).map{UInt8(truncatingIfNeeded:$0)})
        let source=folder.appendingPathComponent("original.bin")
        try bytes.write(to:source)
        let file=try DirectFile.read(source).0
        precondition(file.size==bytes.count && file.chunks>16)
        for unsafe in [".hidden","../file","a/b","a\\b","new\u{202e}name","x:foo","trailing.","be\nfore"] {
            precondition(!DirectFile.safe(unsafe))
        }
        let result=folder.appendingPathComponent("received.bin")
        do {try file.save(Data([1]),to:result);preconditionFailure("Accepted bad digest")}catch DirectCode.Issue.checksum{}
        precondition(!FileManager.default.fileExists(atPath:result.path))
        do {try file.save(bytes,to:source);preconditionFailure("Overwrote a file")}catch DirectCode.Issue.write{}
        print("PASS · nombres seguros, integridad y escritura sin sobrescribir")
        let a=DirectSession(.create),b=DirectSession(.join)
        a.internet=false;b.internet=false
        defer{a.stop();b.stop()}
        KiwyPairInput.make={ _ in KiwyPairInput(receive:{_ in preconditionFailure("Unexpected input")},release:{})}
        a.begin()
        try await wait("invitation"){a.phase == .exchange}
        let offer=try DirectCode.parse(a.code)
        precondition(offer.value.hasPrefix("K1O."))
        precondition((try? DirectCode.parse(offer.value,now:offer.expires))==nil)
        precondition((try? DirectCode.parse(offer.value,now:offer.expires-361))==nil)
        precondition((try? DirectCode.parse(offer.value+"=="))==nil)
        precondition((try? DirectCode.parse(String(repeating:"K",count:24577)))==nil)
        precondition((try? DirectCode.validate(offer.sdp+"m=video 9 UDP/TLS/RTP/SAVPF 96\r\n"))==nil)
        precondition((try? DirectCode.validate(offer.sdp+"a=candidate:1 1 udp 1 192.0.2.1 2345 typ relay\r\n"))==nil)
        guard let qr=DirectQR.image(offer.value),let bitmap=qr.tiffRepresentation else{preconditionFailure("QR")}
        let decoded=try DirectQR.read(bitmap)
        precondition(decoded==offer.value)
        b.input=decoded;b.begin()
        try await wait("reply"){b.phase == .exchange}
        let reply=try DirectCode.parse(b.code,replyingTo:offer)
        let wrong=try DirectCode.export(sdp:offer.sdp,now:offer.expires-299)
        precondition((try? DirectCode.parse(b.code,replyingTo:wrong))==nil)
        let signature=DirectCode.comparison(offer.value,reply.value)
        precondition(signature.count==20)
        a.input=b.code;a.apply()
        try await wait("comparison"){a.phase == .compare && b.phase == .compare}
        precondition(a.check==b.check && a.check==signature)
        a.confirm()
        a.share(control:true)
        a.files.choose(source)
        try await Task.sleep(nanoseconds:180_000_000)
        precondition(!a.verifies && !b.verifies && a.screen == .idle && !a.files.busy && !b.files.busy)
        b.confirm()
        try await wait("verified"){a.verifies && b.verifies}
        print("PASS · QR, vencimiento, vinculación de respuesta, rechazo de canales extra y confirmación mutua")
        a.files.choose(source)
        try await wait("file offered"){b.files.incoming != nil}
        precondition(b.files.received==0 && !a.files.accepted)
        b.files.cancel(b.files.incoming!.id)
        try await wait("declined"){!a.files.busy && !b.files.busy}
        a.files.choose(source);b.files.choose(source)
        try await wait("both offered"){a.files.incoming != nil && b.files.incoming != nil}
        b.files.accept(source)
        precondition(b.files.destination==nil)
        let second=folder.appendingPathComponent("second.bin")
        b.files.accept(result);a.files.accept(second)
        try await wait("both saved"){a.files.lastSaved==second && b.files.lastSaved==result && !a.files.busy && !b.files.busy}
        let left=try Data(contentsOf:second),right=try Data(contentsOf:result)
        precondition(left==bytes && right==bytes)
        print("PASS · consentimiento individual, rechazo y dos archivos simultáneos con más de 16 fragmentos")
        a.share(control:true)
        try await wait("screen consent"){b.screen == .offered}
        precondition(!a.allowFiles && !b.allowFiles && !a.control && !b.control)
        b.viewScreen()
        try await wait("control"){a.control && b.control}
        a.revoke()
        try await wait("revoked"){!a.control && !b.control && a.allowFiles && b.allowFiles}
        precondition(b.screen == .watching)
        a.stop()
        try await wait("release"){b.phase == .entry && b.screen == .idle}
        precondition(!a.verifies && !b.verifies && b.media.view.subviews.isEmpty)
        print("PASS · pantalla por segundo canal, retirada de control y cierre al perder el enlace")
    }
}
