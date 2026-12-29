import Foundation
import Combine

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
    private var source:DirectSource?,sink:DirectSink?
    private var next=0,ack=0,receivedIndex=0
    private var senderDigest:String?
    private var queued=[Data]()
    private var sending:Task<Void,Never>?,writing:Task<Void,Never>?,monitor:Task<Void,Never>?
    private var outProgress:TimeInterval=0,inProgress:TimeInterval=0
    private weak var link:DirectLink?
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}
    var busy:Bool {preparing || outgoing != nil || incoming != nil}
    var streaming:Bool {link?.streaming==true}
    func bind(_ link:DirectLink){
        self.link=link
        monitor?.cancel()
        monitor=Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:1_000_000_000)
                guard !Task.isCancelled,let self else{return}
                self.expire(at:self.now)
            }
        }
    }
    func expire(at current:TimeInterval) {
        let reason="Pasaron dos minutos sin actividad. Transferencia cancelada."
        if let id=outgoing?.id,current-outProgress>=120 {cancel(id,reason)}
        if let id=incoming?.id,current-inProgress>=120 {cancel(id,reason)}
    }
    func choose(_ url:URL) {
        guard let link,link.verified,!preparing,outgoing==nil else{return}
        preparing=true;notice=""
        let v2=link.streaming
        sending=Task { [weak self] in
            let task=Task.detached(priority:.userInitiated){try DirectSource(url,streaming:v2)}
            let result=await withTaskCancellationHandler(operation:{await task.result},onCancel:{task.cancel()})
            guard let self,!Task.isCancelled,link.verified else{return}
            self.sending=nil;self.preparing=false
            switch result {
            case .success(let reader):
                self.source=reader;self.outgoing=reader.item;self.outProgress=self.now
                link.send(reader.item.packet)
            case .failure(let error):
                self.notice=(error as? Issue)?.errorDescription ?? Issue.badFile.localizedDescription
            }
        }
    }
    func accept(_ url:URL) {
        guard let file=incoming,let link,link.verified,destination==nil else{return}
        do {
            sink=try DirectSink(file,to:url)
            destination=url;inProgress=now;notice=""
            link.send(DirectPacket(t:"accept",id:file.id))
        } catch {
            notice=(error as? Issue)?.errorDescription ?? Issue.write.localizedDescription
            if (error as? Issue) == .full {cancel(file.id,notice)}
        }
    }
    func cancel(_ id:String,_ reason:String="Transferencia cancelada.") {
        guard outgoing?.id==id || incoming?.id==id else{return}
        if outgoing?.id==id {clearOutgoing()} else {clearIncoming()}
        notice=reason
        link?.send(DirectPacket(t:"cancel",id:id))
    }
    private func clearIncoming() {
        writing?.cancel();writing=nil;sink=nil;destination=nil
        incoming=nil;queued.removeAll();received=0;receivedIndex=0
    }
    private func clearOutgoing() {
        sending?.cancel();sending=nil;source=nil
        preparing=false;accepted=false;senderDigest=nil
        outgoing=nil;next=0;ack=0;sent=0
    }
    func stop() {
        monitor?.cancel();monitor=nil
        clearIncoming();clearOutgoing()
        link=nil;lastSaved=nil;notice=""
    }
    func receive(_ packet:DirectPacket,allowRequest:Bool) {
        guard let link,link.verified,let id=packet.id,DirectFile.validID(id) else{return}
        if packet.t=="file" {
            guard allowRequest,incoming==nil,outgoing?.id != id,
                  let file=DirectFile(packet,streaming:link.streaming) else{
                link.send(DirectPacket(t:"cancel",id:id));return
            }
            incoming=file;notice="";inProgress=now;event?("file",file)
            return
        }
        if packet.t=="cancel" {
            if incoming?.id==id {clearIncoming()} else if outgoing?.id==id {clearOutgoing()} else{return}
            notice="El otro equipo canceló la transferencia.";return
        }
        if var file=outgoing,file.id==id {
            switch packet.t {
            case "accept" where !accepted: accepted=true
            case "ack" where accepted && packet.n==ack && ack<next:
                ack+=1;sent=min(ack*file.chunk,file.size)
            case "saved" where accepted && ack==file.chunks && senderDigest != nil:
                file.sha=senderDigest
                clearOutgoing();notice="El otro equipo guardó "+file.name+".";event?("sent",file);return
            default:cancel(id);return
            }
            outProgress=now
            pump(file)
        } else if let file=incoming,file.id==id {
            guard destination != nil else{cancel(id);return}
            if packet.t=="digest",file.streaming,received==file.size,writing==nil,
               let digest=packet.sha,DirectFile.validSHA(digest) {
                finish(file,digest:digest);return
            }
            let index=receivedIndex+queued.count
            guard packet.t=="chunk",index<file.chunks,packet.n==index,queued.count<DirectFile.window,
                  let encoded=packet.data,encoded.utf8.count<=(file.chunk/3)*4,
                  let bytes=Data(base64Encoded:encoded),bytes.count==min(file.size-index*file.chunk,file.chunk),
                  bytes.base64EncodedString()==encoded else{cancel(id);return}
            queued.append(bytes);drain(file)
        }
    }
    private func pump(_ file:DirectFile) {
        guard sending==nil,let source,let link else{return}
        sending=Task { [weak self] in
            guard let self,self.source===source else{return}
            do {
                while !Task.isCancelled {
                    if self.ack==file.chunks && file.streaming {
                        let digest=try await source.digest()
                        guard !Task.isCancelled,self.source===source else{return}
                        self.senderDigest=digest
                        link.send(DirectPacket(t:"digest",id:file.id,sha:digest))
                        break
                    }
                    let count=min(file.chunks-self.next,DirectFile.window-(self.next-self.ack))
                    if count<=0 {break}
                    let data=try await source.batch(count)
                    guard !Task.isCancelled,self.source===source else{return}
                    if !file.streaming,self.next+data.count==file.chunks {
                        let digest=try await source.digest()
                        guard !Task.isCancelled,self.source===source else{return}
                        self.senderDigest=digest
                    }
                    for chunk in data {
                        let packet=DirectPacket(t:"chunk",id:file.id,n:self.next,data:chunk.base64EncodedString())
                        guard link.send(packet) else{return}
                        self.next+=1
                    }
                }
                if self.source===source {self.sending=nil}
            } catch {
                if self.source===source {self.cancel(file.id,Issue.changed.localizedDescription)}
            }
        }
    }
    private func drain(_ file:DirectFile) {
        guard writing==nil,let sink,let link else{return}
        writing=Task { [weak self] in
            guard let self,self.sink===sink else{return}
            do {
                // Keep the in-progress chunk at queue[0] until the write commits.
                while let data=self.queued.first {
                    try await sink.append(data)
                    guard !Task.isCancelled,self.sink===sink else{return}
                    self.queued.removeFirst()
                    let index=self.receivedIndex
                    self.receivedIndex+=1;self.received+=data.count;self.inProgress=self.now
                    guard link.send(DirectPacket(t:"ack",id:file.id,n:index)) else{return}
                }
                self.writing=nil
                if self.received==file.size,let digest=file.sha {self.finish(file,digest:digest)}
            } catch {
                if self.sink===sink {self.cancel(file.id,Issue.write.localizedDescription)}
            }
        }
    }
    private func finish(_ item:DirectFile,digest:String) {
        guard let sink,let link,let url=destination else{return}
        writing=Task { [weak self] in
            do {
                try await sink.finish(digest)
                guard !Task.isCancelled,let self,self.sink===sink else{return}
                self.writing=nil;self.clearIncoming()
                self.lastSaved=url;self.notice="Archivo verificado y guardado."
                var file=item;file.sha=digest
                if link.send(DirectPacket(t:"saved",id:item.id)){self.event?("saved",file)}
            } catch {
                guard let self,self.sink===sink else{return}
                self.cancel(item.id,(error as? Issue)?.errorDescription ?? Issue.write.localizedDescription)
            }
        }
    }
}
