// Built only in the temporary package created by run.sh.
// Synthetic media and inert messages, no desktop, system input or pasteboard access.
import CoreMedia
import Foundation
import WebRTC

@main enum VideoLab {
    static var now: Double { ProcessInfo.processInfo.systemUptime }

    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 3,
              let kind = MediaTransportBackendKind(rawValue:args[1]),
              ["local","delay","file"].contains(args[2]) else {
            throw MediaError("Expected {tailrtc|kiwyrtc} {local|delay|file}")
        }
        if let encoder=ProcessInfo.processInfo.environment["KIWY_LAB_ENCODER"] {
            guard kind == .kiwyrtc, encoder == "vt" else {throw MediaError("Invalid encoder option")}
        }
        if let delay=ProcessInfo.processInfo.environment["KIWY_LAB_PLAYOUT_MS"] {
            guard kind == .kiwyrtc, ["0","40","100"].contains(delay) else {throw MediaError("Invalid playout option")}
            RTCInitFieldTrialDictionary(["WebRTC-ForceSendPlayoutDelay":"min_ms:0,max_ms:"+delay])
        }
        let backend = try MediaTransportRegistry.makeBackend(kind:kind, useSystemAudioCapture:false)
        guard backend.kind == kind else { throw MediaError("Unexpected fallback") }
        try await run(backend, args[2])
        try await run(backend, "restart")
    }

    @MainActor static func expectRejections(_ backend:any MediaTransportBackend,_ offer:String) async throws {
        if backend.kind == .kiwyrtc {
            for (ip,direct,audio,codec) in [("192.0.2.1",true,false,"H264"),
                    ("127.0.0.1",false,false,"H264"), ("127.0.0.1",true,true,"H264"),
                    ("127.0.0.1",true,false,"HEVC")] {
                let probe = try backend.makeSession()
                defer { probe.close() }
                let opts = MediaTransportOfferOptions(sdp:offer,fps:60,codec:codec,audio:audio,hostIPs:[ip],direct:direct)
                do { _ = try await probe.negotiateOffer(opts,onNegotiated:nil) }
                catch { continue }
                throw MediaError("Invalid configuration accepted")
            }
        }
    }

    @MainActor static func ready(_ check:()->Bool) async throws -> Bool {
        let end=now+5
        while !check() {
            if now>=end {return false}
            try await Task.sleep(for:.milliseconds(10))
        }
        return true
    }

    @MainActor static func run(_ backend:any MediaTransportBackend, _ test:String) async throws {
        let session = try backend.makeSession()
        let profile = test == "delay" ? UDPImpairmentProxy.Profile(oneWayDelayMs:12,jitterMs:4) : .cleanLAN
        let proxy = try UDPImpairmentProxy(profile:profile,seed:1234)
        let receiver = BlackBoxReceiverPeer()
        defer { session.close(); session.close(); receiver.close(); proxy.stop() }
        let offer = try await receiver.createInitialOffer(preferredCodec:"H264",audio:false)
        let options = MediaTransportOfferOptions(sdp:proxy.rewriteOfferForSender(offer),
            fps:60,maxBitrateMbps:25,codec:"H264",preferredCodec:"H264",audio:false,
            hostIPs:["127.0.0.1"],direct:true)
        if test == "restart" {try await expectRejections(backend,options.sdp)}
        var negotiated = 0
        var connected = false
        var channel = false
        var message: Data?
        session.onConnected = { precondition(negotiated == 1); connected = true }
        session.onDataChannelOpen = { channel = $0 == "input" }
        session.onDataChannelMessage = { message = $0 }
        let answer = try await session.negotiateOffer(options) { _ in negotiated += 1 }
        try await receiver.applyAnswer(proxy.rewriteAnswerForReceiver(answer.sdp))
        guard await receiver.waitUntilConnected(timeoutSeconds:6), await receiver.waitUntilDataChannelOpen(),
              try await ready({ connected && channel }), !session.hasAudio,
              await receiver.usesLoopbackPair() else { throw MediaError("Missing loopback connection or input channel") }
        let gen = SyntheticVideoGenerator(width:1280,height:720)
        let collector = receiver.videoCollector
        let feed = Task.detached(priority:.userInitiated) {
            var next = DispatchTime.now().uptimeNanoseconds
            var first = true
            while !Task.isCancelled {
                if let tagged = gen.nextTaggedFrame(highEntropy:false) {
                    collector.recordCaptureTime(frameID:tagged.frameID,uptimeNs:DispatchTime.now().uptimeNanoseconds)
                    let time = CMClockGetTime(CMClockGetHostTimeClock())
                    let ns = CMTimeConvertScale(time,timescale:1_000_000_000,method:.default).value
                    session.pushVideoFrame(tagged.pixelBuffer,timestampNs:ns,forceKeyFrame:first)
                    first = false
                }
                next += 16_666_667
                let t = DispatchTime.now().uptimeNanoseconds
                if next > t { try? await Task.sleep(nanoseconds:next-t) } else { next = t }
            }
        }
        defer { feed.cancel() }
        guard await receiver.waitForDecodedFrames(atLeast:24,timeoutSeconds:6) else {
            throw MediaError("No decoded video")
        }
        let text = String(repeating:"k",count:65536)
        guard receiver.sendDataChannelText("ping"), try await ready({ message == Data("ping".utf8) }),
              session.sendDataChannelText(text), await receiver.waitForMessage(where:{$0 == text}) != nil
              else { throw MediaError("Input or clipboard-sized message lost") }
        if test == "restart" {
            if backend.kind == .kiwyrtc {
                guard session.updateStream(maxBitrateMbps:15,updateBitrate:true,fps:30),
                      !session.updateStream(maxBitrateMbps:nil,updateBitrate:false,fps:121),
                      await receiver.waitForDecodedFrames(atLeast:32) else { throw MediaError("Profile change failed") }
                session.close()
                guard !session.sendDataChannelText("closed") else { throw MediaError("Message after close") }
            }
            return
        }
        let start = now
        let bytes = test == "file" ? try await transfer() : 0
        let duration = now-start
        if duration < 4 { try await Task.sleep(for:.seconds(4-duration)) }
        feed.cancel()
        await feed.value
        let stats = await receiver.readInboundStats()
        let snap = collector.snapshot()
        let traffic = proxy.snapshotMetrics().senderToReceiverPrimaryVideoBytes
        guard await receiver.usesLoopbackPair(), traffic > 0, snap.latencySampleCount > 30,
              stats.videoCodecMime.lowercased() == "video/h264", snap.width == 1280, snap.height == 720
              else { throw MediaError("Invalid route, codec or resolution") }
        let snapshot=await session.snapshot()
        if ProcessInfo.processInfo.environment["KIWY_LAB_ENCODER"] == "vt",
           snapshot.encoder != "KiwyRTC VideoToolbox Low Latency" {throw MediaError("Encoder fallback")}
        let outbound=await session.stats(includeExtended:true)
        let inbound=await receiver.timingMs()
        var result:[String:Any] = [
            "kind":backend.kind.rawValue,"scenario":test,"fps":snap.sustainedDistinctFps,
            "p50":snap.latencyP50Ms,"p95":snap.latencyP95Ms,"matched":snap.latencySampleCount,
            "count":snap.count,"bytes":traffic,"MiBs":bytes == 0 ? 0 : Double(bytes)/1048576/duration]
        result["encoder"] = snapshot.encoder
        result["targetMaxMs"] = ProcessInfo.processInfo.environment["KIWY_LAB_PLAYOUT_MS"]
        result["avgEncodeMs"] = outbound["avgEncodeMs"]
        for (key,value) in inbound {result[key]=value}
        print(String(decoding:try JSONSerialization.data(withJSONObject:result,options:.sortedKeys),as:UTF8.self))
    }

    static func transfer() async throws -> Int {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sample = Data(repeating:73,count:32*1024*1024)
        try sample.write(to:file,options:.withoutOverwriting)
        defer { try? FileManager.default.removeItem(at:file) }
        let server = TailHTTPServer(host:"127.0.0.1",port:0)
        let task = Task {
            try await server.run { request in
                guard request.path == "/sample", request.method == "GET", let body = try? HTTPFileBody(url:file)
                else { return .error("Missing",status:404) }
                return HostResponse(status:200,headers:["cache-control":"no-store"],file:body)
            }
        }
        do {
            try await server.waitUntilListening()
            let port = await server.listeningPort!
            let url = URL(string:"http://127.0.0.1:\(port)/sample")!
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.connectionProxyDictionary = [:]
            let client = URLSession(configuration:config)
            defer { client.finishTasksAndInvalidate() }
            for _ in 0..<20 {
                let (received,response) = try await client.data(from:url)
                guard (response as? HTTPURLResponse)?.statusCode == 200, received == sample else {
                    throw MediaError("Transfer mismatch")
                }
            }
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
        try await task.value
        return sample.count*20
    }
}
