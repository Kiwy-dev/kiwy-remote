#if KIWY_RTC_LAB && !TAILREMOTE_RELEASE_APP
import CoreVideo
import Foundation
import OSLog
import RTCAudioDeviceSupport
import WebRTC

/// Laboratory backend on the stock WebRTC SDK: H.264 video plus the "input" data channel,
/// loopback only.
///
/// Known limits:
/// - The SDK exposes no way to force a keyframe. `forceKeyFrame` only bypasses the FPS gate, and a
///   PLI is answered by WebRTC on the next submitted frame, so `onKeyframeRequest` never fires.
/// - `onFrameDropped` reports drops made by the FPS gate, not those made inside WebRTC.
/// - Interfaces are filtered by type. One that WebRTC cannot classify may still open a local
///   socket. Its candidates are never exposed, and video waits until the selected pair is confirmed
///   to be on loopback. That check runs on every connect, not on later pair switches.
/// - `traceEventLogPath` is ignored.
final class KiwyRTCBackend: MediaTransportBackend {
    let kind: MediaTransportBackendKind = .kiwyrtc
    let supportedCodecs = ["H264"]
    private let factory: RTCPeerConnectionFactory

    init() {
        RTCInitializeSSL()
        factory = RTCPeerConnectionFactory(
            encoderFactory: KiwyRTCH264EncoderFactory(),
            decoderFactory: RTCVideoDecoderFactoryH264(),
            audioDevice: KiwyRTCSilentAudioDevice()
        )
        let options = RTCPeerConnectionFactoryOptions()
        options.ignoreLoopbackNetworkAdapter = false
        options.ignoreVPNNetworkAdapter = true
        options.ignoreCellularNetworkAdapter = true
        options.ignoreWiFiNetworkAdapter = true
        options.ignoreEthernetNetworkAdapter = true
        factory.setOptions(options)
    }

    @MainActor
    func makeSession() throws -> any MediaTransportSession {
        KiwyRTCSession(factory: factory)
    }
}

/// The SDK's H.264 encoder, advertised with the profiles it can produce. The level that applies
/// to the encoder and to capture is the one in the viewer's offer.
private final class KiwyRTCH264EncoderFactory: NSObject, RTCVideoEncoderFactory {
    func supportedCodecs() -> [RTCVideoCodecInfo] {
        ["640c34", "640034", "42e034"].map {
            RTCVideoCodecInfo(name: "H264", parameters: [
                "profile-level-id": $0,
                "level-asymmetry-allowed": "1",
                "packetization-mode": "1"
            ])
        }
    }

    func createEncoder(_ info: RTCVideoCodecInfo) -> (any RTCVideoEncoder)? {
        guard info.name.uppercased() == "H264" else { return nil }
        if ProcessInfo.processInfo.environment["KIWY_LAB_ENCODER"] == "vt" {
            return KiwyLowLatencyH264(codecInfo:info)
        }
        return RTCVideoEncoderH264(codecInfo: info)
    }
}

/// Keeps WebRTC away from audio hardware. Recording is always refused.
private final class KiwyRTCSilentAudioDevice: NSObject, RTCAudioDevice {
    let deviceInputSampleRate: Double = 48_000
    let inputIOBufferDuration: TimeInterval = 0.01
    let inputNumberOfChannels = 1
    let inputLatency: TimeInterval = 0
    let deviceOutputSampleRate: Double = 48_000
    let outputIOBufferDuration: TimeInterval = 0.01
    let outputNumberOfChannels = 1
    let outputLatency: TimeInterval = 0

    private(set) var isInitialized = false
    private(set) var isPlayoutInitialized = false
    private(set) var isPlaying = false
    let isRecordingInitialized = false
    let isRecording = false

    func initialize(with delegate: any RTCAudioDeviceDelegate) -> Bool {
        isInitialized = true
        return true
    }

    func terminateDevice() -> Bool {
        isInitialized = false
        isPlayoutInitialized = false
        isPlaying = false
        return true
    }

    func initializePlayout() -> Bool {
        isPlayoutInitialized = true
        return true
    }

    func startPlayout() -> Bool {
        isPlaying = true
        return true
    }

