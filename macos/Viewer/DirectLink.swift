import Foundation
import WebRTC

private final class DirectDelegate:NSObject,RTCPeerConnectionDelegate,RTCDataChannelDelegate {
    enum Event {
        case opened(RTCDataChannel), state(RTCDataChannel), incoming(RTCDataChannel,Data), lost
    }
    private let lock=NSLock()
    private var queued=0
    private var overflow=false
    let callback:@MainActor(Event)->Void
    init(_ callback:@escaping @MainActor(Event)->Void){self.callback=callback}
    private func notify(_ event:Event) {
        lock.lock()
        if overflow {lock.unlock();return}
        if queued>=48 {
            overflow=true;lock.unlock()
            DispatchQueue.main.async{[callback] in callback(.lost)}
            return
        }
        queued+=1;lock.unlock()
        DispatchQueue.main.async{[self] in
            lock.lock();queued-=1;lock.unlock()
            callback(event)
        }
    }
    func peerConnection(_ peer:RTCPeerConnection,didChange state:RTCIceConnectionState) {
        if state == .disconnected || state == .failed || state == .closed {notify(.lost)}
    }
    func peerConnection(_ peer:RTCPeerConnection,didOpen channel:RTCDataChannel) {
        notify(.opened(channel))
        channel.delegate=self
    }
    func dataChannelDidChangeState(_ channel:RTCDataChannel){notify(.state(channel))}
    func dataChannel(_ channel:RTCDataChannel,didReceiveMessageWith buffer:RTCDataBuffer) {
        guard !buffer.isBinary,(1...65536).contains(buffer.data.count) else{notify(.lost);return}
        notify(.incoming(channel,buffer.data))
    }
    func peerConnection(_ peer:RTCPeerConnection,didChange state:RTCSignalingState){}
    func peerConnection(_ peer:RTCPeerConnection,didChange state:RTCIceGatheringState){}
    func peerConnection(_ peer:RTCPeerConnection,didAdd stream:RTCMediaStream){notify(.lost)}
    func peerConnection(_ peer:RTCPeerConnection,didRemove stream:RTCMediaStream){}
    func peerConnectionShouldNegotiate(_ peer:RTCPeerConnection){}
    func peerConnection(_ peer:RTCPeerConnection,didGenerate candidate:RTCIceCandidate){}
    func peerConnection(_ peer:RTCPeerConnection,didRemove candidates:[RTCIceCandidate]){}
}

/// Single-use, data-only DTLS peer. No network API besides WebRTC, no TURN,
/// no session cookie, no permanent identifier, no automatic trust.
@MainActor final class DirectLink {
    typealias Issue=DirectCode.Issue
    private let label="kiwy-direct-v1"
    private let constraints=RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
    private var delegate:DirectDelegate?
    private var peer:RTCPeerConnection?
    private var channel:RTCDataChannel?
    private var invitation:DirectCode?
    private var deadline=0
    private var watchdog:Task<Void,Never>?
    private var sentOK=false,receivedOK=false
    private var closed=false
    private var applying=false
    private let supportsStreaming:Bool
    private let supportsParallel:Bool
    private var parallelV:Int?
    /// The screen has its own lifetime. This never grants files or control.
    var parallel:Bool {verified && supportsParallel && streaming && parallelV==1}
    private(set) var streaming=false
    private(set) var fileGate=false
    private(set) var batches=false
    private var videoV:Int?
    private var fpsV:Int?
    var videoPolicy:DirectVideoPolicy {
        DirectVideoPolicy(videoV:videoV,fpsV:fpsV,verified:verified,host:creator)
    }
    private(set) var verified=false
    private(set) var opened=false
    private(set) var check=""
    let creator:Bool
    let ice:[KiwyICE]

    var onOpen:((String)->Void)?
    var onVerified:(()->Void)?
    var onPacket:((DirectPacket)->Void)?
    var onFailure:((String)->Void)?

