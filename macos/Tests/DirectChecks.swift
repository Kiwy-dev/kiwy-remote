// Two in-process, no-STUN peers. Synthetic media and local temporary files only.
import AppKit
import Combine
import CryptoKit
import WebRTC

@main enum DirectChecks {
    @MainActor private static func wait(_ description:String,_ ready:()->Bool)async throws {
        for _ in 0..<240 {
            if ready(){return}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        preconditionFailure("Timeout: "+description)
    }
    @MainActor private static func deviceCredentialChecks(_ folder:URL)throws {
        if let session=CGSessionCopyCurrentDictionary() as? [String:Any],
           session["CGSSessionScreenIsLocked"] as? Bool==true {
            print("SKIP · prueba de identidad en Secure Enclave pendiente hasta desbloquear la Mac")
            return
        }
        guard SecureEnclave.isAvailable else {
            print("SKIP · el equipo de pruebas no tiene Secure Enclave")
            return
        }
        let origin="https://one.example",other="https://two.example"
        let root=folder.appendingPathComponent("Quick",isDirectory:true)
        let store=QuickDeviceCredential(folder:root)
        let secret=try store.loadOrCreate(origin:origin)
        let reopened=QuickDeviceCredential(folder:root)
        let same=try reopened.loadOrCreate(origin:origin)
        let otherSecret=try store.loadOrCreate(origin:other)
        precondition(DirectFile.validSHA(secret) && same==secret && secret != otherSecret)
        let file=root.appendingPathComponent(DirectCode.sha(Data(origin.utf8))+".sealed")
        let second=root.appendingPathComponent(DirectCode.sha(Data(other.utf8))+".sealed")
        let fm=FileManager.default
        let mode=try fm.attributesOfItem(atPath:file.path)[.posixPermissions] as? NSNumber
        let parentMode=try fm.attributesOfItem(atPath:root.path)[.posixPermissions] as? NSNumber
        precondition(mode?.intValue==0o600 && parentMode?.intValue==0o700)
        let data=try Data(contentsOf:file)
        precondition(data.range(of:Data(secret.utf8))==nil)
        let prefsName="test.kiwy.quick."+UUID().uuidString
        let defaults=UserDefaults(suiteName:prefsName)!
        defer{defaults.removePersistentDomain(forName:prefsName)}
        let view=QuickSession(history:DirectHistory(url:nil),credential:store,preferences:defaults)
        view.origin=QuickIdentity.defaultOrigin;view.prepareNumber()
        precondition(view.foregroundEnabled)
        precondition(view.displayedNumber==view.previewNumber && view.displayedNumber != nil)
        view.concealFixed(true)
        precondition(view.displayedNumber==nil && view.previewNumber != nil)
        let launch=QuickSession(history:DirectHistory(url:nil),credential:store,preferences:defaults)
        launch.origin=QuickIdentity.defaultOrigin;launch.prepareNumber()
        precondition(launch.displayedNumber==nil && launch.previewNumber==view.previewNumber)
        view.concealFixed(false)
        precondition(view.displayedNumber==view.previewNumber)
        precondition(QuickSession.retryDelay(0,duplicate:false)==3)
        precondition(QuickSession.retryDelay(100,duplicate:false)==120)
        precondition(QuickSession.retryDelay(2,duplicate:true)==nil)
        view.checkListener()
        precondition(view.stage == .idle && !view.retrying)
        view.setBackground(false);view.prepareNumber()
        precondition(!view.foregroundEnabled)
        view.origin=origin;view.prepareNumber()
        precondition(view.stage == .idle && view.previewNumber==QuickIdentity.number(QuickIdentity.tag(secret)) && !view.background)
        defaults.set(QuickIdentity.tag(secret),forKey:"KiwyQuickBackgroundIdentity")
        view.prepareNumber();precondition(view.background)
        view.origin=other;view.prepareNumber()
        precondition(view.stage == .idle && !view.background)
        view.origin=origin;view.prepareNumber()
        try Data(contentsOf:second).write(to:file)
        precondition((try? store.loadOrCreate(origin:origin))==nil)
        try Data([0,1,2]).write(to:file)
        precondition((try? store.loadOrCreate(origin:origin))==nil)
        precondition((try? store.rotate(origin:origin,expectedTag:QuickIdentity.tag(secret)))==nil)
        precondition((try? Data(contentsOf:file))==Data([0,1,2]))
        precondition(view.forgetNumber() && view.previewNumber==nil && !view.background)
        try fm.createSymbolicLink(at:file,withDestinationURL:second)
        precondition((try? store.loadOrCreate(origin:origin))==nil)
        precondition((try? store.rotate(origin:origin,expectedTag:QuickIdentity.tag(secret)))==nil)
        precondition((try? fm.destinationOfSymbolicLink(atPath:file.path)) != nil)
        try store.forget(origin:origin)
        precondition((try? store.rotate(origin:origin,expectedTag:QuickIdentity.tag(secret)))==nil)
        precondition(!fm.fileExists(atPath:file.path))
        let rotated=try store.loadOrCreate(origin:origin)
        let unchanged=try store.loadOrCreate(origin:other)
        precondition(rotated != secret && unchanged==otherSecret)
        let before=try Data(contentsOf:file)
        let otherBefore=try Data(contentsOf:second)
        let names=try fm.contentsOfDirectory(atPath:root.path).sorted()
        let tag=QuickIdentity.tag(rotated)
        let mismatch=String(tag.dropLast())+(tag.last=="0" ? "1":"0")
        precondition(QuickIdentity.number(mismatch)==QuickIdentity.number(tag))
        precondition((try? reopened.rotate(origin:origin,expectedTag:mismatch))==nil)
        precondition((try? Data(contentsOf:file))==before)
        precondition((try? store.loadOrCreate(origin:origin))==rotated)
        let replacement=try store.rotate(origin:origin,expectedTag:tag)
        precondition(DirectFile.validSHA(replacement) && replacement != rotated)
        precondition(QuickIdentity.number(QuickIdentity.tag(replacement)) != QuickIdentity.number(tag))
        let after=try Data(contentsOf:file)
        precondition(after != before && after.range(of:Data(replacement.utf8))==nil)
        let newMode=try fm.attributesOfItem(atPath:file.path)[.posixPermissions] as? NSNumber
        let newParentMode=try fm.attributesOfItem(atPath:root.path)[.posixPermissions] as? NSNumber
        precondition(newMode?.intValue==0o600 && newParentMode?.intValue==0o700)
        precondition((try? reopened.rotate(origin:origin,expectedTag:tag))==nil)
        precondition((try? Data(contentsOf:file))==after)
        precondition((try? reopened.loadOrCreate(origin:origin))==replacement)
        precondition((try? Data(contentsOf:second))==otherBefore)
        precondition((try? reopened.loadOrCreate(origin:other))==otherSecret)
        precondition((try? fm.contentsOfDirectory(atPath:root.path).sorted())==names)
        print("PASS · identidad local cifrada, reapertura, acceso privado, aislamiento, corrupción y rotación")
    }
    @MainActor private static func trustChecks(_ folder:URL)throws {
        let store=folder.appendingPathComponent("trust.json")
        let host="https://coordinator.example"
        let local=QuickIdentity.tag("local test identity"),remote=QuickIdentity.tag("other test identity")
        let peer=QuickPeer(id:QuickIdentity.number(remote)!,name:"Original",platform:"windows",tag:remote)
        let next=QuickPeer(id:peer.id,name:"Renamed",platform:"windows",tag:remote)
        let binding=QuickBinding(origin:host,localTag:local,peer:peer)!
        let book=DirectHistory(url:store)
        let legacy=book.record(origin:host,peer:peer)
        book.pin(legacy,true)
        precondition(book.entries.first?.pinned != true)
        book.setSaved(legacy,true)
        book.pin(legacy,true)
        precondition(DirectHistory(url:store).entries.first?.pinned==true)
        precondition(book.entries.first?.trusted==false)
        // Older histories have neither a local binding nor an opt-in.
        let reopened=DirectHistory(url:store)
        precondition(reopened.entries.first?.id==legacy && reopened.entries.first?.trusted==false)
        precondition(!reopened.setTrust(legacy,enabled:true,binding:binding))
        let id=reopened.record(origin:host,peer:peer,localTag:local)
        precondition(id==legacy && !reopened.isTrusted(origin:host,localTag:local,peer:peer))
        precondition(reopened.setTrust(id,enabled:true,binding:binding))
        let current=DirectHistory(url:store)
        precondition(current.entries.first?.controlDisplay==nil)
        precondition(current.authorizeControl(id,binding:binding,display:"display-77"))
        precondition(DirectHistory(url:store).entries.first?.controlDisplay=="display-77")
        precondition(current.isTrusted(origin:"HTTPS://COORDINATOR.EXAMPLE:443/",localTag:local,peer:peer))
        current.renameAlias(id,"Alias")
        precondition(current.isTrusted(origin:host,localTag:local,peer:next))
        precondition(!current.isTrusted(origin:"https://another.example",localTag:local,peer:peer))
        precondition(!current.isTrusted(origin:host+":8443",localTag:local,peer:peer))
        // Both displayed numbers stay identical even when the rest of a tag changes.
        let otherLocal=String(local.prefix(12))+String(repeating:"a",count:52)
        let otherRemote=String(remote.prefix(12))+String(repeating:"b",count:52)
        let impostor=QuickPeer(id:peer.id,name:peer.name,platform:peer.platform,tag:otherRemote)
        precondition(QuickIdentity.number(otherLocal)==binding.localNumber && impostor.valid)
        precondition(!current.isTrusted(origin:host,localTag:local,peer:impostor))
        precondition(!current.isTrusted(origin:host,localTag:otherLocal,peer:peer))
        current.invalidateLocalIdentity(origin:host,keeping:otherLocal)
        precondition(current.entries.first?.controlDisplay==nil)
        precondition(!current.isTrusted(origin:host,localTag:local,peer:peer))
        precondition(!current.setTrust(id,enabled:true,binding:binding))
        current.record(origin:host,peer:peer,localTag:local)
        precondition(current.setTrust(id,enabled:true,binding:binding))
        precondition(current.setTrust(id,enabled:false,binding:nil))
        precondition(!current.isTrusted(origin:host,localTag:local,peer:peer))
        precondition(current.setTrust(id,enabled:true,binding:binding))
        current.setSaved(id,false)
        precondition(current.entries.first?.pinned != true && current.entries.first?.trusted==false)
        print("PASS · fijar un equipo no le otorga acceso y quitarlo revoca la confianza")
        precondition(!current.setTrust(id,enabled:true,binding:binding))
        current.setSaved(id,true)
        precondition(!current.isTrusted(origin:host,localTag:local,peer:peer))
        precondition(current.setTrust(id,enabled:true,binding:binding))
        current.forget(id)
        precondition(!DirectHistory(url:store).isTrusted(origin:host,localTag:local,peer:peer))
        print("PASS · aceptación opcional con ambas identidades, servidor, historial anterior, revocación y olvido")
    }
    private struct FixedCredential:QuickCredential {
        let value:String
        func loadOrCreate(origin:String)throws->String {value}
        func rotate(origin:String,expectedTag:String)throws->String {throw QuickDeviceCredential.Issue.unavailable}
        func forget(origin:String)throws{}
    }
    // A read-only folder makes the real write fail. Nothing here uses the network.
    @MainActor private static func revocationChecks(_ parent:URL)throws {
        let fm=FileManager.default
        let folder=parent.appendingPathComponent("revocation",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        func writable(_ value:Bool)throws {
            try fm.setAttributes([.posixPermissions:value ? 0o700:0o500],ofItemAtPath:folder.path)
        }
        defer{try? writable(true)}
        let host=QuickIdentity.defaultOrigin,otherHost="https://second.example"
        let secret=String(repeating:"1",count:64),local=QuickIdentity.tag(secret)
        func device(_ seed:String)->QuickPeer {
            let tag=QuickIdentity.tag(seed)
            return QuickPeer(id:QuickIdentity.number(tag)!,name:seed,platform:"windows",tag:tag)
        }
        let peer=device("revoked device"),other=device("other device")
        let binding=QuickBinding(origin:host,localTag:local,peer:peer)!
        let otherBinding=QuickBinding(origin:otherHost,localTag:local,peer:other)!
        func trustedBook(_ url:URL)->(DirectHistory,UUID) {
            let book=DirectHistory(url:url)
            let second=book.record(origin:otherHost,peer:other,localTag:local)
            book.setSaved(second,true)
            precondition(book.setTrust(second,enabled:true,binding:otherBinding))
            let id=book.record(origin:host,peer:peer,localTag:local)
            precondition(book.authorizeControl(id,binding:binding,display:"display-1"))
            return (book,id)
        }
        let actions:[(name:String,run:@MainActor(DirectHistory,UUID)->Void)]=[
            ("trust",{book,id in precondition(!book.setTrust(id,enabled:false,binding:nil))}),
            ("saved",{book,id in precondition(!book.setSaved(id,false))}),
            ("forget",{book,id in precondition(!book.forget(id))}),
            ("identity",{book,_ in book.invalidateLocalIdentity(origin:host)})
        ]
        for action in actions {
            let url=folder.appendingPathComponent(action.name+".json")
            let (book,id)=trustedBook(url)
            try writable(false)
            action.run(book,id)
            precondition(!book.error.isEmpty && !book.isTrusted(origin:host,localTag:local,peer:peer))
            precondition(book.isTrusted(origin:otherHost,localTag:local,peer:other))
            // A failed write never creates a grant.
            precondition(!book.setTrust(id,enabled:true,binding:binding))
            precondition(!book.authorizeControl(id,binding:binding,display:"display-1"))
            precondition(!book.isTrusted(origin:host,localTag:local,peer:peer))
            try writable(true)
            // An unrelated successful write must not bring the old grant back.
            book.record(origin:otherHost,peer:other,localTag:local)
            precondition(book.error.isEmpty && !book.isTrusted(origin:host,localTag:local,peer:peer))
            let reopened=DirectHistory(url:url)
            precondition(!reopened.isTrusted(origin:host,localTag:local,peer:peer))
            precondition(reopened.contact(host,peer.id)?.controlDisplay==nil)
            precondition(reopened.isTrusted(origin:otherHost,localTag:local,peer:other))
        }
        let (named,namedID)=trustedBook(folder.appendingPathComponent("alias.json"))
        precondition(!named.renameAlias(namedID,"two\nlines") && !named.aliasError.isEmpty && named.error.isEmpty)
        precondition(named.isTrusted(origin:host,localTag:local,peer:peer))
        precondition(named.renameAlias(namedID,"Estudio") && named.aliasError.isEmpty)

        let damaged=folder.appendingPathComponent("damaged.json"),garbage=Data("not a history".utf8)
        try garbage.write(to:damaged)
        let closed=DirectHistory(url:damaged)
        let row=closed.record(origin:host,peer:peer,localTag:local)
        precondition(!closed.setSaved(row,true) && !closed.setTrust(row,enabled:true,binding:binding))
        precondition(!closed.authorizeControl(row,binding:binding,display:"display-1"))
        precondition(!closed.error.isEmpty && !closed.isTrusted(origin:host,localTag:local,peer:peer))
        let kept=try Data(contentsOf:damaged)
        precondition(kept==garbage)

        let prefsName="test.kiwy.revocation."+UUID().uuidString
        let defaults=UserDefaults(suiteName:prefsName)!
        defer{defaults.removePersistentDomain(forName:prefsName)}
        for forgetting in [false,true] {
            let (book,id)=trustedBook(folder.appendingPathComponent("session-\(forgetting).json"))
            let session=QuickSession(history:book,credential:FixedCredential(value:secret),preferences:defaults)
            session.origin=host;session.prepareNumber()
            precondition(session.foregroundEnabled && book.isTrusted(origin:host,localTag:local,peer:peer))
            let item=book.entries.first(where:{$0.id==id})!
            // Removing it normally keeps reception as the user left it.
            if !forgetting {
                precondition(session.setSaved(item,false) && session.foregroundEnabled)
            } else {
                try writable(false)
                precondition(!session.forget(item) && !session.foregroundEnabled && !session.notice.isEmpty)
                try writable(true)
            }
            precondition(session.stage == .idle && !book.isTrusted(origin:host,localTag:local,peer:peer))
            precondition(book.isTrusted(origin:otherHost,localTag:local,peer:other))
        }
        print("PASS · revocación efectiva aunque falle el disco, alias inválido e historial dañado sin sobrescribir")
    }
    // Closing the app right after a rejected write must not restore a grant.
    // A plain file in place of the folder makes writes fail even for root.
    @MainActor private static func restartChecks(_ parent:URL)throws {
        let fm=FileManager.default
        let folder=parent.appendingPathComponent("restart",isDirectory:true)
        let away=parent.appendingPathComponent("restart-away",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        func block()throws {
            try fm.moveItem(atPath:folder.path,toPath:away.path)
            precondition(fm.createFile(atPath:folder.path,contents:Data()))
        }
        func unblock()throws {
            try fm.removeItem(atPath:folder.path)
            try fm.moveItem(atPath:away.path,toPath:folder.path)
        }
        let prefsName="test.kiwy.restart."+UUID().uuidString
        let defaults=UserDefaults(suiteName:prefsName)!
        defer{defaults.removePersistentDomain(forName:prefsName)}
        func waiting()->[String:Any]? {defaults.dictionary(forKey:DirectHistory.revocationsKey)}

        let host=QuickIdentity.defaultOrigin,otherHost="https://second.example"
        let local=QuickIdentity.tag(String(repeating:"1",count:64))
        func device(_ seed:String)->QuickPeer {
            let tag=QuickIdentity.tag(seed)
            return QuickPeer(id:QuickIdentity.number(tag)!,name:seed,platform:"windows",tag:tag)
        }
        let peer=device("revoked device"),other=device("other device")
        let binding=QuickBinding(origin:host,localTag:local,peer:peer)!
        let otherBinding=QuickBinding(origin:otherHost,localTag:local,peer:other)!
        func open(_ url:URL)->DirectHistory {DirectHistory(url:url,revocationDefaults:defaults)}
        func trusted(_ book:DirectHistory)->Bool {book.isTrusted(origin:host,localTag:local,peer:peer)}
        func otherKept(_ book:DirectHistory)->Bool {
            book.isTrusted(origin:otherHost,localTag:local,peer:other) &&
            book.contact(otherHost,other.id)?.controlDisplay=="display-2"
        }
        func trustedBook(_ url:URL)->(DirectHistory,UUID) {
            let book=open(url)
            let second=book.record(origin:otherHost,peer:other,localTag:local)
            precondition(book.authorizeControl(second,binding:otherBinding,display:"display-2"))
            let id=book.record(origin:host,peer:peer,localTag:local)
            precondition(book.authorizeControl(id,binding:binding,display:"display-1"))
            precondition(waiting()==nil)
            return (book,id)
        }
        let actions:[(name:String,run:@MainActor(DirectHistory,UUID)->Void,expected:@MainActor(DirectContact?)->Bool)]=[
            ("trust",{book,id in precondition(!book.setTrust(id,enabled:false,binding:nil))},
             {row in row?.saved==true && row?.binding != nil}),
            ("saved",{book,id in precondition(!book.setSaved(id,false))},
             {row in row?.saved==false}),
            ("forget",{book,id in precondition(!book.forget(id))},
             {row in row==nil}),
            ("identity",{book,_ in book.invalidateLocalIdentity(origin:host)},
             {row in row?.saved==true && row?.binding==nil})
        ]
        for action in actions {
            let url=folder.appendingPathComponent(action.name+".json")
            let (book,id)=trustedBook(url)
            try block()
            action.run(book,id)
            precondition(!book.error.isEmpty && !trusted(book) && otherKept(book))
            // Only the row id and a number identifying the operation.
            let stored=waiting()
            precondition(stored?.count==1 && stored?[id.uuidString] is Int)
            precondition(!book.authorizeControl(id,binding:binding,display:"display-1") && !trusted(book))
            precondition(waiting()?.count==1)
            try unblock()
            // The disk still holds the old grant and nothing else was written.
            precondition(trusted(DirectHistory(url:url)))
            let reopened=open(url)
            precondition(reopened.error.isEmpty && !trusted(reopened) && otherKept(reopened))
            let row=reopened.contact(host,peer.id)
            precondition(action.expected(row) && row?.automatic != true && row?.controlDisplay==nil)
            // The retry reached the disk before the reminder was cleared.
            let disk=DirectHistory(url:url)
            precondition(waiting()==nil && !trusted(disk) && otherKept(disk))
            precondition(action.expected(disk.contact(host,peer.id)))
            // A new explicit grant is not undone by the old revocation.
            let again=reopened.record(origin:host,peer:peer,localTag:local)
            precondition(reopened.authorizeControl(again,binding:binding,display:"display-1"))
            let granted=open(url)
            precondition(trusted(granted) && otherKept(granted) && waiting()==nil)
        }

        // Operations accumulate, and an unreadable history never discards them.
        let url=folder.appendingPathComponent("combined.json")
        let (book,id)=trustedBook(url)
        try block()
        precondition(!book.setSaved(id,false))
        book.invalidateLocalIdentity(origin:host)
        precondition(!book.setTrust(id,enabled:false,binding:nil))
        let inaccessible=open(url)
        inaccessible.record(origin:host,peer:peer,localTag:local)
        precondition(!inaccessible.error.isEmpty && inaccessible.entries.isEmpty && waiting()?.count==1)
        try unblock()
        // Regaining the folder must not let that instance replace the history.
        inaccessible.record(origin:host,peer:peer,localTag:local)
        let original=try Data(contentsOf:url),garbage=Data("not a history".utf8)
        precondition(trusted(DirectHistory(url:url)) && waiting()?.count==1)
        try garbage.write(to:url)
        let damaged=open(url)
        damaged.record(origin:host,peer:peer,localTag:local)
        let untouched=try Data(contentsOf:url)
        precondition(!damaged.error.isEmpty && untouched==garbage && waiting()?.count==1)
        try original.write(to:url)
        let recovered=open(url),row=recovered.contact(host,peer.id)
        precondition(!trusted(recovered) && otherKept(recovered) && waiting()==nil)
        precondition(row?.saved==false && row?.binding==nil && row?.controlDisplay==nil)

        // Forgetting stays the strictest result after a milder pending change.
        let last=folder.appendingPathComponent("strictest.json")
        let (strict,strictID)=trustedBook(last)
        try block()
        precondition(!strict.setTrust(strictID,enabled:false,binding:nil) && !strict.forget(strictID))
        precondition(!strict.setTrust(strictID,enabled:false,binding:nil))
        try unblock()
        let relaunched=open(last)
        precondition(relaunched.contact(host,peer.id)==nil && otherKept(relaunched) && waiting()==nil)
        print("PASS · una baja sin guardar sobrevive al reinicio, sin afectar a otros equipos ni a permisos nuevos")
    }
    @MainActor static func main()async throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        try deviceCredentialChecks(folder)
        try trustChecks(folder)
        try revocationChecks(folder)
        try restartChecks(folder)
        let bytes=Data((0..<932119).map{UInt8(truncatingIfNeeded:$0)})
        let source=folder.appendingPathComponent("original.bin")
        try bytes.write(to:source)
        let file=try DirectSource(source,streaming:true).item
        let max=try DirectFile(name:"large.bin",size:300_000_000_000,streaming:true)
        precondition(max.chunks==8_138_021 && max.packet.v==2 && max.packet.sha==nil)
        precondition(DirectFile(max.packet,streaming:true) != nil)
        precondition(DirectFile(max.packet,streaming:false)==nil)
        precondition((try? DirectFile(name:"large.bin",size:300_000_000_001,streaming:true))==nil)
        precondition((try? DirectFile(name:"large.bin",size:26_214_401,streaming:false))==nil)
        precondition(QuickIdentity.origin("https://Example.test:443/")=="https://example.test")
        precondition(QuickIdentity.origin("https://example.test/v2/live")==nil)
        precondition(QuickIdentity.origin("http://example.test")==nil)
        precondition(QuickIdentity.origin("https://name@example.test")==nil)
        let tag=QuickIdentity.tag(String(repeating:"0",count:64))
        precondition(QuickIdentity.number(tag)=="479920878050")
        let peer=QuickPeer(id:"479920878050",name:"Prueba",platform:"windows",tag:tag)
        let historyURL=folder.appendingPathComponent("local-test.json")
        let book=DirectHistory(url:historyURL)
        let row=book.record(origin:"https://example.test",peer:peer)
        precondition(book.entries.first?.preview==nil && book.contact("https://other.test",peer.id)==nil)
        book.renameAlias(row,"Estudio");book.setSaved(row,true)
        book.preview(row,Data([1,2,3]))
        let reopened=DirectHistory(url:historyURL)
        precondition(reopened.entries.first?.name=="Estudio" && reopened.entries.first?.preview != nil)
        reopened.forget(row)
        precondition(DirectHistory(url:historyURL).entries.isEmpty)
        var pixel:CVPixelBuffer?
        guard CVPixelBufferCreate(nil,320,180,kCVPixelFormatType_32BGRA,nil,&pixel)==kCVReturnSuccess,let pixel else{preconditionFailure("Synthetic frame")}
        CVPixelBufferLockBaseAddress(pixel,[])
        if let address=CVPixelBufferGetBaseAddress(pixel){memset(address,0,CVPixelBufferGetDataSize(pixel))}
        CVPixelBufferUnlockBaseAddress(pixel,[])
        let frame=RTCVideoFrame(buffer:RTCCVPixelBuffer(pixelBuffer:pixel),rotation:._90,timeStampNs:1)
        guard let jpeg=PairRemoteSurface.thumbnailJPEG(frame),let small=NSBitmapImageRep(data:jpeg) else{preconditionFailure("Synthetic preview")}
        precondition(small.pixelsHigh==240 && small.pixelsWide==135 && jpeg.count<96*1024)
        print("PASS · límite de 300 GB, identidad por origen, alias, miniatura remota y olvido")
        precondition(file.size==bytes.count && file.chunks>16)
        for unsafe in [".hidden","../file","a/b","a\\b","new\u{202e}name","x:foo","trailing.","be\nfore"] {
            precondition(!DirectFile.safe(unsafe))
        }
        let result=folder.appendingPathComponent("received.bin")
        do {
            let writer=try DirectSink(file,to:result)
            let reader=try DirectSource(source,streaming:true)
            while true {
                let block=try await reader.batch(16)
                if block.isEmpty {break}
                for part in block {try await writer.append(part)}
            }
            try await writer.finish(String(repeating:"a",count:64))
            preconditionFailure("Accepted bad digest")
        }catch DirectCode.Issue.checksum{}
        let modified=folder.appendingPathComponent("modified.bin")
        try bytes.write(to:modified)
        let transfer=try DirectSource(modified,streaming:true)
        try Data([1]).write(to:modified)
        do {_=try await transfer.batch(1);preconditionFailure("Truncation accepted")}catch DirectCode.Issue.changed{}
        precondition(!FileManager.default.fileExists(atPath:result.path))
        do {_=try DirectSink(file,to:source);preconditionFailure("Overwrote a file")}catch DirectCode.Issue.write{}
        print("PASS · nombres seguros, integridad y escritura sin sobrescribir")
        let pin=TransferPIN(url:folder.appendingPathComponent("test-pin.json"))
        let a=DirectSession(.create,manualHistory:reopened,pinStore:pin),b=DirectSession(.join)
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
        precondition(reopened.entries.isEmpty)
        b.confirm()
        try await wait("verified"){a.verifies && b.verifies}
        precondition(reopened.entries.count==1 && reopened.entries[0].number==nil && a.expiry==nil && b.expiry==nil)
        precondition(a.files.streaming && b.files.streaming)
        let displayPrefs=folder.appendingPathComponent("quality.json")
        let devices=DirectHistory(url:displayPrefs)
        let settingsID=devices.record(origin:"https://example.test",peer:peer,localTag:QuickIdentity.tag("test viewer"))
        devices.setVideoProfile(settingsID,PairVideo("480@15")!)
        let savedDevice=DirectHistory(url:displayPrefs)
        b.restoreVideo(from:savedDevice,id:settingsID)
        precondition(b.quality.wire=="480@15" && !b.canSetQuality && !savedDevice.entries[0].trusted)
        print("PASS · QR, vencimiento, vinculación de respuesta, rechazo de canales extra y confirmación mutua")
        a.files.choose(source)
        try await wait("file offered"){b.files.incoming != nil}
        precondition(b.files.received==0 && !a.files.accepted)
        b.files.cancel(b.files.incoming!.id)
        try await wait("declined"){!a.files.busy && !b.files.busy}
        b.files.choose(source)
        try await wait("unconfigured"){!b.files.busy && a.files.notice.contains("Configura")}
        precondition(a.files.incoming==nil)
        let testPIN=String(Int.random(in:100000...999999))
        let configured=await pin.set(testPIN,current:"")
        precondition(configured == .valid)
        b.files.choose(source)
        try await wait("PIN challenge"){b.files.pinRequest != nil}
        precondition(a.files.incoming==nil && !b.files.accepted)
        b.files.submitPIN("000000",id:b.files.pinRequest!)
        try await wait("wrong PIN"){!b.files.busy && !a.files.busy}
        precondition(a.files.incoming==nil && b.files.notice.contains("incorrecto"))
        a.files.choose(source);b.files.choose(source)
        try await wait("new challenge"){b.files.pinRequest != nil}
        b.files.submitPIN(testPIN,id:b.files.pinRequest!)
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
        try await wait("sharing"){a.screen == .sharing && b.screen == .watching}
        precondition(b.canSetQuality && !a.canSetQuality)
        try await wait("restored video preference"){a.quality.wire=="480@15" && b.quality.wire=="480@15" && b.pendingQuality==nil}
        b.displayLimitChanged(120)
        precondition(b.fpsLimit==120)
        b.setQuality(PairVideo("1080@120")!)
        try await wait("confirmed 120"){a.quality.wire=="1080@120" && b.quality==a.quality && b.pendingQuality==nil}
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="1080@120")
        KiwyShareSource.testDisplayLimit=90
        try await wait("source now 90"){a.quality.wire=="1080@90" && b.quality==a.quality && b.fpsLimit==90}
        b.displayLimitChanged(60)
        try await wait("viewer now 60"){a.quality.wire=="1080@60" && b.quality==a.quality}
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="1080@120")
        b.setResolution(720)
        try await wait("limited size change"){a.quality.wire=="720@60" && b.quality==a.quality}
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="720@120")
        KiwyShareSource.testDisplayLimit=120
        b.displayLimitChanged(120)
        try await wait("restored 120"){a.quality.wire=="720@120" && b.quality==a.quality && b.fpsLimit==120}
        precondition(a.control && b.control)
        b.setQuality(PairVideo("1080@120")!)
        try await wait("full profile"){a.quality.wire=="1080@120" && b.quality==a.quality && b.pendingQuality==nil}
        b.displayLimitChanged(60)
        try await wait("temporary 60"){a.quality.wire=="1080@60" && b.quality==a.quality && b.pendingQuality==nil}
        KiwyShareSource.rejectedVideo=PairVideo("1080@120")
        b.displayLimitChanged(120)
        try await wait("refused restoration"){b.pendingQuality==nil && !b.qualityError.isEmpty}
        KiwyShareSource.rejectedVideo=nil
        precondition(b.quality.wire=="1080@60" && DirectHistory(url:displayPrefs).entries.first?.videoProfile=="1080@120")
        b.setResolution(720)
        precondition(b.pendingQuality?.wire=="720@60")
        try await wait("size after refusal"){a.quality.wire=="720@60" && b.quality==a.quality && b.pendingQuality==nil}
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="720@120")
        print("PASS · una restauración rechazada no borra la tasa preferida al cambiar el tamaño")
        b.setQuality(PairVideo("480@15")!)
        try await wait("restore original"){a.quality.wire=="480@15" && b.quality==a.quality && b.pendingQuality==nil}
        KiwyShareSource.holdingVideo=true
        b.setQuality(PairVideo("720@120")!)
        try await wait("pending high rate"){KiwyShareSource.changingVideo}
        b.displayLimitChanged(60)
        b.expireQualityRequest()
        precondition(b.pendingQuality?.wire=="720@60")
        try await wait("adapted manual retry"){a.queuedVideo?.profile=="720@60"}
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="480@15")
        KiwyShareSource.holdingVideo=false
        try await wait("current after late result"){!KiwyShareSource.changingVideo && a.quality.wire=="720@60" && b.quality==a.quality && b.pendingQuality==nil}
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="720@120")
        print("PASS · 120 → 90 → 60 → 120, resolución, confirmación tardía y restauración por equipo")
        KiwyShareSource.holdingVideo=true
        b.setQuality(PairVideo("1080@60")!)
        try await wait("delayed reconfiguration"){KiwyShareSource.changingVideo}
        b.expireQualityRequest()
        precondition(b.pendingQuality==nil && !b.qualityError.isEmpty)
        let profile=PairVideo("720@30")!
        b.setQuality(PairVideo("480@24")!)
        try await wait("first retry queued"){a.queuedVideo?.profile=="480@24"}
        b.expireQualityRequest()
        b.setQuality(profile)
        try await wait("last retry wins"){a.queuedVideo?.profile==profile.wire}
        KiwyShareSource.rejectedVideo=profile
        KiwyShareSource.holdingVideo=false
        try await wait("rejected last request"){b.pendingQuality==nil && !b.qualityError.isEmpty}
        precondition(a.quality.wire=="1080@60" && b.quality==a.quality)
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="720@120")
        KiwyShareSource.rejectedVideo=nil
        b.setQuality(profile)
        try await wait("video quality"){a.quality==profile && b.quality==profile && b.pendingQuality==nil}
        precondition(a.control && b.control)
        let updated=DirectHistory(url:displayPrefs)
        precondition(updated.entries.first?.videoProfile=="720@30" && !updated.entries[0].trusted && !updated.entries[0].saved)
        b.setQuality(.automatic)
        try await wait("auto video"){a.quality == .automatic && b.quality == .automatic}
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile==nil)
        print("PASS · restauración y persistencia de resolución y fps por equipo sin otorgar confianza")
        print("PASS · calidad desde el visor, confirmación del anfitrión y vuelta a automático sin perder control")
        precondition(a.allowFiles && b.allowFiles)
        var notices:[String?]=[]
        let noticeObserver=a.files.noticeTokens.sink{notices.append($0)}
        b.files.choose([source,second,result])
        try await wait("one PIN for batch"){b.files.pinRequest != nil}
        precondition(notices==[nil] && a.files.incomingOffers.isEmpty && a.control && b.control)
        b.files.submitPIN(testPIN,id:b.files.pinRequest!)
        try await wait("selection"){a.files.incomingOffers.count==3}
        let token=a.files.incomingOfferID!
        precondition(notices==[nil,token] && a.files.reviewingOfferID==nil)
        let reviewed=a.files.reviewOffer(token)
        precondition(reviewed && notices==[nil,token,nil] && a.files.reviewingOfferID==token)
        precondition(a.files.destination==nil && a.files.received==0)
        precondition(!a.control && a.requested && b.control && !b.files.accepted)
        let batch=a.files.incomingOffers
        let first=folder.appendingPathComponent("renamed-a.bin"),last=folder.appendingPathComponent("renamed-c.bin")
        var sent=[String]()
        b.files.event={e,file in if e=="sent" {sent.append(file.id)}}
        a.files.approve([batch[0].id:first,batch[2].id:last])
        try await wait("batch saved"){!b.files.busy && !a.files.busy && a.files.lastSaved==last}
        let one=try Data(contentsOf:first),three=try Data(contentsOf:last)
        precondition(one==bytes && three==bytes && sent==[batch[0].id,batch[2].id])
        precondition(a.control && b.control)
        a.files.trustedSender={true}
        b.files.choose(source)
        try await wait("trusted requires local approval only"){a.files.incoming != nil}
        precondition(b.files.pinRequest==nil && !a.control && !b.files.accepted)
        let nextToken=a.files.incomingOfferID!
        let stale=a.files.reviewOffer(token)
        precondition(nextToken != token && !stale && a.files.reviewingOfferID==nil)
        precondition(notices==[nil,token,nil,nextToken])
        a.files.declineOffers()
        try await wait("control restored after rejection"){!b.files.busy && a.control && b.control}
        precondition(notices==[nil,token,nil,nextToken,nil])
        b.files.choose(source)
        try await wait("new offer"){a.files.incomingOfferID != nil}
        let withdrawn=a.files.incomingOfferID!
        b.files.cancel(b.files.outgoing!.id)
        try await wait("remote withdrawal"){!a.files.busy && a.control && b.control}
        precondition(notices==[nil,token,nil,nextToken,nil,withdrawn,nil])
        noticeObserver.cancel()
        print("PASS · aviso tras validar el NIP, revisión sin guardar, rechazo y cancelación remota")
        print("PASS · NIP de anfitrión, selección 1 y 3, nombres locales, aprobación y control restaurado")
        a.switchTarget(.window(54))
        try await wait("window only"){!a.switching && a.sharedTarget == .window(54)}
        precondition(!a.control && a.requested && b.control)
        a.switchTarget(.display(77))
        try await wait("back to main"){!a.switching && a.sharedTarget == .display(77) && a.control}
        // SyntheticMedia aborts if a view change ever overlaps a quality change.
        KiwyShareSource.holdingVideo=true
        b.setQuality(PairVideo("1080@30")!)
        try await wait("quality before view change"){KiwyShareSource.changingVideo}
        a.switchTarget(.window(54))
        precondition(a.switching && !a.control && a.requested)
        b.expireQualityRequest()
        b.setQuality(PairVideo("480@24")!)
        try await wait("queued during view change"){a.queuedVideo?.profile=="480@24"}
        b.expireQualityRequest()
        b.setQuality(PairVideo("720@24")!)
        try await wait("latest during view change"){a.queuedVideo?.profile=="720@24"}
        precondition(a.switching && a.sharedTarget == .display(77))
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile==nil)
        KiwyShareSource.holdingVideo=false
        try await wait("view then latest quality"){
            !a.switching && a.sharedTarget == .window(54) && a.quality.wire=="720@24" && b.quality==a.quality && b.pendingQuality==nil
        }
        precondition(!a.control && a.queuedVideo==nil && b.qualityError.isEmpty)
        precondition(DirectHistory(url:displayPrefs).entries.first?.videoProfile=="720@24")
        a.switchTarget(.display(77))
        try await wait("control after serialized change"){!a.switching && a.sharedTarget == .display(77) && a.control}
        print("PASS · cambio de vista y calidad en serie, con la última solicitud y sin control en la ventana")
        a.revoke()
        try await wait("revoked"){!a.control && !b.control && a.allowFiles && b.allowFiles}
        precondition(b.screen == .watching)
        KiwyShareSource.holdingVideo=true
        b.setQuality(PairVideo("480@30")!)
        try await wait("quality before stop"){KiwyShareSource.changingVideo}
        a.switchTarget(.window(54))
        precondition(a.switching)
        a.stop()
        precondition(a.phase == .entry && a.screen == .idle && !a.switching)
        try await wait("cancelled capture change"){!KiwyShareSource.changingVideo}
        KiwyShareSource.holdingVideo=false
        try await wait("release"){b.phase == .entry && b.screen == .idle}
        precondition(!a.verifies && !b.verifies && b.media.view.subviews.isEmpty)
        print("PASS · pantalla por segundo canal, retirada de control y cierre al perder el enlace")
        let old=DirectSession(.join,supportsStreaming:false)
        old.internet=false
        defer{old.stop()}
        a.begin()
        try await wait("v1 invite"){a.phase == .exchange}
        old.input=a.code;old.begin()
        try await wait("v1 reply"){old.phase == .exchange}
        a.input=old.code;a.apply()
        try await wait("v1 check"){a.phase == .compare && old.phase == .compare}
        a.confirm();old.confirm()
        try await wait("v1 handshake"){a.verifies && old.verifies}
        precondition(!a.files.streaming && !old.files.streaming)
        a.files.choose(source)
        try await wait("v1 offered"){old.files.incoming != nil}
        precondition(old.files.incoming?.sha==DirectCode.sha(bytes))
        let legacy=folder.appendingPathComponent("legacy.bin")
        old.files.accept(legacy)
        try await wait("v1 saved"){old.files.lastSaved==legacy && !a.files.busy}
        let legacyData=try Data(contentsOf:legacy)
        precondition(legacyData==bytes)
        a.files.choose(source)
        try await wait("offer timeout"){old.files.incoming != nil}
        old.files.expire(at:ProcessInfo.processInfo.systemUptime+121)
        try await wait("file timeout"){!a.files.busy && !old.files.busy}
        precondition(old.verifies && a.verifies)
        print("PASS · compatibilidad de 25 MiB y cancelación por inactividad sin cerrar sesión")
        a.stop();old.stop()
        try await parallelChecks(folder,[source,second,result],bytes,pin)
        try await screenMessageChecks()
        try await sequentialChecks(source,pin)
    }
    @MainActor private static func connect(_ a:DirectSession,_ b:DirectSession)async throws {
        a.internet=false;b.internet=false
        a.begin()
        try await wait("pair invite"){a.phase == .exchange}
        b.input=a.code;b.begin()
        try await wait("pair reply"){b.phase == .exchange}
        a.input=b.code;a.apply()
        try await wait("pair check"){a.phase == .compare && b.phase == .compare}
        precondition(!a.independentScreen && !b.independentScreen && !a.screenAvailable && !b.screenAvailable)
        a.confirm();b.confirm()
        try await wait("pair verified"){a.verifies && b.verifies}
    }
    // Same machine, synthetic frames. The large source is sparse and never completes.
    @MainActor private static func parallelChecks(_ parent:URL,_ sources:[URL],_ bytes:Data,_ pin:TransferPIN)async throws {
        let folder=parent.appendingPathComponent("parallel",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let a=DirectSession(.create,pinStore:pin),b=DirectSession(.join)
        defer{a.stop();b.stop()}
        try await connect(a,b)
        precondition(a.independentScreen && b.independentScreen && !a.canStopScreen)
        func targets(_ files:DirectFiles,_ prefix:String)->[(id:String,url:URL)] {
            files.incomingOffers.enumerated().map{(id:$1.id,url:folder.appendingPathComponent(prefix+String($0)+".bin"))}
        }
        func check(_ saved:[(id:String,url:URL)])throws {
            for item in saved {
                let data=try Data(contentsOf:item.url)
                precondition(data==bytes)
            }
        }

        // A batch that is approved and changes file while the screen is only offered.
        a.files.choose(sources)
        try await wait("batch before screen"){b.files.incomingOffers.count==3}
        precondition(a.files.busy && a.screenAvailable)
        a.share(control:true)
        try await wait("screen during batch"){b.screen == .offered}
        precondition(!b.allowFiles && b.screenAvailable && !b.files.accepted)
        let received=targets(b.files,"viewer-")
        b.files.approve(Dictionary(uniqueKeysWithValues:received.map{($0.id,$0.url)}))
        try await wait("batch across the offer"){b.files.lastSaved==received[2].url && !a.files.busy && !b.files.busy}
        try check(received)
        precondition(a.screen == .creating && b.screen == .offered)
        b.stopScreen()
        precondition(b.screen == .idle && b.verifies)
        try await wait("rejected screen"){a.screen == .idle}
        precondition(a.verifies && b.verifies && a.notice.contains("no aceptó") && !a.control && !a.requested)

        // The same in the other direction. A pending decision on the host blocks its screen.
        b.files.choose(sources[0])
        try await wait("PIN before screen"){b.files.pinRequest != nil}
        precondition(!a.screenAvailable)
        a.share(control:true)
        precondition(a.screen == .idle)
        b.files.cancel(b.files.outgoing!.id)
        try await wait("PIN cancelled"){!a.files.busy && !b.files.busy}
        a.files.trustedSender={true}
        b.files.choose(sources)
        try await wait("host batch"){a.files.incomingOffers.count==3}
        a.share(control:true)
        precondition(!a.screenAvailable && a.screen == .idle)
        let hosted=targets(a.files,"host-")
        a.files.approve(Dictionary(uniqueKeysWithValues:hosted.map{($0.id,$0.url)}))
        a.share(control:false)
        precondition(a.screen == .creating && a.files.receivingBatch != nil && !a.allowFiles)
        try await wait("host batch across negotiation"){a.files.lastSaved==hosted[2].url && !a.files.busy && !b.files.busy}
        try check(hosted)
        try await wait("offer after batch"){b.screen == .offered}
        a.stopScreen()
        try await wait("withdrawn screen"){b.screen == .idle}
        precondition(a.verifies && b.verifies && b.notice.contains("retiró"))
        print("PASS · lotes en ambos sentidos durante la negociación, rechazo y retirada de la pantalla")

        // Screen first, then one transfer in each direction.
        let large=folder.appendingPathComponent("large.bin")
        precondition(FileManager.default.createFile(atPath:large.path,contents:nil))
        let handle=try FileHandle(forWritingTo:large)
        try handle.truncate(atOffset:3_000_000_000)
        try handle.close()
        a.share(control:true)
        try await wait("first screen"){b.screen == .offered}
        b.viewScreen()
        try await wait("first screen live"){a.screen == .sharing && b.screen == .watching && a.control && b.control}
        b.setQuality(PairVideo("480@24")!)
        try await wait("quality of this screen"){a.quality.wire=="480@24" && b.quality==a.quality && b.pendingQuality==nil}
        a.files.choose(large)
        try await wait("file to viewer"){b.files.incoming != nil}
        b.files.accept(folder.appendingPathComponent("to-viewer.bin"))
        b.files.choose(large)
        try await wait("file to host"){a.files.incoming != nil}
        precondition(!a.control && !a.screenAvailable)
        a.switchTarget(.window(54))
        precondition(!a.switching)
        a.files.accept(folder.appendingPathComponent("to-host.bin"))
        try await wait("both directions"){a.files.received>0 && b.files.received>0 && a.control}
        a.switchTarget(.window(54))
        precondition(a.switching && a.files.busy)
        try await wait("view change during files"){!a.switching && a.sharedTarget == .window(54)}
        a.switchTarget(.display(77))
        try await wait("control back during files"){!a.switching && a.sharedTarget == .display(77) && a.control}
        b.files.cancel(b.files.outgoing!.id)
        try await wait("one direction cancelled"){a.files.incoming==nil && b.files.outgoing==nil}
        precondition(a.files.outgoing != nil && a.screen == .sharing && b.screen == .watching && a.control)

        // Withdrawn control does not return with the next screen.
        a.revoke()
        try await wait("control withdrawn"){!a.control && !b.control}
        a.stopScreen()
        precondition(a.screen == .idle && a.files.outgoing != nil)
        try await wait("only the screen ended"){b.screen == .idle}
        var progress=b.files.received
        try await wait("file after screen"){b.files.received>progress}
        a.share(control:false)
        try await wait("second screen"){b.screen == .offered}
        b.viewScreen()
        try await wait("second screen live"){a.screen == .sharing && b.screen == .watching}
        try await wait("kept preference"){a.quality.wire=="480@24" && b.quality==a.quality && b.pendingQuality==nil}
        precondition(!a.control && !b.control && !a.requested && !b.requested && a.files.outgoing != nil)
        a.switchTarget(.window(999))
        try await wait("failed capture"){a.screen == .idle && b.screen == .idle}
        precondition(a.verifies && b.verifies && a.notice.contains("no disponible"))
        progress=b.files.received
        try await wait("file after failure"){b.files.received>progress}

        // The viewer leaves the screen, and closing the session still closes everything.
        a.share(control:false)
        try await wait("third screen"){b.screen == .offered}
        b.viewScreen()
        try await wait("third screen live"){a.screen == .sharing && b.screen == .watching}
        b.stopScreen()
        try await wait("viewer left"){a.screen == .idle}
        precondition(a.verifies && b.verifies && a.files.outgoing != nil && b.files.destination != nil)
        a.stop()
        try await wait("session closed"){b.phase == .entry && !a.files.busy && !b.files.busy}
        print("PASS · pantalla y archivos en ambos sentidos, cancelación separada, fallo de captura y cierre total")
    }
    @MainActor private static func rawPeer(_ host:DirectSession,parallel:Bool)async throws->DirectLink {
        let peer=DirectLink(creator:false,internet:false,supportsParallel:parallel)
        host.internet=false;host.begin()
        try await wait("raw invite"){host.phase == .exchange}
        let reply=try await peer.join(host.code)
        host.input=reply.value;host.apply()
        try await wait("raw check"){host.phase == .compare && peer.opened}
        host.confirm();peer.confirm()
        try await wait("raw verified"){host.verifies && peer.verified}
        return peer
    }
    @MainActor private static func screenMessageChecks()async throws {
        let host=DirectSession(.create)
        let peer=try await rawPeer(host,parallel:true)
        defer{host.stop();peer.close()}
        var inbox=[DirectPacket]()
        peer.onPacket={inbox.append($0)}
        host.share(control:false)
        try await wait("named offer"){inbox.contains{$0.t=="offer"}}
        let first=inbox.last{$0.t=="offer"}?.id ?? ""
        let other=String(repeating:"0",count:32)
        precondition(DirectFile.validID(first) && first != other)
        peer.send(DirectPacket(t:"screenEnd",id:other))
        peer.send(DirectPacket(t:"answer",id:other,sdp:"v=0"))
        try await Task.sleep(nanoseconds:300_000_000)
        precondition(host.verifies && host.screen == .creating)
        peer.send(DirectPacket(t:"screenEnd",id:first))
        try await wait("matching end"){host.screen == .idle}
        host.share(control:false)
        try await wait("next offer"){inbox.filter{$0.t=="offer"}.count==2}
        let next=inbox.last{$0.t=="offer"}?.id ?? ""
        precondition(DirectFile.validID(next) && next != first)
        // Late messages about the first screen never reach the second one.
        peer.send(DirectPacket(t:"answer",id:first,sdp:"v=0"))
        peer.send(DirectPacket(t:"screenEnd",id:first))
        try await Task.sleep(nanoseconds:300_000_000)
        precondition(host.verifies && host.screen == .creating && !inbox.contains{$0.t=="screenEnd"})
        host.stopScreen()
        try await wait("local end"){inbox.contains{$0.t=="screenEnd" && $0.id==next}}
        precondition(host.verifies && host.screen == .idle)
        peer.send(DirectPacket(t:"screenEnd",id:"not an id"))
        try await wait("invalid end"){host.phase == .entry}
        print("PASS · identificador por pantalla, mensajes tardíos ignorados y cierre sin eco")
    }
    // A peer with streaming v2 that never announced independent screens.
    @MainActor private static func sequentialChecks(_ source:URL,_ pin:TransferPIN)async throws {
        let host=DirectSession(.create)
        let peer=try await rawPeer(host,parallel:false)
        defer{host.stop();peer.close()}
        var offer:DirectPacket?
        peer.onPacket={if $0.t=="offer" {offer=$0}}
        precondition(!host.independentScreen && !peer.parallel && host.files.streaming)
        host.share(control:false)
        try await wait("legacy offer"){offer != nil}
        precondition(offer?.id==nil && !host.canStopScreen)
        host.stopScreen()
        precondition(host.screen == .creating)
        host.stop()

        let a=DirectSession(.create,pinStore:pin),b=DirectSession(.join,supportsParallel:false)
        defer{a.stop();b.stop()}
        try await connect(a,b)
        precondition(!a.independentScreen && !b.independentScreen && a.files.streaming)
        a.files.choose(source)
        try await wait("legacy file"){b.files.incoming != nil}
        a.share(control:false)
        precondition(!a.screenAvailable && a.screen == .idle)
        b.files.cancel(b.files.incoming!.id)
        try await wait("legacy file cancelled"){!a.files.busy && !b.files.busy}
        a.share(control:false)
        try await wait("legacy screen"){b.screen == .offered}
        b.stopScreen()
        precondition(b.screen == .offered && !b.canStopScreen)
        b.viewScreen()
        try await wait("legacy screen live"){a.screen == .sharing && b.screen == .watching}
        b.stop()
        try await wait("legacy close"){a.phase == .entry && a.screen == .idle}
        print("PASS · sin capacidad mutua se conservan el formato y la conducta anteriores")
    }
}
