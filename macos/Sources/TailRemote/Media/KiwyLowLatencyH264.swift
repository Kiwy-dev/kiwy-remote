#if KIWY_RTC_LAB && !TAILREMOTE_RELEASE_APP
import CoreMedia
import CoreVideo
import Foundation
import OSLog
import VideoToolbox
import WebRTC

/// Laboratory H.264 encoder: hardware VideoToolbox with low-latency rate control.
///
/// Accepts only native 1280x720 NV12 frames. It never converts, crops, scales or falls back. Any
/// failure is logged once and makes `encode` return an error until the next `startEncode`.
///
/// Locking: `control` serializes the API and is never taken by VideoToolbox's output handler, which
/// only touches the sink. The WebRTC callback must not call back into the encoder.
final class KiwyLowLatencyH264: NSObject, RTCVideoEncoder {
    /// WebRTC's WEBRTC_VIDEO_CODEC_* values.
    private enum Code {
        static let ok = 0
        static let noOutput = 1
        static let error = -1
        static let badParameter = -4
        static let uninitialized = -7
    }

    private static let width = 1280
    private static let height = 720
    private static let pixelFormats: Set<OSType> = [
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    ]

    let resolutionAlignment = 2
    let applyAlignmentToAllSimulcastLayers = false
    let supportsNativeHandle = true

    private let profileLevel: CFString
    private let sink: KiwyH264Sink
    private let control = NSLock()

    // Guarded by `control`.
    private var session: VTCompressionSession?
    private var contentType: RTCVideoContentType = .unspecified
    private var maxBitrateBps = Int.max
    private var bitrateBps = 0
    private var frameRate = 0
    private var lastPTS = Int64.min

    /// Nil unless the format is H.264, packetization mode 1, with a profile this encoder can honor.
    init?(codecInfo: RTCVideoCodecInfo) {
        let id = codecInfo.parameters["profile-level-id"] ?? "42e01f"
        guard codecInfo.name.uppercased() == "H264",
              codecInfo.parameters["packetization-mode"] == "1",
              id.count == 6, let value = UInt32(id, radix: 16) else { return nil }
        let profile = UInt8(value >> 16 & 0xff)
        let constraints = UInt8(value >> 8 & 0xff)
        switch (profile, constraints) {
        case (0x42, _) where constraints & 0x40 != 0:
            profileLevel = kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel
        case (0x64, 0x0c):
            profileLevel = kVTProfileLevel_H264_ConstrainedHigh_AutoLevel
        case (0x64, 0x00):
            profileLevel = kVTProfileLevel_H264_High_AutoLevel
        default:
            return nil
        }
        sink = KiwyH264Sink(profile: profile, maxLevel: UInt8(value & 0xff))
        super.init()
    }

    deinit {
        sink.reset(clearCallback: true)
        if let session { VTCompressionSessionInvalidate(session) }
    }

    func implementationName() -> String { "KiwyRTC VideoToolbox Low Latency" }

    /// Nil disables WebRTC's quality scaler, so the resolution stays fixed.
    func scalingSettings() -> RTCVideoEncoderQpThresholds? { nil }

    func setCallback(_ callback: RTCVideoEncoderCallback?) {
        sink.setCallback(callback)
    }

    // MARK: Lifecycle

