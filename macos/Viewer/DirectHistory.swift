import Foundation
import Combine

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
    @discardableResult func record(origin:String?=nil,peer:QuickPeer?=nil)->UUID {
        let number=peer?.id
        let old=entries.first{$0.origin==origin && $0.number==number && number != nil && origin != nil}
        var item=old ?? DirectContact(id:UUID(),number:number,origin:origin,alias:"",saved:false)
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
    func setSaved(_ id:UUID,_ value:Bool){change(id){$0.saved=value;if !value {$0.preview=nil}}}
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