    func stopPlayout() -> Bool {
        isPlaying = false
        return true
    }

    func initializeRecording() -> Bool { false }
    func startRecording() -> Bool { false }
    func stopRecording() -> Bool { true }
}

// MARK: - SDP

private enum KiwyRTCSDP {
    static let loopback = "127.0.0.1"
    private static let auxiliaryCodecs: Set<String> = ["RTX", "RED", "ULPFEC", "FLEXFEC-03"]

    private static func isLoopbackHost(_ candidate: String) -> Bool {
        let parts = candidate.split(separator: " ")
        return parts.count >= 8 && parts[2].lowercased() == "udp" && parts[4] == loopback
            && parts[6] == "typ" && parts[7] == "host"
    }

    private static func lines(_ sdp: String) -> [String] {
        sdp.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// Keeps only UDP host candidates on 127.0.0.1 and blanks the default addresses, which could
    /// name another interface. Nil when no candidate survives.
    static func loopbackOnly(_ sdp: String) -> String? {
        var kept = 0
        let output = lines(sdp).compactMap { line -> String? in
            if line.hasPrefix("a=candidate:") {
                guard isLoopbackHost(line) else { return nil }
                kept += 1
                return line
            }
            if line.hasPrefix("a=remote-candidates:") { return nil }
            if line.hasPrefix("c=") { return "c=IN IP4 0.0.0.0" }
            if line.hasPrefix("a=rtcp:") { return "a=rtcp:9 IN IP4 0.0.0.0" }
            if line.hasPrefix("m=") {
                var parts = line.split(separator: " ").map(String.init)
                if parts.count > 1, parts[1] != "0" { parts[1] = "9" }
                return parts.joined(separator: " ")
            }
            return line
        }
        return kept > 0 ? output.joined(separator: "\r\n") + "\r\n" : nil
    }

    static func validatedOffer(_ sdp: String) throws -> String {
        let media = lines(sdp).filter { $0.hasPrefix("m=") }
        let videoCount = media.filter { $0.hasPrefix("m=video ") }.count
        let dataCount = media.filter { $0.hasPrefix("m=application ") }.count
        guard videoCount == 1, dataCount <= 1, videoCount + dataCount == media.count else {
            throw MediaError("KiwyRTC accepts one video section and one data section, without audio.")
        }
        guard let filtered = loopbackOnly(sdp) else {
            throw MediaError("The offer has no UDP host candidate on 127.0.0.1.")
        }
        return filtered
    }

    private static func videoSection(_ sdp: String) -> [String] {
        let all = lines(sdp)
        guard let start = all.firstIndex(where: { $0.hasPrefix("m=video ") }) else { return [] }
        return [all[start]] + all[(start + 1)...].prefix { !$0.hasPrefix("m=") }
    }

    /// Capture limits of the negotiated H.264 payload. The level comes from the offer because it
    /// describes what the viewer can decode.
    static func h264Limits(offer: String, answer: String) throws -> CaptureLimits {
        let section = videoSection(answer)
        let header = (section.first ?? "").split(separator: " ").map(String.init)
        guard header.count > 3, header[1] != "0", section.contains("a=sendonly") else {
            throw MediaError("The viewer did not accept H.264 video.")
        }
        var names: [String: String] = [:]
        for line in section where line.hasPrefix("a=rtpmap:") {
            let parts = line.dropFirst("a=rtpmap:".count).split(separator: " ")
            guard parts.count == 2 else { continue }
            names[String(parts[0])] = parts[1].split(separator: "/").first.map { $0.uppercased() }
        }
        let primary = header[3...].filter { !auxiliaryCodecs.contains(names[$0] ?? "") }
        guard let payload = primary.first, primary.allSatisfy({ names[$0] == "H264" }) else {
            throw MediaError("KiwyRTC only supports H.264.")
        }

        var profile = "42e01f"
        let prefix = "a=fmtp:\(payload) "
        for line in videoSection(offer) where line.hasPrefix(prefix) {
            for item in line.dropFirst(prefix.count).split(separator: ";") {
                let pair = item.split(separator: "=", maxSplits: 1)
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if pair.count == 2, pair[0] == "profile-level-id" { profile = pair[1] }
            }
        }
        guard profile.count == 6, let level = H264HighLevel.formats["6400" + profile.suffix(2)] else {
            throw MediaError("Unsupported H.264 profile-level-id '\(profile)'.")
        }
        return level.captureLimits
    }
}

// MARK: - Session

final class KiwyRTCSession: NSObject, MediaTransportSession, @unchecked Sendable {
    private static let logger = Logger(subsystem: "dev.kiwy.remote", category: "KiwyRTC")
    private static let maxPendingBytes = 4 * 1024 * 1024
    private static let maxPendingMessages = 256
    private static let gatheringTimeout: TimeInterval = 3
    private static let handshakeTimeout: Double = 15
    private static let disconnectGrace: Double = 7.5
    private static let pixelFormats: Set<OSType> = [
        kCVPixelFormatType_32BGRA,
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    ]

