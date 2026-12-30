import Foundation

/// Bounds for the transmitted image. Never change the physical display or select a source.
struct PairVideo: Equatable, Sendable {
    static let resolutions = [0, 480, 720, 1080]
    static let rates = [0, 15, 24, 30, 60, 90, 120]
    static let automatic = PairVideo(lines: 0, rate: 0)
    let lines: Int
    let rate: Int
    private init(lines: Int, rate: Int) { self.lines = lines; self.rate = rate }
    var wire: String { "\(lines)@\(rate)" }
    init?(_ raw: String?) {
        guard let raw, raw.utf8.count <= 8 else { return nil }
        let parts = raw.split(separator:"@", omittingEmptySubsequences:false)
        guard parts.count == 2, let lines = Int(parts[0]), let rate = Int(parts[1]),
              Self.resolutions.contains(lines), Self.rates.contains(rate),
              raw == "\(lines)@\(rate)" else { return nil }
        self.init(lines:lines,rate:rate)
    }
    // Allow fractional display timings such as 59.94 and 119.88 Hz.
    static func displayLimit(_ hz:Double) -> Int {
        guard hz.isFinite,hz>0 else{return 60}
        return rates.last { $0>0 && Double($0)<=hz+0.2 } ?? 15
    }
    static func peerLimit(_ advertised:Int?, extended:Bool) -> Int {
        guard extended,let advertised,(15...120).contains(advertised) else{return 60}
        return displayLimit(Double(advertised))
    }
    func limited(to ceiling:Int) -> PairVideo {
        PairVideo(lines:lines,rate:Self.rates.last { $0<=min(rate,ceiling) } ?? 0)
    }
    var macFPS: Int32 { Int32(rate == 0 ? 60 : rate) }
    func fit(_ width:Int, _ height:Int) -> (width:Int,height:Int) {
        let longSide = lines == 480 ? 854 : lines == 720 ? 1280 : 1920
        let shortSide = lines == 0 ? 1080 : lines
        let scale=min(1.0,Double(longSide)/Double(max(width,height)),Double(shortSide)/Double(min(width,height)))
        return (max(2,Int(Double(width)*scale)/2*2), max(2,Int(Double(height)*scale)/2*2))
    }

    // Only numerical inbound counters. Never include candidate addresses or track IDs.
    static func summary(fps: NSNumber?, rtt: NSNumber?, jitter: NSNumber?, dropped: NSNumber?) -> String? {
        var lines = [String]()
        func add(_ value: NSNumber?, _ label: String, _ unit: String, scale: Double = 1) {
            guard let n = value?.doubleValue, (n * scale).isFinite, n >= 0 else { return }
            lines.append(label + String(format: "%.0f", n * scale) + unit)
        }
        add(fps, "", " fps")
        add(rtt, "Ida y vuelta ", " ms", scale: 1000)
        add(jitter, "Variación ", " ms", scale: 1000)
        add(dropped, "Descartados ", "")
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }
}

/// What the negotiated versions and the role permit. Necessary, never sufficient:
/// the session still checks its own live screen state. Only version 1 is understood.
struct DirectVideoPolicy {
    let videoV:Int?
    let fpsV:Int?
    let verified:Bool
    let host:Bool
    private var settings:Bool {verified && videoV==1}
    var extended:Bool {settings && fpsV==1}
    var canRequest:Bool {settings && !host}
    var canApply:Bool {settings && host}
    func ceiling(_ displayLimit:Int) -> Int {extended ? displayLimit:60}
}

/// The viewer's side of a quality change. The confirmed profile and the user's
/// preference are separate: an adaptation changes the first, never the second.
struct DirectVideoNegotiation {
    struct Request:Equatable {
        let n:Int
        let sent:PairVideo
        let preference:PairVideo
        /// True only for a choice made by the user.
        let remember:Bool
    }
    enum Outcome:Equatable {
        case ignored,refused
        case applied(save:PairVideo?)
    }
    var active=PairVideo.automatic
    var hostLimit=60
    var viewerLimit=60
    private(set) var preferred=PairVideo.automatic
    private(set) var serial=0
    /// Locks the controls. A timeout clears it, but `last` may still be acknowledged.
    private(set) var pending:PairVideo?
    private(set) var limitsChanged=false
    private var last:Request?