    func startEncode(with settings: RTCVideoEncoderSettings, numberOfCores: Int32) -> Int {
        control.lock()
        defer { control.unlock() }
        // WebRTC registers its callback separately, so a restart keeps it.
        tearDown(clearCallback: false)

        guard Int(settings.width) == Self.width, Int(settings.height) == Self.height else {
            sink.fail("unsupported size \(settings.width)x\(settings.height)")
            return Code.badParameter
        }
        let specification: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true
        ]
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(Self.width),
            height: Int32(Self.height),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: specification as CFDictionary,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created
        )
        guard status == noErr, let created else {
            sink.fail("VTCompressionSessionCreate returned \(status)")
            return Code.error
        }
        session = created
        contentType = settings.mode == .screensharing ? .screenshare : .unspecified
        maxBitrateBps = settings.maxBitrate > 0 ? Int(settings.maxBitrate) * 1000 : Int.max
        bitrateBps = 0
        frameRate = 0
        lastPTS = Int64.min

        let configured = set(created, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
            && set(created, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
            && set(created, kVTCompressionPropertyKey_ProfileLevel, profileLevel)
            // Some encoders do not expose these two. Low-latency mode is already one-in, one-out.
            && set(created, kVTCompressionPropertyKey_MaxFrameDelayCount, NSNumber(value: 0),
                   optional: true)
            && set(created, kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: 7200),
                   optional: true)
            && applyRates(created, kbps: max(settings.startBitrate, 100), fps: settings.maxFramerate)
        guard configured else {
            tearDown(clearCallback: false, keepFailure: true)
            return Code.error
        }
        let prepared = VTCompressionSessionPrepareToEncodeFrames(created)
        guard prepared == noErr else {
            tearDown(clearCallback: false)
            sink.fail("VTCompressionSessionPrepareToEncodeFrames returned \(prepared)")
            return Code.error
        }
        return Code.ok
    }

    /// Once this returns, the callback is neither running nor will run again.
    func release() -> Int {
        control.lock()
        defer { control.unlock() }
        tearDown(clearCallback: true)
        return Code.ok
    }

    /// Detaches the sink first: it waits for a delivery in progress and turns later ones into
    /// no-ops. No sink lock is held while VideoToolbox drains.
    private func tearDown(clearCallback: Bool, keepFailure: Bool = false) {
        sink.reset(clearCallback: clearCallback, keepFailure: keepFailure)
        if let session { VTCompressionSessionInvalidate(session) }
        session = nil
    }

    // MARK: Encoding

    func encode(
        _ frame: RTCVideoFrame,
        codecSpecificInfo info: (any RTCCodecSpecificInfo)?,
        frameTypes: [NSNumber]
    ) -> Int {
        control.lock()
        defer { control.unlock() }
        guard let session else { return Code.uninitialized }
        guard let pixelBuffer = Self.nativePixelBuffer(frame) else {
            sink.fail("the frame is not a native, uncropped 1280x720 NV12 pixel buffer")
            return Code.error
        }

        let wantsKey = frameTypes.contains { $0.uintValue == RTCFrameType.videoFrameKey.rawValue }
        let ticket: KiwyH264Sink.Ticket
        switch sink.admit(key: wantsKey) {
        case .failed: return Code.error
        case .full: return Code.noOutput
        case .accepted(let accepted): ticket = accepted
        }

        let metadata = KiwyH264Sink.Metadata(
            width: Int32(Self.width),
            height: Int32(Self.height),
            timeStamp: UInt32(bitPattern: frame.timeStamp),
            captureTimeMs: frame.timeStampNs / 1_000_000,
            rotation: frame.rotation,
            contentType: contentType
        )
        // VideoToolbox needs increasing times. The metadata keeps the original ones.
        let pts = lastPTS == Int64.min ? frame.timeStampNs : max(frame.timeStampNs, lastPTS + 1)
        lastPTS = pts
        let options: [CFString: Any] = [kVTEncodeFrameOptionKey_ForceKeyFrame: true]
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(value: pts, timescale: 1_000_000_000),
            duration: .invalid,
            frameProperties: ticket.forcedKey ? options as CFDictionary : nil,
            infoFlagsOut: nil,
            outputHandler: { [sink] status, flags, sample in
                sink.complete(ticket, metadata, status: status, flags: flags, sample: sample)
            }
        )
        guard status == noErr else {
            sink.fail("VTCompressionSessionEncodeFrame returned \(status)")
            return Code.error
        }
        return Code.ok
    }

    private static func nativePixelBuffer(_ frame: RTCVideoFrame) -> CVPixelBuffer? {
        guard let buffer = frame.buffer as? RTCCVPixelBuffer, !buffer.requiresCropping(),
              Int(frame.width) == width, Int(frame.height) == height else { return nil }
        let pixels = buffer.pixelBuffer
        guard CVPixelBufferGetWidth(pixels) == width, CVPixelBufferGetHeight(pixels) == height,
              pixelFormats.contains(CVPixelBufferGetPixelFormatType(pixels)) else { return nil }
        return pixels
    }

    // MARK: Rates

    func setBitrate(_ bitrateKbit: UInt32, framerate: UInt32) -> Int32 {
        control.lock()
        defer { control.unlock() }
        guard let session else { return Int32(Code.uninitialized) }
        return Int32(applyRates(session, kbps: bitrateKbit, fps: framerate) ? Code.ok : Code.error)
    }

    /// Zero means "paused" or "unknown" to WebRTC, so the previous value stays.
    private func applyRates(_ session: VTCompressionSession, kbps: UInt32, fps: UInt32) -> Bool {
        let newBitrate = min(Int(kbps) * 1000, maxBitrateBps)
        if newBitrate > 0, newBitrate != bitrateBps {
            guard set(session, kVTCompressionPropertyKey_AverageBitRate,
                      NSNumber(value: newBitrate)) else { return false }
            bitrateBps = newBitrate
        }
        if fps > 0, Int(fps) != frameRate {
            guard set(session, kVTCompressionPropertyKey_ExpectedFrameRate,
                      NSNumber(value: fps)) else { return false }
            frameRate = Int(fps)
        }
        return true
    }

    private func set(
        _ session: VTCompressionSession, _ key: CFString, _ value: CFTypeRef?, optional: Bool = false
    ) -> Bool {
        let status = VTSessionSetProperty(session, key: key, value: value)
        if status == noErr { return true }
        if optional, status == kVTPropertyNotSupportedErr {
            KiwyH264Sink.logger.notice("\(key as String, privacy: .public) is not supported")
            return true
        }
        sink.fail("setting \(key as String) returned \(status)")
        return false
    }
}