    /// Shared by the main actor, the capture queue and WebRTC's threads. Guarded by `lock`, which
    /// is never held while calling WebRTC or a callback.
    private struct Shared {
        var active = true
        var pairVerified = false
        var channel: RTCDataChannel?
        var channelAnnounced = false
        var pendingBytes = 0
        var pendingMessages = 0
        var frameIntervalNs: Int64 = 1_000_000_000 / 30
        var nextFrameNs: Int64 = 0
        var onFrameDropped: (() -> Void)?
        var onKeyframeRequest: (() -> Void)?
    }

    private let lock = NSLock()
    private var shared = Shared()

    private let factory: RTCPeerConnectionFactory
    private let source: RTCVideoSource
    private let capturer: RTCVideoCapturer
    /// Main actor only, except in `deinit`.
    private var peer: RTCPeerConnection?

    @MainActor private var sender: RTCRtpSender?
    @MainActor private var closed = false
    @MainActor private var negotiationStarted = false
    @MainActor private var negotiated = false
    @MainActor private var connected = false
    @MainActor private var connectedAnnounced = false
    @MainActor private var fixedBitrateBps: Int?
    @MainActor private var watchdog: Task<Void, Never>?
    @MainActor private var verification: Task<Void, Never>?

    @MainActor var hasAudio: Bool { false }
    @MainActor var onConnected: (() -> Void)?
    @MainActor var onDisconnected: (() -> Void)?
    @MainActor var onDataChannelOpen: ((String) -> Void)?
    @MainActor var onDataChannelMessage: ((Data) -> Void)?

    var onFrameDropped: (() -> Void)? {
        get { lock.withLock { shared.onFrameDropped } }
        set { lock.withLock { shared.onFrameDropped = newValue } }
    }

    var onKeyframeRequest: (() -> Void)? {
        get { lock.withLock { shared.onKeyframeRequest } }
        set { lock.withLock { shared.onKeyframeRequest = newValue } }
    }

    init(factory: RTCPeerConnectionFactory) {
        self.factory = factory
        let source = factory.videoSource(forScreenCast: true)
        self.source = source
        self.capturer = RTCVideoCapturer(delegate: source)
        super.init()
    }

    deinit {
        peer?.close()
    }

    /// The main queue is FIFO, so data channel events keep their order.
    private func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
    }

    // MARK: Negotiation

    @MainActor
    func negotiateOffer(
        _ options: MediaTransportOfferOptions,
        onNegotiated: ((CaptureLimits) async throws -> Void)?
    ) async throws -> MediaTransportAnswerResult {
        guard !closed else { throw MediaError("Session closed.") }
        guard !negotiationStarted else { throw MediaError("KiwyRTC negotiates once per session.") }
        negotiationStarted = true
        do {
            return try await negotiate(options, onNegotiated: onNegotiated)
        } catch {
            close()
            throw error
        }
    }

