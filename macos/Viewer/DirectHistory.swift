import Foundation
import Combine

/// Local consent is tied to both complete identities, never just the displayed
/// number. Store only the coordinator's public tags, never the device secret.
struct QuickBinding:Codable,Equatable {
    let origin:String
    let localNumber:String
    let localTag:String
    let remoteNumber:String
    let remoteTag:String

    init?(origin:String,localTag:String,peer:QuickPeer) {
        guard let normalized=QuickIdentity.origin(origin),let local=QuickIdentity.number(localTag),
              peer.valid,local != peer.id else{return nil}
        self.origin=normalized;localNumber=local;self.localTag=localTag
        remoteNumber=peer.id;remoteTag=peer.tag
    }
}

/// Identity is scoped to a coordinator. An ordinary manual code is single use,
/// so it produces a history entry, never a reusable sign-in or a device number.
struct DirectContact:Identifiable,Codable {
    let id:UUID
    var number:String?
    var origin:String?
    var tag:String?
    var label:String?
    var platform:String?
    var alias:String
    var lastSeen:Date?
    var saved:Bool
    var preview:Data?
    // Absent in contacts made before 0.8.1. Old contacts remain manual until
    // the first verified connection with this Mac's current identity.
    var binding:QuickBinding?
    var automatic:Bool?
    // Only an explicit host grant can attach a display to a trusted contact.
    var controlDisplay:String?
    var pinned:Bool?
    var videoProfile:String?
    var canTrust:Bool {
        guard saved,lastSeen != nil,let binding else{return false}
        return origin==binding.origin && QuickIdentity.origin(binding.origin)==binding.origin &&
            number==binding.remoteNumber && tag==binding.remoteTag &&
            QuickIdentity.number(binding.localTag)==binding.localNumber &&
            QuickIdentity.number(binding.remoteTag)==binding.remoteNumber &&
            binding.localNumber != binding.remoteNumber
    }
    var trusted:Bool {canTrust && automatic==true}
    var name:String {
        if !alias.isEmpty {return alias}
        if let label {return label}
        if let number {return Self.display(number)}
        return "Conexión por código"
    }
    static func display(_ number:String)->String {
        stride(from:0,to:number.count,by:4).map{String(number.dropFirst($0).prefix(4))}.joined(separator:" ")
    }
    static func number(_ raw:String)->String? {
        let digits=raw.replacingOccurrences(of:" ",with:"").replacingOccurrences(of:"-",with:"")
        guard digits.utf8.count==12,digits.utf8.allSatisfy({(48...57).contains($0)}) else{return nil}
        return digits
    }
}

/// What a rejected write was taking away. Operations only accumulate, so a
/// milder one can never replace a stricter one.
private struct Revocation:OptionSet {
    let rawValue:Int
    static let trust=Revocation(rawValue:1)
    static let unsave=Revocation(rawValue:2)
    static let identity=Revocation(rawValue:4)
    static let forget=Revocation(rawValue:8)

    static func between(_ old:DirectContact,_ new:DirectContact?)->Revocation {
        guard let new else{return .forget}
        var lost:Revocation=[]
        if (old.automatic==true && new.automatic != true) || (old.controlDisplay != nil && new.controlDisplay==nil) {lost.insert(.trust)}
        if old.saved && !new.saved {lost.insert(.unsave)}
        if old.binding != nil && new.binding==nil {lost.insert(.identity)}
        return lost
    }
    func apply(to contact:DirectContact)->DirectContact? {
        if contains(.forget) {return nil}
        var row=contact
        // Every operation, including one from a newer version, ends the grant.
        if !isEmpty {row.automatic=nil;row.controlDisplay=nil}
        if contains(.unsave) {row.saved=false;row.preview=nil;row.pinned=nil}
        if contains(.identity) {row.binding=nil}
        return row
    }
}

