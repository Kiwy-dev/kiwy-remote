import AppKit
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

enum Pairing {
    static func code(_ address:String)->NSImage? {
        guard let url=URL(string:address), url.scheme=="https",url.host?.hasSuffix(".ts.net")==true,
              url.port==7443,url.user==nil,url.password==nil,url.query==nil,url.fragment==nil,
              let host=url.host else{return nil}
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
struct LinkedDevices:View {
    @ObservedObject var store:Directory
    let info:Login
    var devices:[Device] { (info.devices ?? []).filter{$0.mine && !$0.host} }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text("Dispositivos vinculados").font(.title2.bold())
                Spacer()
                if let n=store.active { Text("Escritorios activos · \(n)").foregroundStyle(.secondary) }
                Button(store.pairing ? "Listo":"Vincular dispositivo"){store.pairing.toggle()}.buttonStyle(.borderedProminent)
            }
            if store.pairing {
                HStack(spacing:18){
                    if let qr=store.qr{
                        Image(nsImage:qr).interpolation(.none).resizable().frame(width:202,height:202)
                            .accessibilityLabel("QR privado de esta Mac")
                    }else {Text("Esperando HTTPS de Tailscale").frame(width:190)}
                    VStack(alignment:.leading,spacing:12){
                        Text("Agregar esta Mac").font(.headline)
                        Text("1. Activa Tailscale con tu cuenta en el otro equipo.")
                        Text("2. Autoriza su nombre e IP abajo.")
                        Text("3. En Kiwy Remote toca Agregar equipo → Escanear QR y confirma el enlace.")
                        Text("El código contiene solo la dirección privada. Puedes retirar el acceso en cualquier momento.").font(.caption).foregroundStyle(.secondary)
                    }.fixedSize(horizontal:false,vertical:true)
                }.padding(14).background(.quaternary,in:RoundedRectangle(cornerRadius:15))
                ForEach(devices.filter{!$0.allowed}){d in item(d)}
            }
            if !devices.contains(where:{$0.allowed}) {Text("Todavía no hay dispositivos autorizados.").foregroundStyle(.secondary)}
            ForEach(devices.filter{$0.allowed}){d in item(d)}
            Divider()
        }
    }
    func item(_ d:Device)->some View {
        HStack {
            Image(systemName:d.os.lowercased()=="android" ? "iphone":"desktopcomputer").font(.title2)
            VStack(alignment:.leading) {
                Text(d.name).font(.headline)
                Text(d.os+" · "+d.ip).foregroundStyle(.secondary)
            }
            Spacer()
            Text(d.online ? "En VPN":"Sin conexión").foregroundStyle(d.online ? Color.green:Color.secondary)
            Button(d.allowed ? "Retirar acceso":"Autorizar"){store.pending=d}
        }.padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:12))
    }
}
