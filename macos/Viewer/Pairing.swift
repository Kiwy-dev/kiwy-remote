import AppKit
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

enum Pairing {
    static func code(_ address:String)->NSImage? {
        guard let host=PrivateAddress.parse(address)?.host else{return nil}
        let filter=CIFilter.qrCodeGenerator()
        filter.message=Data("https://\(host):7443/".utf8)
        filter.correctionLevel="M"
        guard let code=filter.outputImage else{return nil}
        let padded=code.composited(over:CIImage(color:.white).cropped(to:code.extent.insetBy(dx:-4,dy:-4)))
            .transformed(by:CGAffineTransform(scaleX:10,y:10))
        guard let bitmap=CIContext().createCGImage(padded,from:padded.extent) else{return nil}
        return NSImage(cgImage:bitmap,size:NSSize(width:bitmap.width,height:bitmap.height))
    }
}
struct LinkedDevices: View {
    @ObservedObject var store:Directory
    let info:Login
    var devices:[Device] { (info.devices ?? []).filter{$0.mine && !$0.host} }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Quién puede entrar").font(.title3.bold())
                Spacer()
                Button(store.pairing ? "Listo":"Vincular dispositivo") {
                    store.pairing.toggle()
                    store.copied=false
                }.controlSize(.large)
            }
            if store.pairing {
                VStack(alignment:.leading,spacing:12) {
                    Text("1. Autoriza tu dispositivo").font(.headline)
                    if devices.allSatisfy(\.allowed) {
                        Text("Si falta un equipo, conecta Tailscale con tu misma cuenta.").foregroundStyle(.secondary)
                    }
                    ForEach(devices.filter{!$0.allowed}){ d in item(d) }
                    Divider()
                    HStack(spacing:18) {
                        if let qr=store.qr {
                            Image(nsImage:qr).interpolation(.none).resizable().frame(width:150,height:150)
                                .accessibilityLabel("QR privado de esta Mac")
                        }
                        VStack(alignment:.leading,spacing:10) {
                            Text("2. Agrega esta Mac").font(.headline)
                            Text("En tu celular toca Agregar equipo → Escanear QR. En una computadora, usa el enlace privado.")
                                .fixedSize(horizontal:false,vertical:true)
                            if let raw=info.url, let address=PrivateAddress.parse(raw) {
                                Button(store.copied ? "Enlace copiado":"Copiar enlace") {
                                    NSPasteboard.general.clearContents()
                                    store.copied=NSPasteboard.general.setString(address.absoluteString+"/",forType:.string)
                                }
                            } else { Text("Esperando a Tailscale…").foregroundStyle(.secondary) }
                        }
                    }
                }.card()
            }
            if !devices.contains(where: \.allowed) {
                Text("Todavía no hay dispositivos autorizados.").foregroundStyle(.secondary)
            } else {
                VStack(spacing:10) {
                    ForEach(devices.filter(\.allowed)){ d in item(d) }
                }.card()
            }
        }
    }
    func item(_ d:Device)->some View {
        HStack(spacing:12) {
            Image(systemName:d.os.lowercased()=="android" ? "iphone":"desktopcomputer").font(.title3).frame(width:26)
            VStack(alignment:.leading,spacing:3){
                Text(d.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(d.allowed ? (d.online ? "En VPN":"Sin conexión") : d.os+" · "+d.ip).foregroundStyle(.secondary)
            }.help(d.details)
            Spacer()
            Button(d.allowed ? "Retirar acceso":"Autorizar"){store.pending=d}
        }
    }
}
