import Foundation
import CryptoKit
import Compression

/// Short-lived, manually exchanged signaling. These strings contain local network
/// candidates, so keep them only in the current session and out of logs.
struct DirectCode {
    enum Issue: LocalizedError {
        case invalid, expired, wrongInvitation, noRoute, channel, disconnected, timeout, badFile, write, checksum, transfer, legacy, full, changed
        var errorDescription:String? {
            switch self {
            case .invalid: return "Código Directo no válido. Pega el código completo o importa el QR original."
            case .expired: return "El código venció o los relojes difieren. Crea una invitación nueva."
            case .wrongInvitation: return "Esta respuesta pertenece a otra invitación. Pide la respuesta de esta sesión."
            case .noRoute: return "No hay ruta directa. Comprueba la red de ambos equipos. Algunas redes bloquean la conexión sin retransmisión."
            case .channel: return "El otro equipo envió datos incompatibles. Se cerró la sesión."
            case .disconnected: return "Se perdió la conexión. Se cerraron la pantalla, el control y las transferencias."
            case .timeout: return "Terminó el tiempo de la sesión. Para volver a conectar crea otra invitación."
            case .full: return "No hay suficiente espacio en la carpeta de destino."
            case .changed: return "El archivo original cambió. Vuelve a enviarlo."
            case .legacy: return "Esta versión del otro equipo admite archivos de hasta 25 MiB."
            case .badFile: return "Elige un archivo normal de hasta 300 GB, con contenido y un nombre sencillo."
            case .write: return "No se pudo guardar. Elige un nombre nuevo y una carpeta donde puedas escribir."
            case .checksum: return "El archivo no coincide con el original. Se descartó la transferencia."
            case .transfer: return "Se canceló la transferencia."
            }
        }
    }
    let value:String
    let expires:Int
    let sdp:String

    static var now:Int {Int(Date().timeIntervalSince1970)}
    static func sha(_ data:Data)->String {
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    static func comparison(_ invitation:String,_ reply:String)->String {
        String(sha(Data((invitation+"\n"+reply).utf8)).prefix(20)).uppercased()
    }

    // COMPRESSION_ZLIB on Apple platforms is raw DEFLATE (RFC 1951).
    private static func transform(_ input:Data,encode:Bool)throws->Data {
        let cap=encode ? 24576:32768
        let output=UnsafeMutablePointer<UInt8>.allocate(capacity:cap+1)
        defer{output.deallocate()}
        return try input.withUnsafeBytes { bytes in
            guard let src=bytes.bindMemory(to:UInt8.self).baseAddress,!input.isEmpty else{throw Issue.invalid}
            var stream=compression_stream(dst_ptr:output,dst_size:cap+1,src_ptr:src,src_size:input.count,state:nil)
            guard compression_stream_init(&stream,encode ? COMPRESSION_STREAM_ENCODE:COMPRESSION_STREAM_DECODE,COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else{throw Issue.invalid}
            defer{compression_stream_destroy(&stream)}
            stream.dst_ptr=output;stream.dst_size=cap+1;stream.src_ptr=src;stream.src_size=input.count
            let result=compression_stream_process(&stream,Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            let count=cap+1-stream.dst_size
            guard result==COMPRESSION_STATUS_END,stream.src_size==0,(1...cap).contains(count) else{throw Issue.invalid}
            return Data(bytes:output,count:count)
        }
    }
    static func validate(_ text:String)throws {
        guard text.utf8.count<=32768,!text.utf8.contains(0) else{throw Issue.invalid}
        let lines=text.split(whereSeparator:\.isNewline)
        let media=lines.filter{$0.hasPrefix("m=")}
        let fingerprints=lines.filter{$0.hasPrefix("a=fingerprint:")}
        let candidates=lines.filter{$0.hasPrefix("a=candidate:")}
        guard lines.first=="v=0",media.count==1,
              let entry=media.first,
              String(entry).range(of:#"^m=application [1-9][0-9]{0,4} UDP/DTLS/SCTP webrtc-datachannel$"#,options:.regularExpression) != nil,
              UInt16(entry.split(separator:" ")[1]) != nil,
              fingerprints.count==1,let fp=fingerprints.first,
              String(fp).range(of:#"^a=fingerprint:sha-256 (?:[0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$"#,options:.regularExpression) != nil,
              !candidates.isEmpty,!candidates.contains(where:{$0.lowercased().split(whereSeparator:\.isWhitespace).contains("relay")}) else{throw Issue.invalid}
    }

    private static func payload(_ data:Data)->String {
        data.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    static func export(sdp:String,replyingTo offer:DirectCode?=nil,now:Int=now)throws->DirectCode {
        try validate(sdp)
        let expires=offer?.expires ?? now+300
        guard expires>now,expires<=now+360 else{throw Issue.expired}
        let prefix=offer.map{"K1A.\(expires)."+sha(Data($0.value.utf8))+"."} ?? "K1O.\(expires)."
        let full=prefix+payload(try transform(Data(sdp.utf8),encode:true))
        guard full.utf8.count<=24576 else{throw Issue.invalid}
        return DirectCode(value:full,expires:expires,sdp:sdp)
    }
    static func parse(_ input:String,replyingTo offer:DirectCode?=nil,now:Int=now)throws->DirectCode {
        let raw=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard raw.utf8.count<=24576 else{throw Issue.invalid}
        let parts=raw.components(separatedBy:".")
        guard parts.count==(offer==nil ? 3:4),parts[0]==(offer==nil ? "K1O":"K1A"),
              parts[1].utf8.count==10,parts[1].utf8.allSatisfy({(48...57).contains($0)}),
              let expires=Int(parts[1]),let encoded=parts.last,!encoded.isEmpty else{throw Issue.invalid}
        guard now<expires,expires<=now+360 else{throw Issue.expired}
        if let offer {
            guard expires==offer.expires,parts[2]==sha(Data(offer.value.utf8)) else{throw Issue.wrongInvitation}
        }
        let normalized=encoded.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        let padding=String(repeating:"=",count:(4-normalized.utf8.count%4)%4)
        guard let compressed=Data(base64Encoded:normalized+padding),payload(compressed)==encoded,
              let text=String(data:try transform(compressed,encode:false),encoding:.utf8) else{throw Issue.invalid}
        try validate(text)
        return DirectCode(value:raw,expires:expires,sdp:text)
    }
}

struct DirectBatchItem:Codable {let id:String,name:String,size:Int}

struct DirectPacket:Codable {
    let t:String
    var id:String?=nil
    var name:String?=nil
    var size:Int?=nil
    var sha:String?=nil
    var n:Int?=nil
    var data:String?=nil
    var sdp:String?=nil
    var control:Bool?=nil
    var platform:String?=nil
    var v:Int?=nil
    var fileGate:Int?=nil
    var autoView:Bool?=nil
    var batch:Int?=nil
    var items:[DirectBatchItem]?=nil
    var ids:[String]?=nil
    var videoV:Int?=nil
    var fpsV:Int?=nil
    var maxFPS:Int?=nil
    var profile:String?=nil
    var applied:Bool?=nil
    var parallelV:Int?=nil
}