    init(creator:Bool,internet:Bool,supportsStreaming:Bool=true,supportsParallel:Bool=true) {
        self.supportsStreaming=supportsStreaming
        self.supportsParallel=supportsStreaming && supportsParallel
        self.creator=creator
        ice=internet ? [KiwyICE(url:"stun:stun.cloudflare.com:3478",username:nil,credential:nil)]:[]
    }
    private func prepare()throws->RTCPeerConnection {
        guard !closed,peer==nil else{throw Issue.channel}
        let config=RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers=try ice.map{try $0.validated()}
        let listener=DirectDelegate { [weak self] event in self?.handle(event) }
        guard let connection=KiwyPairMedia.factory.peerConnection(with:config,constraints:constraints,delegate:listener)
        else{throw Issue.noRoute}
        delegate=listener;peer=connection
        return connection
    }
    private func live()throws {

        guard !closed else{throw CancellationError()}
        if !verified && deadline>0 && deadline<=DirectCode.now {throw Issue.expired}
    }
    private func gather(_ peer:RTCPeerConnection,_ description:RTCSessionDescription) async throws ->String {
        try live()
        try await peer.setLocalDescription(description)
        guard let sdp=try await KiwyICE.gather(peer,allowSnapshot:true,check:{try self.live()})
        else{throw Issue.noRoute}
        return sdp
    }
    func invite()async throws ->DirectCode {
        guard creator else{throw Issue.channel}
        let peer=try prepare()
        let settings=RTCDataChannelConfiguration()
        settings.isOrdered=true
        guard let dc=peer.dataChannel(forLabel:label,configuration:settings) else{throw Issue.channel}
        channel=dc;dc.delegate=delegate
        let offer=try await peer.offer(for:constraints)
        let local=try await gather(peer,offer)
        try live()
        let code=try DirectCode.export(sdp:local)
        invitation=code;deadline=code.expires
        watch()
        return code
    }
    func join(_ value:String)async throws ->DirectCode {
        guard !creator else{throw Issue.channel}
        let code=try DirectCode.parse(value)
        deadline=code.expires
        let peer=try prepare()
        try await peer.setRemoteDescription(RTCSessionDescription(type:.offer,sdp:code.sdp))
        try live()
        let answer=try await peer.answer(for:constraints)
        let local=try await gather(peer,answer)
        try live()
        let reply=try DirectCode.export(sdp:local,replyingTo:code)
        check=DirectCode.comparison(code.value,reply.value)
        watch();reportOpen()
        return reply
    }
    func apply(_ value:String)async throws {
        guard creator,!applying,let peer,let invitation else{throw Issue.wrongInvitation}
        let reply=try DirectCode.parse(value,replyingTo:invitation)
        applying=true
        self.invitation=nil
        try live()
        try await peer.setRemoteDescription(RTCSessionDescription(type:.answer,sdp:reply.sdp))
        try live()
        check=DirectCode.comparison(invitation.value,reply.value)
        reportOpen()
    }
    private func reportOpen() {
        guard !closed,!opened,!check.isEmpty,channel?.readyState == .open else{return}
        opened=true;onOpen?(check)
    }
    private func handle(_ event:DirectDelegate.Event) {
        guard !closed else{return}
        do {
            try live()
            switch event {
            case .lost: throw Issue.disconnected
            case .opened(let dc):
                guard !creator,channel==nil,dc.label==label,dc.isOrdered,
                      dc.maxRetransmits==UInt16.max,dc.maxPacketLifeTime==UInt16.max else{
                    dc.close();throw Issue.channel
                }
                channel=dc
                reportOpen()
            case .state(let dc):
                guard channel===dc else{throw Issue.channel}
                if dc.readyState == .closing || dc.readyState == .closed {throw Issue.disconnected}
                reportOpen()
            case .incoming(let dc,let data):
                guard channel===dc,dc.readyState == .open,let packet=try? JSONDecoder().decode(DirectPacket.self,from:data) else{throw Issue.channel}
                if packet.t=="ok" {
                    guard !receivedOK else{return}
                    streaming=supportsStreaming && packet.v==2
                    fileGate=packet.fileGate==1
                    batches=streaming && packet.batch==1
                    videoV=packet.videoV;fpsV=packet.fpsV
                    parallelV=packet.parallelV
                    receivedOK=true;verify();return
                }
                guard verified else{throw Issue.channel}
                onPacket?(packet)
            }
        } catch {fail(error)}
    }
    func confirm() {
        guard opened,!sentOK,!closed else{return}
        if transmit(DirectPacket(t:"ok",platform:"macos",v:supportsStreaming ? 2:nil,fileGate:1,batch:1,videoV:1,fpsV:1,
                                 parallelV:supportsParallel ? 1:nil)) {sentOK=true;verify()}
    }
    private func verify() {
        guard opened,sentOK,receivedOK,!verified,!closed else{return}
        verified=true;deadline=0
        onVerified?()
    }
    @discardableResult func send(_ packet:DirectPacket)->Bool {
        guard verified,packet.t != "ok" else{return false}
        return transmit(packet)
    }
    private func transmit(_ packet:DirectPacket)->Bool {
        do {
            try live()
            let encoder=JSONEncoder()
            encoder.outputFormatting=[.withoutEscapingSlashes]
            let data=try encoder.encode(packet)
            guard let channel,channel.readyState == .open,data.count<=65536,
                  channel.sendData(RTCDataBuffer(data:data,isBinary:false)) else{throw Issue.disconnected}
            return true
        } catch {fail(error);return false}
    }
    private func watch() {
        watchdog=Task{[weak self] in
            var attempts=0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:1_000_000_000)
                guard !Task.isCancelled,let self,!self.closed else{return}
                do {try self.live()} catch {self.fail(error);return}
                if self.creator && self.applying && !self.opened {
                    attempts+=1
                    if attempts>45 {self.fail(Issue.noRoute);return}
                }
            }
        }
    }
    private func fail(_ error:Error) {
        guard !closed else{return}
        close()
        onFailure?((error as? Issue)?.errorDescription ?? Issue.channel.localizedDescription)
    }
    func close() {
        guard !closed else{return}
        closed=true;verified=false;opened=false
        watchdog?.cancel();watchdog=nil
        channel?.delegate=nil;channel?.close();channel=nil
        peer?.close();peer=nil;delegate=nil
        invitation=nil;check=""
    }
    deinit {watchdog?.cancel();channel?.close();peer?.close()}
}
