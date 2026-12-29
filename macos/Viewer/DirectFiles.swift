import Foundation
import Combine
import Darwin

struct DirectFile {
    typealias Issue=DirectCode.Issue
    static let maxBytes=25*1024*1024
    static let chunk=12288
    let id:String,name:String,sha:String
    let size:Int
    var chunks:Int {(size+Self.chunk-1)/Self.chunk}
    var label:String {name+"  ·  "+ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.binary)}
    static func safe(_ leaf:String)->Bool {
        !leaf.isEmpty && leaf.utf8.count<=240 && !leaf.hasPrefix(".") && !leaf.hasSuffix(".") &&
        leaf==leaf.trimmingCharacters(in:.whitespacesAndNewlines) &&
        leaf.range(of:#"[\p{Cc}\p{Cf}/\\:*?"<>|]"#,options:.regularExpression)==nil
    }
    static func validID(_ id:String)->Bool {
        id.range(of:#"^[0-9a-f]{32}\z"#,options:.regularExpression) != nil
    }
    init?(_ message:DirectPacket) {
        guard let id=message.id,Self.validID(id),let name=message.name,Self.safe(name),
              let size=message.size,(1...Self.maxBytes).contains(size),let sha=message.sha,
              sha.range(of:#"^[0-9a-f]{64}\z"#,options:.regularExpression) != nil else{return nil}
        self.id=id;self.name=name;self.size=size;self.sha=sha
    }
    init(name:String,bytes:Data)throws {
        guard Self.safe(name),(1...Self.maxBytes).contains(bytes.count) else{throw Issue.badFile}
        var rng=SystemRandomNumberGenerator()
        self.id=(0..<16).map{_ in String(format:"%02x",UInt8.random(in:0...255,using:&rng))}.joined()
        self.name=name;size=bytes.count;sha=DirectCode.sha(bytes)
    }
    static func read(_ url:URL)throws->(DirectFile,Data) {
        guard url.isFileURL,safe(url.lastPathComponent) else{throw Issue.badFile}
        let fd=Darwin.open(url.path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        guard fd>=0 else{throw Issue.badFile}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer{try? file.close()}
        var info=stat()
        guard fstat(fd,&info)==0,(info.st_mode&S_IFMT)==S_IFREG,info.st_size>0,info.st_size<=Self.maxBytes else{throw Issue.badFile}
        guard let data=try file.read(upToCount:Int(info.st_size)+1),data.count==info.st_size else{throw Issue.badFile}
        return (try DirectFile(name:url.lastPathComponent,bytes:data),data)
    }
    func save(_ data:Data,to destination:URL)throws {
        guard destination.isFileURL,Self.safe(destination.lastPathComponent) else{throw Issue.write}
        guard data.count==size,DirectCode.sha(data)==sha else{throw Issue.checksum}
        // Keep incomplete data out of the destination. RENAME_EXCL prevents an
        // existing file or a symlink from being replaced after the save panel.
        let tmp=destination.deletingLastPathComponent().appendingPathComponent(".kiwy-"+UUID().uuidString)
        let fd=Darwin.open(tmp.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw Issue.write}
        defer{Darwin.unlink(tmp.path)}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        try file.write(contentsOf:data)
        try file.close()
        try Task.checkCancellation()
        guard renamex_np(tmp.path,destination.path,UInt32(RENAME_EXCL))==0 else{throw Issue.write}
    }
}

/// At most one transfer per direction. Data lives in memory until its advertised
/// size and SHA256 match. The other peer never supplies a directory.
@MainActor final class DirectFiles:ObservableObject {
    typealias Issue=DirectCode.Issue
    @Published private(set) var incoming:DirectFile?
    @Published private(set) var outgoing:DirectFile?
    @Published private(set) var sent=0
    @Published private(set) var received=0
    @Published private(set) var accepted=false
    @Published private(set) var preparing=false
    @Published private(set) var destination:URL?
    @Published private(set) var lastSaved:URL?
    @Published private(set) var notice=""
    var event:((String,DirectFile)->Void)?
    private var content=Data(),incomingBytes=Data()
    private var next=0,ack=0
    private var read:Task<Void,Never>?
    private var saving:Task<Void,Never>?
    private var outgoingTimer:Task<Void,Never>?,incomingTimer:Task<Void,Never>?
    private weak var link:DirectLink?

    var busy:Bool {preparing || outgoing != nil || incoming != nil}
    func bind(_ link:DirectLink){self.link=link}
    func choose(_ url:URL) {
        guard let link,link.verified,!preparing,outgoing==nil else{return}
        preparing=true;notice=""
        read=Task { [weak self] in
            let result=await Task.detached(priority:.userInitiated){try DirectFile.read(url)}.result
            guard let self,!Task.isCancelled,link.verified else{return}
            self.preparing=false
            guard case .success(let (file,bytes))=result else{self.notice=Issue.badFile.localizedDescription;return}
            self.content=bytes;self.outgoing=file
            if link.send(DirectPacket(t:"file",id:file.id,name:file.name,size:file.size,sha:file.sha)){self.timer(file.id)}
        }
    }
    func accept(_ url:URL) {
        guard let file=incoming,let link,link.verified,destination==nil else{return}
        guard url.isFileURL,DirectFile.safe(url.lastPathComponent),!FileManager.default.fileExists(atPath:url.path) else{
            notice=Issue.write.localizedDescription;return
        }
        destination=url
        if link.send(DirectPacket(t:"accept",id:file.id)){timer(file.id)}
    }
    private func timer(_ id:String) {
        let task=Task { [weak self] in
            try? await Task.sleep(nanoseconds:120_000_000_000)
            if !Task.isCancelled {self?.cancel(id,"Pasaron dos minutos sin actividad. Transferencia cancelada.")}
        }
        if outgoing?.id==id {outgoingTimer?.cancel();outgoingTimer=task}
        else {incomingTimer?.cancel();incomingTimer=task}
    }
    func cancel(_ id:String,_ reason:String="Transferencia cancelada.") {
        guard outgoing?.id==id || incoming?.id==id else{return}
        if outgoing?.id==id {clearOutgoing()} else {clearIncoming()}
        notice=reason
        link?.send(DirectPacket(t:"cancel",id:id))
    }
    private func clearIncoming() {
        incomingTimer?.cancel();incomingTimer=nil
        saving?.cancel();saving=nil;destination=nil
        incoming=nil;incomingBytes=Data();received=0
    }
    private func clearOutgoing() {
        outgoingTimer?.cancel();outgoingTimer=nil
        read?.cancel();read=nil;preparing=false;accepted=false
        outgoing=nil;content=Data();next=0;ack=0;sent=0
    }
    func stop() {
        clearIncoming();clearOutgoing()
        link=nil;lastSaved=nil;notice=""
    }
    func receive(_ packet:DirectPacket,allowRequest:Bool) {
        guard let link,link.verified,let id=packet.id,DirectFile.validID(id) else{return}
        if packet.t=="file" {
            guard allowRequest,incoming==nil,outgoing?.id != id,let file=DirectFile(packet) else{
                link.send(DirectPacket(t:"cancel",id:id));return
            }
            incoming=file;notice="";timer(id);event?("file",file)
            return
        }
        if packet.t=="cancel" {
            if incoming?.id==id {clearIncoming()} else if outgoing?.id==id {clearOutgoing()} else{return}
            notice="El otro equipo canceló la transferencia.";return
        }
        if let file=outgoing,file.id==id {
            switch packet.t {
            case "accept" where !accepted: accepted=true
            case "ack" where accepted && packet.n==ack && ack<next:
                ack+=1;sent=min(ack*DirectFile.chunk,file.size)
            case "saved" where accepted && next==file.chunks && ack==next:
                clearOutgoing();notice="El otro equipo guardó "+file.name+".";event?("sent",file);return
            default:cancel(id);return
            }
            timer(id)
            while next<file.chunks && next-ack<16 {
                let offset=next*DirectFile.chunk
                let chunk=content.subdata(in:offset..<min(offset+DirectFile.chunk,file.size))
                let message=DirectPacket(t:"chunk",id:id,n:next,data:chunk.base64EncodedString())
                guard link.send(message) else{return}
                next+=1
            }
        } else if let file=incoming,file.id==id {
            guard packet.t=="chunk",let destination,saving==nil,
                  packet.n==received/DirectFile.chunk,let encoded=packet.data,encoded.utf8.count<=16384,
                  let bytes=Data(base64Encoded:encoded),bytes.count==min(file.size-received,DirectFile.chunk),
                  bytes.base64EncodedString()==encoded else{cancel(id);return}
            incomingBytes.append(bytes);received+=bytes.count
            guard link.send(DirectPacket(t:"ack",id:id,n:packet.n)) else{return}
            timer(id)
            if received==file.size {save(file,url:destination,bytes:incomingBytes)}
        }
    }
    private func save(_ file:DirectFile,url:URL,bytes:Data) {
        let work=Task.detached(priority:.userInitiated){try file.save(bytes,to:url)}
        saving=Task { [weak self] in
            let result=await withTaskCancellationHandler(operation:{await work.result},onCancel:{work.cancel()})
            guard !Task.isCancelled,let self,self.incoming?.id==file.id,let link=self.link,link.verified else{return}
            self.saving=nil
            switch result {
            case .success:
                self.clearIncoming()
                self.lastSaved=url;self.notice="Archivo verificado y guardado."
                if link.send(DirectPacket(t:"saved",id:file.id)){self.event?("saved",file)}
            case .failure(let error):
                self.cancel(file.id,(error as? Issue)?.errorDescription ?? Issue.write.localizedDescription)
            }
        }
    }
}