@MainActor final class DirectHistory:ObservableObject {
    static let shared=DirectHistory(revocationDefaults:.standard)
    static let revocationsKey="KiwyPendingRevocations"
    @Published private(set) var entries:[DirectContact]=[]
    // Storage problems only. An invalid alias must not look like a disk failure.
    @Published private(set) var error=""
    @Published private(set) var aliasError=""
    private let url:URL?
    // Never replace a file that couldn't be read. It may hold pinned identities.
    private var unreadable=false
    // A revocation applies in memory at once, even while the disk is behind.
    // Preferences keep only row ids and operations until the history is saved.
    private let revocationDefaults:UserDefaults?
    private var pending:[UUID:Revocation]=[:]
    init(url:URL?=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
        .appendingPathComponent("Kiwy Remote",isDirectory:true).appendingPathComponent("DirectHistory.json"),
         revocationDefaults:UserDefaults?=nil) {
        self.url=url;self.revocationDefaults=revocationDefaults
        for (key,value) in revocationDefaults?.dictionary(forKey:Self.revocationsKey) ?? [:] {
            if let id=UUID(uuidString:key),let raw=value as? Int {pending[id]=Revocation(rawValue:raw)}
        }
        guard let url else{return}
        do {
            var info=stat()
            if lstat(url.path,&info) != 0 {
                // Only a missing file is a new history. Anything else is inaccessible.
                guard errno==ENOENT else{throw CocoaError(.fileReadUnknown)}
                return
            }
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            guard data.count<=32*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
            let rows=try JSONDecoder().decode([DirectContact].self,from:data)
            if pending.isEmpty {entries=rows}
            else {
                // Never publish the old grants, even if this retry fails too.
                entries=rows.compactMap{(pending[$0.id] ?? []).apply(to:$0)}
                update(entries,revoking:true)
            }
        } catch {unreadable=true;self.error="No se pudo abrir el historial de esta Mac. No se modificará y el acceso automático está desactivado."}
    }
    func contact(_ origin:String,_ number:String)->DirectContact? {
        entries.first{$0.origin==origin && $0.number==number}
    }
    private func remember(_ rows:[DirectContact]) {
        let kept=Dictionary(rows.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        for old in entries {
            let lost=Revocation.between(old,kept[old.id])
            if !lost.isEmpty {pending[old.id,default:[]].formUnion(lost)}
        }
        guard !pending.isEmpty,let revocationDefaults else{return}
        var stored:[String:Int]=[:]
        for (id,lost) in pending {stored[id.uuidString]=lost.rawValue}
        revocationDefaults.set(stored,forKey:Self.revocationsKey)
        // The app may close right after this.
        revocationDefaults.synchronize()
    }
    /// A failed write discards the change unless it removes access. That removal
    /// survives a relaunch and goes into the next successful write.
    @discardableResult private func update(_ rows:[DirectContact],revoking:Bool=false)->Bool {
        guard !unreadable else{return false}
        if let url {
            do {
                let parent=url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let temp=parent.appendingPathComponent(".history-"+UUID().uuidString)
                let data=try JSONEncoder().encode(rows)
                guard data.count<=32*1024*1024,FileManager.default.createFile(atPath:temp.path,contents:nil,attributes:[.posixPermissions:0o600]) else{throw CocoaError(.fileWriteUnknown)}
                defer{try? FileManager.default.removeItem(at:temp)}
                let handle=try FileHandle(forWritingTo:temp)
                try handle.write(contentsOf:data)
                try handle.close()
                guard rename(temp.path,url.path)==0 else{throw CocoaError(.fileWriteUnknown)}
            } catch {
                self.error="No se pudo guardar el historial local."
                if revoking {remember(rows);entries=rows}
                return false
            }
        }
        error="";entries=rows
        if !pending.isEmpty {
            pending=[:]
            revocationDefaults?.removeObject(forKey:Self.revocationsKey)
        }
        return true
    }
    @discardableResult func record(origin:String?=nil,peer:QuickPeer?=nil,localTag:String?=nil)->UUID {
        let number=peer?.id
        let old=entries.first{$0.origin==origin && $0.number==number && number != nil && origin != nil}
        var item=old ?? DirectContact(id:UUID(),number:number,origin:origin,alias:"",saved:false)
        var binding:QuickBinding?
        if let origin,let localTag,let peer {binding=QuickBinding(origin:origin,localTag:localTag,peer:peer)}
        if item.binding != binding || !item.trusted {item.automatic=nil;item.controlDisplay=nil}
        if item.tag != peer?.tag {item.videoProfile=nil}
        item.binding=binding
        item.lastSeen=Date();item.tag=peer?.tag;item.label=peer?.name;item.platform=peer?.platform
        var recent=0
        let rows=([item]+entries.filter{$0.id != item.id}).filter { row in
            if row.saved {return true}
            recent+=1
            return recent<=50
        }
        update(rows,revoking:old?.automatic==true && item.automatic != true)
        return item.id
    }
    @discardableResult private func change(_ id:UUID,revoking:Bool=false,_ edit:(inout DirectContact)->Void)->Bool {
        var rows=entries
        guard let index=rows.firstIndex(where:{$0.id==id}) else{return false}
        edit(&rows[index])
        return update(rows,revoking:revoking)
    }
    func setVideoProfile(_ id:UUID, _ value:PairVideo) {
        change(id) { if $0.binding != nil { $0.videoProfile = value == .automatic ? nil:value.wire } }
    }
    func pin(_ id:UUID,_ value:Bool){
        change(id){if $0.saved {$0.pinned=value ? true:nil}}
    }
    @discardableResult func setSaved(_ id:UUID,_ value:Bool)->Bool {
        change(id,revoking:!value){$0.saved=value;if !value {$0.preview=nil;$0.automatic=nil;$0.controlDisplay=nil;$0.pinned=nil}}
    }
    func isTrusted(origin:String,localTag:String,peer:QuickPeer)->Bool {
        guard !unreadable,let current=QuickBinding(origin:origin,localTag:localTag,peer:peer),
              let entry=contact(current.origin,current.remoteNumber) else{return false}
        return entry.trusted && entry.binding==current
    }
    @discardableResult func setTrust(_ id:UUID,enabled:Bool,binding:QuickBinding?)->Bool {
        guard let item=entries.first(where:{$0.id==id}) else{return false}
        if enabled {
            guard item.canTrust,let binding,item.binding==binding else{return false}
        }
        let stored=change(id,revoking:!enabled){$0.automatic=enabled ? true:nil;$0.controlDisplay=nil}
        return stored && entries.first(where:{$0.id==id})?.trusted==enabled
    }
    func authorizeControl(_ id:UUID,binding:QuickBinding,display:String)->Bool {
        guard !unreadable,!display.isEmpty,var item=entries.first(where:{$0.id==id}),
              item.binding==binding else{return false}
        item.saved=true
        guard item.canTrust else{return false}
        let stored=change(id){$0.saved=true;$0.automatic=true;$0.controlDisplay=display}
        return stored && entries.first(where:{$0.id==id})?.controlDisplay==display
    }
    func invalidateLocalIdentity(origin:String,keeping tag:String?=nil) {
        var rows=entries,changed=false
        for index in rows.indices where rows[index].origin==origin {
            guard let known=rows[index].binding,known.localTag != tag else{continue}
            rows[index].binding=nil;rows[index].automatic=nil;rows[index].controlDisplay=nil;changed=true
        }
        // Activation also retries a revocation the disk rejected earlier.
        if changed || !pending.isEmpty {update(rows,revoking:true)}
    }
    @discardableResult func renameAlias(_ id:UUID,_ value:String)->Bool {
        let clean=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard clean.count<=48,clean.range(of:#"[\p{Cc}\p{Cf}]"#,options:.regularExpression)==nil else{
            aliasError="Usa un alias de hasta 48 caracteres en una línea.";return false
        }
        aliasError=""
        return change(id){$0.alias=clean}
    }
    func preview(_ id:UUID,_ data:Data?){
        guard (data?.count ?? 0)<=96*1024 else{return}
        change(id){if $0.saved {$0.preview=data}}
    }
    @discardableResult func forget(_ id:UUID)->Bool {update(entries.filter{$0.id != id},revoking:true)}
    func clearRecent(){update(entries.filter(\.saved))}
}