    @MainActor
    private func negotiate(
        _ options: MediaTransportOfferOptions,
        onNegotiated: ((CaptureLimits) async throws -> Void)?
    ) async throws -> MediaTransportAnswerResult {
        guard options.direct, options.hostIPs == [KiwyRTCSDP.loopback] else {
            throw MediaError("KiwyRTC only accepts direct sessions on 127.0.0.1.")
        }
        guard !options.audio else { throw MediaError("KiwyRTC does not support audio.") }
        let codec = (options.codec ?? "auto").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard ["", "AUTO", "H264"].contains(codec) else {
            throw MediaError("KiwyRTC only supports H.264.")
        }
        guard (1...120).contains(options.fps), options.fixedBenchmarkBitrateBps.map({ (1...50_000_000).contains($0) }) ?? true else {
            throw MediaError("Invalid frame rate or bitrate.")
        }
        let offer = try KiwyRTCSDP.validatedOffer(options.sdp)
        setFrameRate(options.fps)

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = factory.peerConnection(
            with: Self.configuration(), constraints: constraints, delegate: self
        ) else {
            throw MediaError("Failed to create the KiwyRTC peer.")
        }
        self.peer = peer
        let track = factory.videoTrack(with: source, trackId: "kiwy-video")
        guard let sender = peer.add(track, streamIds: ["kiwy"]) else {
            throw MediaError("Failed to add the video track.")
        }
        self.sender = sender

        try await peer.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer))
        try ensureOpen()
        let answer = try await peer.answer(for: constraints)
        try ensureOpen()
        let limits = try KiwyRTCSDP.h264Limits(offer: offer, answer: answer.sdp)
        try await peer.setLocalDescription(answer)
        try ensureOpen()

        fixedBitrateBps = options.fixedBenchmarkBitrateBps
        guard applyBitrate(capBps: Self.capBps(options.maxBitrateMbps), initial: true) else {
            throw MediaError("Failed to apply the bitrate limits.")
        }
        let localSDP = try await gatherLoopbackAnswer(peer)
        try await onNegotiated?(limits)
        try ensureOpen()

        negotiated = true
        if connected {
            announceConnected()
        } else {
            startWatchdog(seconds: Self.handshakeTimeout)
        }
        return MediaTransportAnswerResult(sdp: localSDP, captureLimits: limits)
    }

    private static func configuration() -> RTCConfiguration {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = []
        config.iceTransportPolicy = .all
        config.tcpCandidatePolicy = .disabled
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.continualGatheringPolicy = .gatherOnce
        config.disableLinkLocalNetworks = true
        config.maxIPv6Networks = 0
        return config
    }

    @MainActor
    private func ensureOpen() throws {
        try Task.checkCancellation()
        guard !closed else { throw MediaError("Session closed.") }
    }

    /// There is no trickle: the answer leaves once it carries a loopback candidate.
    @MainActor
    private func gatherLoopbackAnswer(_ peer: RTCPeerConnection) async throws -> String {
        let deadline = Date().addingTimeInterval(Self.gatheringTimeout)
        while true {
            // Read the state first so that a final candidate is not missed.
            let finished = peer.iceGatheringState == .complete || Date() >= deadline
            if let sdp = peer.localDescription?.sdp, let filtered = KiwyRTCSDP.loopbackOnly(sdp) {
                return filtered
            }
            guard !finished else {
                throw MediaError("No UDP host candidate on 127.0.0.1 was gathered.")
            }
            try await Task.sleep(for: .milliseconds(10))
            try ensureOpen()
        }
    }

    @MainActor
    func renegotiateAudio(offerSDP: String) async throws -> String? { nil }

    // MARK: Rate limits

    private static func capBps(_ mbps: Int?) -> Int {
        min(max(mbps ?? 25, 1), 50) * 1_000_000
    }

    @MainActor
    private func applyBitrate(capBps: Int, initial: Bool) -> Bool {
        guard let peer, let sender else { return false }
        let maxBps = fixedBitrateBps ?? capBps
        let minBps = fixedBitrateBps ?? 300_000
        let parameters = sender.parameters
        for encoding in parameters.encodings {
            encoding.maxBitrateBps = NSNumber(value: maxBps)
            encoding.minBitrateBps = NSNumber(value: minBps)
        }
        parameters.degradationPreference = NSNumber(
            value: RTCDegradationPreference.maintainResolution.rawValue
        )
        sender.parameters = parameters
        let startBps = fixedBitrateBps ?? min(capBps, 4_000_000)
        return peer.setBweMinBitrateBps(
            NSNumber(value: minBps),
            currentBitrateBps: initial ? NSNumber(value: startBps) : nil,
            maxBitrateBps: NSNumber(value: maxBps)
        )
    }

    private func setFrameRate(_ fps: Int) {
        lock.withLock {
            shared.frameIntervalNs = 1_000_000_000 / Int64(fps)
            shared.nextFrameNs = 0
        }
    }

    @MainActor
    func updateStream(maxBitrateMbps: Int?, updateBitrate: Bool, fps: Int?) -> Bool {
        guard !closed, negotiated else { return false }
        if let fps, !(1...120).contains(fps) { return false }
        if updateBitrate && fixedBitrateBps == nil &&
            !applyBitrate(capBps: Self.capBps(maxBitrateMbps), initial: false) { return false }
        if let fps { setFrameRate(fps) }
        return true
    }

    // MARK: Media

    /// Hands the frame to WebRTC synchronously. Nothing is queued here, and WebRTC discards stale
    /// frames when its encoder falls behind.
    func pushVideoFrame(_ pixelBuffer: CVPixelBuffer, timestampNs: Int64, forceKeyFrame: Bool) {
        guard (0...Int64.max-2_000_000_000).contains(timestampNs), Self.pixelFormats.contains(CVPixelBufferGetPixelFormatType(pixelBuffer)) else { return }
        let (accepted, dropped): (Bool, (() -> Void)?) = lock.withLock {
            guard shared.active, shared.pairVerified else { return (false, nil) }
            guard admitFrameLocked(timestampNs, force: forceKeyFrame) else {
                return (false, shared.onFrameDropped)
            }
            return (true, nil)
        }
        guard accepted else {
            dropped?()
            return
        }
        let frame = RTCVideoFrame(
            buffer: RTCCVPixelBuffer(pixelBuffer: pixelBuffer),
            rotation: ._0,
            timeStampNs: timestampNs
        )
        source.capturer(capturer, didCapture: frame)
    }

    /// Averages out to the requested FPS while tolerating a quarter frame of jitter. This is the
    /// only FPS limiter: adding `maxFramerate` would drop slightly early frames a second time.
    private func admitFrameLocked(_ now: Int64, force: Bool) -> Bool {
        let interval = shared.frameIntervalNs
        let due = shared.nextFrameNs
        // First frame, a long pause, or a clock that moved backwards.
        if due == 0 || now - due > interval || due - now > 2 * interval {
            shared.nextFrameNs = now + interval
            return true
        }
        if force {
            shared.nextFrameNs = min(due, now) + interval
            return true
        }
        guard now >= due - interval / 4 else { return false }
        shared.nextFrameNs = due + interval
        return true
    }

    func pushAudioPCM(_ interleavedInt16: UnsafeBufferPointer<Int16>, hostTime: UInt64) {}

    // MARK: Data channel

    @MainActor
    @discardableResult
    func sendDataChannelText(_ text: String) -> Bool {
        guard !closed, negotiated, let channel = lock.withLock({ shared.pairVerified ? shared.channel : nil }),
              channel.readyState == .open else { return false }
        let data = Data(text.utf8)
        guard channel.bufferedAmount + UInt64(data.count) <= UInt64(Self.maxPendingBytes) else {
            return false
        }
        return channel.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    private func announceChannelIfOpen(_ channel: RTCDataChannel) {
        guard channel.readyState == .open else { return }
        let first = lock.withLock { () -> Bool in
            guard shared.active, shared.pairVerified, !shared.channelAnnounced else { return false }
            shared.channelAnnounced = true
            return true
        }
        guard first else { return }
        let label = channel.label
        onMain { [weak self] in
            guard let self, !self.closed, self.negotiated, self.connected else { return }
            self.onDataChannelOpen?(label)
        }
    }

    // MARK: Lifecycle

    @MainActor
    private func handle(_ state: RTCPeerConnectionState) {
        guard !closed else { return }
        switch state {
        case .connected:
            watchdog?.cancel()
            watchdog = nil
            verification?.cancel()
            verification = Task { @MainActor [weak self] in await self?.verifySelectedPair() }
        case .disconnected:
            // Often transient, and onDisconnected ends the session.
            verification?.cancel()
            verification = nil
            connected = false
            lock.withLock { shared.pairVerified = false }
            startWatchdog(seconds: Self.disconnectGrace)
        case .failed:
            terminate()
        default:
            break
        }
    }

    /// Lets video flow and reports the connection only once both ends of the selected ICE pair are
    /// known to be on loopback. Anything else, including no answer within a second, ends the session.
    @MainActor
    private func verifySelectedPair() async {
        let deadline = Date().addingTimeInterval(1)
        while true {
            let pair = await currentReport().flatMap(Self.selectedPair)
            guard !closed, !Task.isCancelled else { return }
            if let pair {
                guard pair.local["protocol"] as? String == "udp",
                      pair.remote["protocol"] as? String == "udp",
                      Self.address(pair.local) == KiwyRTCSDP.loopback,
                      Self.address(pair.remote) == KiwyRTCSDP.loopback else { break }
                // Negotiation may have armed the handshake watchdog while this check was running.
                watchdog?.cancel()
                watchdog = nil
                lock.withLock { shared.pairVerified = true }
                connected = true
                if negotiated { announceConnected() }
                return
            }
            guard Date() < deadline else { break }
            try? await Task.sleep(for: .milliseconds(20))
            guard !closed, !Task.isCancelled else { return }
        }
        Self.logger.error("Closing: the selected ICE pair could not be confirmed on loopback")
        terminate()
    }

    @MainActor
    private func announceConnected() {
        guard !connectedAnnounced else { return }
        connectedAnnounced = true
        onConnected?()
        if let channel = lock.withLock({ shared.channel }) { announceChannelIfOpen(channel) }
    }

    @MainActor
    private func startWatchdog(seconds: Double) {
        watchdog?.cancel()
        watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.terminate()
        }
    }

    @MainActor
    private func terminate() {
        guard !closed else { return }
        let callback = onDisconnected
        onDisconnected = nil
        callback?()
        close()
    }

    @MainActor
    func close() {
        guard !closed else { return }
        closed = true
        watchdog?.cancel()
        watchdog = nil
        verification?.cancel()
        verification = nil
        connected = false
        onConnected = nil
        onDisconnected = nil
        onDataChannelOpen = nil
        onDataChannelMessage = nil
        let channel = lock.withLock { () -> RTCDataChannel? in
            let current = shared.channel
            shared = Shared()
            shared.active = false
            return current
        }
        channel?.delegate = nil
        channel?.close()
        sender = nil
        peer?.delegate = nil
        peer?.close()
        peer = nil
    }

    // MARK: Statistics

    @MainActor
    func snapshot() async -> MediaTransportSessionSnapshot {
        let video = await currentReport().map(Self.outboundVideo) ?? [:]
        func integer(_ key: String) -> Int? { (video[key] as? NSNumber)?.intValue }
        return MediaTransportSessionSnapshot(
            connectionState: closed ? "closed" : Self.name(peer?.connectionState ?? .new),
            iceState: closed ? "closed" : Self.name(peer?.iceConnectionState ?? .new),
            encoder: video["encoderImplementation"] as? String,
            width: integer("frameWidth"),
            height: integer("frameHeight"),
            framesEncoded: integer("framesEncoded"),
            fps: (video["framesPerSecond"] as? NSNumber)?.doubleValue
        )
    }

    /// Only values reported by WebRTC; whatever it does not report is left out.
    @MainActor
    func stats(includeExtended: Bool) async -> [String: Any] {
        guard let report = await currentReport() else { return [:] }
        let video = Self.outboundVideo(report)
        var result: [String: Any] = [:]
        func copy(_ keys: [String], from values: [String: NSObject]) {
            for key in keys { if let value = values[key] { result[key] = value } }
        }
        copy(["encoderImplementation", "powerEfficientEncoder", "framesPerSecond", "frameWidth",
              "frameHeight", "framesEncoded", "totalEncodeTime", "qualityLimitationReason"], from: video)
        if let frames = (video["framesEncoded"] as? NSNumber)?.doubleValue, frames > 0,
           let seconds = (video["totalEncodeTime"] as? NSNumber)?.doubleValue {
            result["avgEncodeMs"] = seconds * 1000 / frames
        }
        guard includeExtended else { return result }

        copy(["framesSent", "keyFramesEncoded", "packetsSent", "bytesSent", "pliCount", "nackCount",
              "retransmittedPacketsSent", "retransmittedBytesSent", "targetBitrate"], from: video)
        if let selected = Self.selectedPair(report) {
            copy(["currentRoundTripTime", "availableOutgoingBitrate"], from: selected.pair)
            for (side, candidate) in [("local", selected.local), ("remote", selected.remote)] {
                result["\(side)CandidateAddress"] = Self.address(candidate)
                result["\(side)CandidateType"] = candidate["candidateType"]
                result["\(side)CandidateProtocol"] = candidate["protocol"]
            }
        }
        return result
    }

    private typealias StatValues = [String: NSObject]

    private static func selectedPair(
        _ report: RTCStatisticsReport
    ) -> (pair: StatValues, local: StatValues, remote: StatValues)? {
        let transport = report.statistics.values.first { $0.type == "transport" }
        guard let pairID = transport?.values["selectedCandidatePairId"] as? String,
              let pair = report.statistics[pairID]?.values,
              let localID = pair["localCandidateId"] as? String,
              let remoteID = pair["remoteCandidateId"] as? String,
              let local = report.statistics[localID]?.values,
              let remote = report.statistics[remoteID]?.values else { return nil }
        return (pair, local, remote)
    }

    private static func address(_ candidate: StatValues) -> String? {
        (candidate["address"] ?? candidate["ip"]) as? String
    }

    @MainActor
    private func currentReport() async -> RTCStatisticsReport? {
        guard !closed, let peer else { return nil }
        let report = await peer.statistics()
        return closed ? nil : report
    }

    private static func outboundVideo(_ report: RTCStatisticsReport) -> [String: NSObject] {
        report.statistics.values.first {
            $0.type == "outbound-rtp" && $0.values["kind"] as? String == "video"
        }?.values ?? [:]
    }

    private static func name(_ state: RTCPeerConnectionState) -> String {
        switch state {
        case .new: return "new"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .disconnected: return "disconnected"
        case .failed: return "failed"
        case .closed: return "closed"
        @unknown default: return "unknown"
        }
    }

    private static func name(_ state: RTCIceConnectionState) -> String {
        switch state {
        case .new: return "new"
        case .checking: return "checking"
        case .connected: return "connected"
        case .completed: return "completed"
        case .failed: return "failed"
        case .disconnected: return "disconnected"
        case .closed: return "closed"
        default: return "unknown"
        }
    }
}