    var limit:Int {min(viewerLimit,hostLimit)}
    // Use the screen cadence for high rates, including 90 fps on a 120 Hz display.
    var renderLimit:Int {active.rate>60 ? viewerLimit:min(60,viewerLimit)}

    /// The stream starts in automatic. A restored profile is only a preference.
    mutating func beginWatching(viewerLimit:Int) {
        preferred=active;active = .automatic
        self.viewerLimit=viewerLimit
    }
    /// Leaves the preference ready for the next screen. The serial keeps growing,
    /// so a late reply about an earlier screen can never match a new request.
    mutating func endScreen(started:Bool) {
        if started {active=preferred}
        pending=nil;last=nil;limitsChanged=false
        hostLimit=60;viewerLimit=60
    }
    func choose(_ value:PairVideo) -> Request? {
        make(value,preference:value,remember:true)
    }
    // Changing only the size keeps the rate in use, without erasing a faster saved one.
    func resize(_ lines:Int) -> Request? {
        guard let value=PairVideo("\(lines)@\(active.rate)"),
              let preference=PairVideo("\(lines)@\(preferred.rate)") else{return nil}
        return make(value,preference:preference,remember:true)
    }
    /// Call after a limit changes. While a request is pending, only take note of it.
    mutating func adapt() -> Request? {
        guard pending==nil else{limitsChanged=true;return nil}
        limitsChanged=false
        // An unanswered manual choice is still what the user wants.
        if let last,last.remember {return make(last.preference,preference:last.preference,remember:true)}
        // Supersede a timed-out request even if our last confirmed profile already fits.
        guard last != nil || preferred.limited(to:limit) != active else{return nil}
        return make(preferred,preference:preferred,remember:false)
    }
    private func make(_ value:PairVideo,preference:PairVideo,remember:Bool) -> Request? {
        guard pending==nil else{return nil}
        return Request(n:serial+1,sent:value.limited(to:limit),preference:preference,remember:remember)
    }
    /// Only after the request was really sent. Until then the previous one stays valid.
    mutating func commit(_ request:Request) {
        serial=request.n;last=request;pending=request.sent;limitsChanged=false
    }
    mutating func expire() -> Bool {
        guard pending != nil else{return false}
        pending=nil
        return true
    }
    mutating func resolve(n:Int?,profile:String?,applied:Bool?) -> Outcome {
        guard let request=last,n==request.n else{return .ignored}
        pending=nil;last=nil
        let actual=PairVideo(profile)
        if let actual {active=actual}
        guard applied==true,actual==request.sent else{return .refused}
        guard request.remember else{return .applied(save:nil)}
        preferred=request.preference
        return .applied(save:preferred)
    }
}

/// Single-producer, single-slot coalescing mailbox delivering the newest frame
/// on a serial userInitiated queue without holding the input lock during delivery.
final class LatestFrameMailbox<Frame>: @unchecked Sendable {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let deliver: (Frame) -> Void
    private var pending: Frame?
    private var scheduled = false
    private var disabled = false

    init(label: String = "dev.kiwy.remote.assistance.mailbox", deliver: @escaping (Frame) -> Void) {
        self.queue = DispatchQueue(label: label, qos: .userInitiated)
        self.queue.setSpecific(key: queueKey, value: 1)
        self.deliver = deliver
    }

    func submit(_ frame: Frame) {
        lock.lock()
        guard !disabled else {
            lock.unlock()
            return
        }
        let replaced = pending
        pending = frame
        if !scheduled {
            scheduled = true
            queue.async { self.drain() }
        }
        lock.unlock()
        withExtendedLifetime(replaced) {}
    }

    func invalidate() { flush(terminal:false) }
    func disable() { flush(terminal:true) }

    private func discard(terminal:Bool) {
        lock.lock()
        if terminal { disabled = true }
        let dropped = pending
        pending = nil
        lock.unlock()
        withExtendedLifetime(dropped) {}
    }

    private func flush(terminal:Bool) {
        discard(terminal:terminal)
        // No input lock while waiting for an in-flight delivery.
        if DispatchQueue.getSpecific(key: queueKey) == nil {
            queue.sync {}
        }
    }

    private func drain() {
        while true {
            lock.lock()
            guard !disabled, let frame = pending else {
                scheduled = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()
            deliver(frame)
        }
    }
}
