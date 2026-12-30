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
    @Published private(set) var pinRequest:String?
    @Published private(set) var awaitingPIN=false
    var trustedSender:()->Bool={false}
    var isHost:()->Bool={true}
    var pauseInput:()->(@MainActor ()->Void)={{}}
    private var resumeInput:(@MainActor ()->Void)?
    private struct Offer {
        let id:String
        let token=UUID().uuidString
        let files:[DirectFile]
        var reviewing=false
        var batch:Bool {files.count>1}
        @MainActor init?(_ packet:DirectPacket,link:DirectLink){
            guard let id=packet.id,DirectFile.validID(id) else{return nil}
            self.id=id
            if packet.t=="file",let file=DirectFile(packet,streaming:link.streaming) {
                files=[file]
            } else {
                guard packet.t=="fileBatch",link.batches,let items=packet.items,
                      (2...50).contains(items.count),Set(items.map(\.id)+[id]).count==items.count+1 else{return nil}
                files=items.compactMap{DirectFile(DirectPacket(t:"file",id:$0.id,name:$0.name,size:$0.size,v:2),streaming:true)}
                guard files.count==items.count else{return nil}
            }
        }
    }
    private var challenge:Offer?
    @Published private var pending:Offer?
    var incomingOffers:[DirectFile] {pending?.files ?? []}
    var incomingOfferID:String? {pending?.token}
    var reviewingOfferID:String? {pending?.reviewing==true ? pending?.token:nil}
    // Use the local offer token, never a reusable sender-provided file ID.
    var noticeTokens:AnyPublisher<String?,Never> {
        $pending.map {offer in offer?.reviewing==false ? offer?.token:nil}.removeDuplicates().eraseToAnyPublisher()
    }
    @discardableResult func reviewOffer(_ token:String)->Bool {
        guard pending?.token==token,pending?.reviewing==false,link?.verified==true else{return false}
        pending?.reviewing=true
        return true
    }
    @Published private(set) var receivingBatch:String?
    private var remaining:[(file:DirectFile,url:URL)]=[]
    @Published private(set) var sendingBatch:String?
    private var readers:[DirectSource]=[]
    var canBatch:Bool {link?.batches==true}
    var offeredCount:Int {readers.count}
    private var sendID:String? {outgoing?.id ?? sendingBatch}
    private var receiveID:String? {incoming?.id ?? receivingBatch ?? pending?.id ?? challenge?.id}
    private var verifying:Task<Void,Never>?
    private var replied=false
    private var pinStore:TransferPIN?
    init(pinStore:TransferPIN?=nil){self.pinStore=pinStore}
    private var verifier:TransferPIN {pinStore ?? .shared}
    var event:((String,DirectFile)->Void)?
    private var source:DirectSource?,sink:DirectSink?
    private var next=0,ack=0,receivedIndex=0
    private var senderDigest:String?
    private var queued=[Data]()
    private var sending:Task<Void,Never>?,writing:Task<Void,Never>?,monitor:Task<Void,Never>?
    private var outProgress:TimeInterval=0,inProgress:TimeInterval=0
    private weak var link:DirectLink?
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}
    var busy:Bool {preparing || sendID != nil || receiveID != nil}
    var streaming:Bool {link?.streaming==true}
    /// A PIN check or an offer still waiting for this host's own approval.
    var needsHostDecision:Bool {isHost() && (awaitingPIN || pending != nil)}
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
        if let id=sendID,current-outProgress>=120 {cancel(id,reason)}
        if let id=receiveID,current-inProgress>=120 {cancel(id,reason)}
    }
    func choose(_ url:URL) {choose([url])}
    func choose(_ urls:[URL]) {
        guard let link,link.verified,!preparing,sendID==nil,!urls.isEmpty else{return}
        guard urls.count<=50,urls.count==1 || canBatch else{
            notice=canBatch ? "Selecciona hasta 50 archivos.":"Este equipo admite un archivo por envío.";return
        }
        preparing=true;notice=""
        let v2=link.streaming
        sending=Task { [weak self] in
            let task=Task.detached(priority:.userInitiated){
                try urls.map{url in try Task.checkCancellation();return try DirectSource(url,streaming:v2)}
            }
            let result=await withTaskCancellationHandler(operation:{await task.result},onCancel:{task.cancel()})
            guard let self,!Task.isCancelled,link.verified else{return}
            self.sending=nil;self.preparing=false
            switch result {
            case .success(let readers):
                self.readers=readers
                if readers.count==1 {self.sendNext();return}
                let id=UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"")
                self.sendingBatch=id;self.outProgress=self.now
                let items=readers.map{DirectBatchItem(id:$0.item.id,name:$0.item.name,size:$0.item.size)}
                link.send(DirectPacket(t:"fileBatch",id:id,items:items))
            case .failure(let error):
                self.notice=(error as? Issue)?.errorDescription ?? Issue.badFile.localizedDescription
            }
        }
    }
    private func sendNext(){
        guard let link,link.verified,!readers.isEmpty else{return}
        let reader=readers.removeFirst()
        source=reader;outgoing=reader.item;outProgress=now
        link.send(reader.item.packet)
    }
    func approve(_ destinations:[String:URL]){
        guard let pending,let link,link.verified,!destinations.isEmpty else{return}
        let approved=pending.files.compactMap{file in destinations[file.id].map{(file:file,url:$0)}}
        guard approved.count==destinations.count,Set(destinations.values).count==approved.count,
              approved.allSatisfy({$0.url.isFileURL && DirectFile.safe($0.url.lastPathComponent)}) else{return}
        if !pending.batch {accept(approved[0].url);return}
        receivingBatch=pending.id;remaining=approved
        self.pending=nil;inProgress=now;notice=""
        link.send(DirectPacket(t:"batchAccept",id:pending.id,ids:approved.map{$0.file.id}))
        finishApproval()
    }
    func declineOffers(){if let pending {cancel(pending.id)}}
    func accept(_ url:URL) {
        guard let file=incoming,let link,link.verified,destination==nil else{return}
        do {
            sink=try DirectSink(file,to:url)
            destination=url;pending=nil;inProgress=now;notice=""
            link.send(DirectPacket(t:"accept",id:file.id))
            finishApproval()
        } catch {
            notice=(error as? Issue)?.errorDescription ?? Issue.write.localizedDescription
            if receivingBatch != nil || (error as? Issue) == .full {cancel(file.id,notice)}
        }
    }
    func cancel(_ id:String,_ reason:String="Transferencia cancelada.") {
        guard sendID==id || receiveID==id || receivingBatch==id || sendingBatch==id else{return}
        let sending=sendID==id || sendingBatch==id
        let batch=sending ? sendingBatch:receivingBatch
        if sending {clearOutgoing()} else {clearIncoming()}
        notice=reason
        link?.send(DirectPacket(t:"cancel",id:id))
        if let batch,batch != id {link?.send(DirectPacket(t:"cancel",id:batch))}
    }
    private func clearIncoming(nextFile:Bool=false) {
        pending=nil
        if !nextFile {receivingBatch=nil;remaining=[]}
        verifying?.cancel();verifying=nil;challenge=nil;awaitingPIN=false
        writing?.cancel();writing=nil;sink=nil;destination=nil
        incoming=nil;queued.removeAll();received=0;receivedIndex=0
        finishApproval()
    }
    private func clearOutgoing(nextFile:Bool=false) {
        if !nextFile {sendingBatch=nil;readers=[]}
        pinRequest=nil;replied=false
        sending?.cancel();sending=nil;source=nil
        preparing=false;accepted=false;senderDigest=nil
        outgoing=nil;next=0;ack=0;sent=0
    }
    func stop() {
        monitor?.cancel();monitor=nil
        clearIncoming();clearOutgoing()
        link=nil;lastSaved=nil;notice=""
    }
    private func finishApproval(){
        let resume=resumeInput
        resumeInput=nil
        resume?()
    }
    private func offer(_ offer:Offer){
        // Never let remote pointer/keyboard input approve its own file.
        if isHost() {resumeInput=pauseInput()}
        pending=offer;notice="";inProgress=now
        if !offer.batch {incoming=offer.files[0];event?("file",offer.files[0])}
    }
    private static let reasons=[
        "pinMissing":"Configura el NIP de archivos en Ajustes de la Mac antes de enviar desde un equipo sin confianza.",
        "pinWrong":"NIP incorrecto. Envío cancelado.",
        "pinLocked":"Demasiados intentos. Espera cinco minutos.",
        "update":"Actualiza Kiwy en el equipo que envía para usar el NIP."
    ]
    private func decline(_ id:String,_ code:String){
        notice=Self.reasons[code] ?? "No se pudo comprobar el NIP."
        link?.send(DirectPacket(t:"cancel",id:id,name:code))
    }
    func submitPIN(_ pin:String,id:String){
        guard !isHost(),let link,link.verified,link.fileGate,sendID==id,pinRequest==id,
              !accepted,!replied,TransferPIN.isValid(pin) else{return}
        replied=true;pinRequest=nil
        link.send(DirectPacket(t:"pinReply",id:id,data:pin))
    }
    private func checkReply(_ pin:String,for file:Offer,on channel:DirectLink){
        guard verifying==nil else{return}
        let verifier=self.verifier
        verifying=Task { [weak self,weak channel] in
            let result=await verifier.verify(pin)
            guard !Task.isCancelled,let self,let channel,self.link===channel,channel.verified,
                  self.challenge?.token==file.token else{return}
            self.verifying=nil;self.challenge=nil;self.awaitingPIN=false
            switch result {
            case .valid:self.offer(file)
            case .locked:self.decline(file.id,"pinLocked")
            case .wrong:self.decline(file.id,"pinWrong")
            case .missing,.failed:self.decline(file.id,"pinMissing")
            }
        }
    }
    func receive(_ packet:DirectPacket,allowRequest:Bool) {
        guard let link,link.verified,let id=packet.id,DirectFile.validID(id) else{return}
        if packet.t=="batchAccept" {
            guard sendingBatch==id,outgoing==nil,pinRequest==nil,let ids=packet.ids,
                  !ids.isEmpty,ids.count<=readers.count,Set(ids).count==ids.count else{return}
            let selection=readers.filter{ids.contains($0.item.id)}
            guard selection.map({$0.item.id})==ids else{cancel(id);return}
            readers=selection;sendNext();return
        }
        if packet.t=="file" || packet.t=="fileBatch" {
            if let batch=receivingBatch {
                // Match the exact selected metadata to the local destination. It was already
                // approved here, so it continues even while new requests are refused.
                guard packet.t=="file",incoming==nil,let next=remaining.first,
                      let file=DirectFile(packet,streaming:true),file.id==next.file.id,
                      file.size==next.file.size,file.name==next.file.name else{cancel(batch);return}
                remaining.removeFirst();incoming=file;accept(next.url);return
            }
            guard allowRequest,receiveID==nil,sendID != id,sendingBatch != id,
                  let file=Offer(packet,link:link),!file.files.contains(where:{$0.id==sendID || $0.id==sendingBatch}) else{
                if receiveID==id {clearIncoming()}
                link.send(DirectPacket(t:"cancel",id:id));return
            }
            if isHost() && !trustedSender(){
                guard link.fileGate else{decline(id,"update");return}
                guard verifier.configured else{decline(id,"pinMissing");return}
                challenge=file;awaitingPIN=true;inProgress=now;notice=""
                link.send(DirectPacket(t:"pinRequired",id:id))
            } else {offer(file)}
            return
        }
        if packet.t=="pinRequired" {
            guard !isHost(),link.fileGate,sendID==id,!accepted,!replied,sendingBatch==nil || sendingBatch==id else{return}
            pinRequest=id
            return
        }
        if packet.t=="pinReply" {
            guard allowRequest,isHost(),let file=challenge,file.id==id else{return}
            guard let pin=packet.data,TransferPIN.isValid(pin) else{
                clearIncoming();decline(id,"pinWrong");return
            }
            checkReply(pin,for:file,on:link)
            return
        }
        if packet.t=="cancel" {
            if receiveID==id || receivingBatch==id {clearIncoming()} else if sendID==id || sendingBatch==id {clearOutgoing()} else{return}
            notice=Self.reasons[packet.name ?? ""] ?? "El otro equipo canceló la transferencia.";return
        }
        if var file=outgoing,file.id==id {
            switch packet.t {
            case "accept" where !accepted && pinRequest==nil: accepted=true
            case "ack" where accepted && packet.n==ack && ack<next:
                ack+=1;sent=min(ack*file.chunk,file.size)
            case "saved" where accepted && ack==file.chunks && senderDigest != nil:
                file.sha=senderDigest
                let more = !readers.isEmpty
                clearOutgoing(nextFile:more);notice="El otro equipo guardó "+file.name+".";event?("sent",file)
                if more {sendNext()}
                return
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
                self.writing=nil;self.clearIncoming(nextFile:!self.remaining.isEmpty)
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