// MARK: - WebRTC callbacks (signaling thread)

extension KiwyRTCSession: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        onMain { [weak self] in self?.handle(newState) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        let valid = dataChannel.label == "input" && dataChannel.isOrdered && dataChannel.isReliable
        let accepted = valid && lock.withLock { () -> Bool in
            guard shared.active, shared.channel == nil else { return false }
            shared.channel = dataChannel
            return true
        }
        guard accepted else {
            Self.logger.warning("Rejected an unexpected data channel")
            dataChannel.close()
            return
        }
        dataChannel.delegate = self
        // The channel may have opened before the delegate was set.
        announceChannelIfOpen(dataChannel)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
}

extension KiwyRTCSession: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        announceChannelIfOpen(dataChannel)
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let data = buffer.data
        let cost = max(data.count, 1)
        let reserved = lock.withLock { () -> Bool in
            guard shared.active, shared.pairVerified, shared.pendingMessages < Self.maxPendingMessages,
                  shared.pendingBytes + cost <= Self.maxPendingBytes else { return false }
            shared.pendingMessages += 1
            shared.pendingBytes += cost
            return true
        }
        guard reserved else {
            Self.logger.warning("Dropped a data channel message: closed or over the pending limit")
            return
        }
        onMain { [weak self] in
            guard let self, !self.closed else { return }
            self.lock.withLock {
                self.shared.pendingMessages -= 1
                self.shared.pendingBytes -= cost
            }
            if self.connected && self.negotiated { self.onDataChannelMessage?(data) }
        }
    }
}
#endif