/// Receives VideoToolbox output. It is separate from the encoder so that output handlers never keep
/// the encoder alive or destroy its session from VideoToolbox's own thread.
///
/// Lock order: `delivery`, then `state`. `delivery` is held while calling WebRTC.
private final class KiwyH264Sink: @unchecked Sendable {
    struct Ticket {
        let id: UInt64
        let forcedKey: Bool
    }

    enum Admission {
        case accepted(Ticket)
        case full
        case failed
    }

    struct Metadata {
        let width: Int32
        let height: Int32
        let timeStamp: UInt32
        let captureTimeMs: Int64
        let rotation: RTCVideoRotation
        let contentType: RTCVideoContentType
    }

    private struct BitstreamError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static let logger = Logger(subsystem: "dev.kiwy.remote", category: "KiwyH264")
    /// One frame being encoded and one waiting.
    private static let maxInFlight = 2

    private let profile: UInt8
    private let maxLevel: UInt8

    private let delivery = NSLock()
    private var callback: RTCVideoEncoderCallback?

    private let state = NSLock()
    /// IDs are never reused, so output from an earlier session is recognized and ignored.
    private var inFlight: Set<UInt64> = []
    private var lastID: UInt64 = 0
    private var needsKey = true
    private var failed = false

    init(profile: UInt8, maxLevel: UInt8) {
        self.profile = profile
        self.maxLevel = maxLevel
    }

    func setCallback(_ callback: RTCVideoEncoderCallback?) {
        delivery.withLock { self.callback = callback }
    }

    func reset(clearCallback: Bool, keepFailure: Bool = false) {
        delivery.withLock {
            if clearCallback { callback = nil }
            state.withLock {
                inFlight.removeAll()
                needsKey = true
                if !keepFailure { failed = false }
            }
        }
    }

    func fail(_ message: String) {
        let first = state.withLock { () -> Bool in
            defer { failed = true }
            return !failed
        }
        if first { Self.logger.error("H.264 encoder failed: \(message, privacy: .public)") }
    }

    /// A keyframe request survives until a frame carrying it is accepted.
    func admit(key: Bool) -> Admission {
        state.withLock {
            guard !failed else { return .failed }
            if key { needsKey = true }
            guard inFlight.count < Self.maxInFlight else { return .full }
            lastID += 1
            inFlight.insert(lastID)
            let ticket = Ticket(id: lastID, forcedKey: needsKey)
            needsKey = false
            return .accepted(ticket)
        }
    }

