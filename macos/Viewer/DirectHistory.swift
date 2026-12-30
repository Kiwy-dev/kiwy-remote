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

@MainActor final class DirectHistory:ObservableObject {
    static let shared=DirectHistory()
    @Published private(set) var entries:[DirectContact]=[]
    @Published private(set) var error=""
    private let url:URL?
    init(url:URL?=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
        .appendingPathComponent("Kiwy Remote",isDirectory:true).appendingPathComponent("DirectHistory.json")) {
        self.url=url
        guard let url,FileManager.default.fileExists(atPath:url.path) else{return}
        do {
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            guard data.count<=32*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
            entries=try JSONDecoder().decode([DirectContact].self,from:data)
        } catch {self.error="No se pudo abrir el historial de esta Mac."}
    }
    func contact(_ origin:String,_ number:String)->DirectContact? {
        entries.first{$0.origin==origin && $0.number==number}
    }
    private func update(_ rows:[DirectContact]) {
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
            } catch {self.error="No se pudo guardar el historial local.";return}
        }
        error="";entries=rows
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
        update(rows)
        return item.id
    }
    private func change(_ id:UUID,_ edit:(inout DirectContact)->Void){
        var rows=entries
        guard let index=rows.firstIndex(where:{$0.id==id}) else{return}
        edit(&rows[index]);update(rows)
    }
    func setVideoProfile(_ id:UUID, _ value:PairVideo) {
        change(id) { if $0.binding != nil { $0.videoProfile = value == .automatic ? nil:value.wire } }
    }
    func pin(_ id:UUID,_ value:Bool){
        change(id){if $0.saved {$0.pinned=value ? true:nil}}
    }
    func setSaved(_ id:UUID,_ value:Bool){
        change(id){$0.saved=value;if !value {$0.preview=nil;$0.automatic=nil;$0.controlDisplay=nil;$0.pinned=nil}}
    }
    func isTrusted(origin:String,localTag:String,peer:QuickPeer)->Bool {
        guard error.isEmpty,let current=QuickBinding(origin:origin,localTag:localTag,peer:peer),
              let entry=contact(current.origin,current.remoteNumber) else{return false}
        return entry.trusted && entry.binding==current
    }
    @discardableResult func setTrust(_ id:UUID,enabled:Bool,binding:QuickBinding?)->Bool {
        guard let item=entries.first(where:{$0.id==id}) else{return false}
        if enabled {
            guard item.canTrust,let binding,item.binding==binding else{return false}
        }
        change(id){$0.automatic=enabled ? true:nil;$0.controlDisplay=nil}
        return error.isEmpty && entries.first(where:{$0.id==id})?.trusted==enabled
    }
    func authorizeControl(_ id:UUID,binding:QuickBinding,display:String)->Bool {
        guard error.isEmpty,!display.isEmpty,var item=entries.first(where:{$0.id==id}),
              item.binding==binding else{return false}
        item.saved=true
        guard item.canTrust else{return false}
        change(id){$0.saved=true;$0.automatic=true;$0.controlDisplay=display}
        return error.isEmpty && entries.first(where:{$0.id==id})?.controlDisplay==display
    }
    func invalidateLocalIdentity(origin:String,keeping tag:String?=nil) {
        var rows=entries,changed=false
        for index in rows.indices where rows[index].origin==origin {
            guard let known=rows[index].binding,known.localTag != tag else{continue}
            rows[index].binding=nil;rows[index].automatic=nil;rows[index].controlDisplay=nil;changed=true
        }
        if changed {update(rows)}
    }
    func renameAlias(_ id:UUID,_ value:String) {
        let clean=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard clean.count<=48,clean.range(of:#"[\p{Cc}\p{Cf}]"#,options:.regularExpression)==nil else{
            self.error="Usa un alias de hasta 48 caracteres en una línea.";return
        }
        change(id){$0.alias=clean}
    }
    func preview(_ id:UUID,_ data:Data?){
        guard (data?.count ?? 0)<=96*1024 else{return}
        change(id){if $0.saved {$0.preview=data}}
    }
    func forget(_ id:UUID){update(entries.filter{$0.id != id})}
    func clearRecent(){update(entries.filter(\.saved))}
}
