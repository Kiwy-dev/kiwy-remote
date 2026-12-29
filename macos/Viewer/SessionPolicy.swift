import Foundation

struct DesktopStatus: Decodable {
    struct Display: Decodable, Equatable {
        let id: String
        var name: String?
        var width, height, pixelWidth, pixelHeight: Int?
        var primary: Bool?
        var portrait: Bool { (pixelHeight ?? height ?? 0) > (pixelWidth ?? width ?? 0) }
        var label: String {
            var result = name ?? id
            if let w = pixelWidth ?? width, let h = pixelHeight ?? height {
                result += " · \(w) × \(h)" + (portrait ? " vertical" : " horizontal")
            }
            return result + (primary == true ? " · Principal" : "")
        }
    }
    let displays: [Display]
    var platform: String?
    var screenRecording, accessibility: Bool?
    var displayError, networkError: String?

    func selection(_ preferred: String?) -> Display? {
        displays.first { $0.id == preferred } ?? displays.first { $0.primary == true } ?? displays.first
    }

    func problem(windows: Bool) -> String? {
        if !windows && screenRecording == false {
            return "En la Mac remota, permite a Kiwy Remote en Privacidad y seguridad → Grabación de pantalla. Luego vuelve a abrir Kiwy."
        }
        if displays.isEmpty {
            if windows {
                return "Windows no ofrece una pantalla. Comprueba el monitor y la sesión local. Si la PC está bloqueada, revisa Entrar a Windows."
            }
            return "No hay monitor disponible en la Mac. Conecta o activa una pantalla y vuelve a intentar."
        }
        if screenRecording == false { return "Windows no puede capturar la pantalla. Revisa la sesión y el controlador de video." }
        return nil
    }
}

enum StreamProfile: String, CaseIterable {
    case automatic = "Automática"
    case low = "Ahorro · 720p"
    case medium = "Normal · 1080p"
    case high = "Fluida · 1080p 60 fps"

    func parameters(portrait: Bool, degraded: Bool) -> [String: Any] {
        let low = self == .low || (self == .automatic && degraded)
        let (w,h) = low ? (1280,720) : (1920,1080)
        return ["codec":"H264", "fps": self == .high ? 60 : 30,
                "maxWidth": portrait ? h : w, "maxHeight": portrait ? w : h,
                "maxBitrateMbps":low ? 5 : (self == .high ? 24 : 12)]
    }
}

struct SessionHealth {
    enum State: Equatable { case waiting, videoOnly, ready, interrupted, retry }
    private var started: TimeInterval
    private var lastFrame: TimeInterval?
    private var remoteFrames: Int64?
    private var possibleStall: TimeInterval?
    private var loss: TimeInterval?
    private var controlLoss: TimeInterval?
    init(start: TimeInterval) { started = start }
    mutating func receivedFrame(at time: TimeInterval) {
        if time != lastFrame {possibleStall=nil}
        lastFrame=time
    }
    // Static desktops can stop producing frames for minutes. A frozen video
    // requires evidence that the sender is still encoding new images.
    mutating func sampleRemote(_ frames:Int64, now:TimeInterval) {
        defer {remoteFrames=frames}
        if let lastFrame,now-lastFrame>3,let remoteFrames,frames>remoteFrames,possibleStall==nil {
            possibleStall=now
        }
    }
    mutating func state(now: TimeInterval, connected: Bool, input: Bool) -> State {
        if !connected {
            if loss == nil { loss = now }
            return now - (loss ?? now) >= 5 ? .retry : .interrupted
        }
        loss = nil
        guard lastFrame != nil else { return now - started >= 20 ? .retry : .waiting }
        if let possibleStall {
            if now - possibleStall >= 10 {return .retry}
            if now - possibleStall >= 3 {return .interrupted}
        }
        if !input {
            if controlLoss == nil { controlLoss = now }
            return now - (controlLoss ?? now) >= 10 ? .retry : .videoOnly
        }
        controlLoss = nil
        return .ready
    }
}

struct SoundMeter {
    private var packets: Int64 = 0
    private var energy = 0.0
    private var quiet = 0
    mutating func update(packets next: Int64?, energy total: Double?, muted: Bool, negotiated: Bool) -> String {
        guard negotiated else { return "Sin audio del anfitrión" }
        guard !muted else { return "Silenciado" }
        guard let next, next > packets else { return "Sin señal de audio" }
        packets = next
        guard let total else { return "Recibiendo audio" }
        quiet = total > energy ? 0 : quiet + 1
        energy = total
        return quiet >= 2 ? "Audio en silencio" : "Recibiendo audio"
    }
}