    func complete(
        _ ticket: Ticket, _ metadata: Metadata,
        status: OSStatus, flags: VTEncodeInfoFlags, sample: CMSampleBuffer?
    ) {
        delivery.withLock {
            guard state.withLock({ inFlight.remove(ticket.id) != nil }) else { return }
            guard status == noErr else {
                fail("the output handler received \(status)")
                return
            }
            guard !flags.contains(.frameDropped), let sample else {
                // Rate control dropped it. Only a lost keyframe has to be asked for again.
                if ticket.forcedKey { state.withLock { needsKey = true } }
                return
            }
            guard let callback else {
                state.withLock { needsKey = true }
                return
            }
            do {
                let (data, isKey) = try annexB(sample)
                let image = RTCEncodedImage()
                image.buffer = data
                image.encodedWidth = metadata.width
                image.encodedHeight = metadata.height
                image.timeStamp = metadata.timeStamp
                image.captureTimeMs = metadata.captureTimeMs
                image.rotation = metadata.rotation
                image.contentType = metadata.contentType
                image.frameType = isKey ? .videoFrameKey : .videoFrameDelta
                // Invalid timing flags. With the encode times left at zero, WebRTC fills in its own.
                image.flags = 0xff
                let info = RTCCodecSpecificInfoH264()
                info.packetizationMode = .nonInterleaved
                _ = callback(image, info)
            } catch {
                fail((error as? BitstreamError)?.message ?? "\(error)")
            }
        }
    }

    /// Copies the access unit once and turns its 4-byte NAL lengths into start codes in place.
    /// Keyframes are preceded by every parameter set.
    private func annexB(_ sample: CMSampleBuffer) throws -> (data: Data, isKey: Bool) {
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let block = CMSampleBufferGetDataBuffer(sample) else {
            throw BitstreamError("the sample has no format or data")
        }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[CFString: Any]]
        let isKey = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)

        var setCount = 0
        var lengthSize: Int32 = 0
        let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
            parameterSetCountOut: &setCount, nalUnitHeaderLengthOut: &lengthSize
        )
        guard status == noErr, setCount >= 2, lengthSize == 4 else {
            throw BitstreamError("unexpected H.264 format description (\(status))")
        }

        let length = CMBlockBufferGetDataLength(block)
        guard length > 0 else { throw BitstreamError("empty access unit") }
        var output = Data(capacity: length + 256)
        if isKey {
            for index in 0..<setCount { try appendParameterSet(index, of: format, to: &output) }
        }
        let start = output.count
        output.count += length
        try output.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            guard let base = bytes.baseAddress, CMBlockBufferCopyDataBytes(
                block, atOffset: 0, dataLength: length, destination: base + start
            ) == noErr else { throw BitstreamError("the access unit could not be copied") }
            var offset = start
            while offset < bytes.count {
                let available = bytes.count - offset - 4
                guard available > 0 else { throw BitstreamError("truncated NAL length") }
                var size = 0
                for index in offset..<(offset + 4) { size = size << 8 | Int(bytes[index]) }
                guard size > 0, size <= available else { throw BitstreamError("invalid NAL length") }
                bytes[offset] = 0
                bytes[offset + 1] = 0
                bytes[offset + 2] = 0
                bytes[offset + 3] = 1
                offset += 4 + size
            }
        }
        return (output, isKey)
    }

    private func appendParameterSet(
        _ index: Int, of format: CMFormatDescription, to output: inout Data
    ) throws {
        var pointer: UnsafePointer<UInt8>?
        var size = 0
        let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
            parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
        )
        guard status == noErr, let pointer, size > 0 else {
            throw BitstreamError("missing parameter set \(index) (\(status))")
        }
        // The level is automatic, so check what the encoder really chose against the negotiation.
        if pointer[0] & 0x1f == 7 {
            guard size >= 4, pointer[1] == profile, pointer[3] <= maxLevel else {
                throw BitstreamError("the SPS does not fit the negotiated profile and level")
            }
        }
        output.append(contentsOf: [0, 0, 0, 1])
        output.append(pointer, count: size)
    }
}
#endif
