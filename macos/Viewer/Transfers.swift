import AppKit
import WebRTC

struct IncomingFile:Decodable,Sendable{
    let type:String, name:String, token:String, size:Int64
    var valid:Bool {
        type=="clipboard-file" && UUID(uuidString:token) != nil && size>0 &&
        !name.isEmpty && name.count<=255 && name != "." && name != ".." &&
        !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
        name.rangeOfCharacter(from:.controlCharacters)==nil
    }
}

@MainActor final class Transfers:NSObject,RTCDataChannelDelegate {
    private let api:PrivateEndpoint
    private weak var window:NSWindow?
    private let menu=NSPopUpButton(frame:NSRect(x:0,y:0,width:142,height:27),pullsDown:true)
    private var offer:IncomingFile?
    private var work:Task<Void,Never>?
    init(_ api:PrivateEndpoint,_ window:NSWindow,receive:Bool=true){
        self.api=api;self.window=window
        super.init()
        menu.addItem(withTitle:"Pasar datos")
        func add(_ title:String,_ action:Selector){
            menu.addItem(withTitle:title)
            menu.lastItem?.target=self;menu.lastItem?.action=action
        }
        add("Enviar archivos…",#selector(upload))
        add("Enviar carpeta como ZIP…",#selector(folder))
        if receive{add("Recibir archivo copiado…",#selector(download))}
        menu.menu?.addItem(.separator())
        add("Enviar texto del portapapeles",#selector(sendText))
        add("Recibir texto del portapapeles",#selector(getText))
        let accessory=NSTitlebarAccessoryViewController()
        accessory.view=menu;accessory.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(accessory)
    }
    nonisolated func dataChannelDidChangeState(_ dataChannel:RTCDataChannel){}
    nonisolated func dataChannel(_ dataChannel:RTCDataChannel,didReceiveMessageWith buffer:RTCDataBuffer){
        guard !buffer.isBinary,buffer.data.count<=4096,
              let file=try? JSONDecoder().decode(IncomingFile.self,from:buffer.data),file.valid else{return}
        Task{@MainActor [weak self] in
            self?.offer=file;self?.menu.item(at:0)?.title="Pasar datos •"
        }
    }
    func cancel(){work?.cancel();offer=nil}
    private func alert(_ text:String){
        guard let window,window.isVisible else{return}
        let alert=NSAlert();alert.messageText=text;alert.beginSheetModal(for:window)
    }
    private func run(_ task:@escaping ()async throws->String){
        guard work==nil else{return}
        menu.isEnabled=false;menu.item(at:0)?.title="Transfiriendo…"
        work=Task{
            defer{self.work=nil;menu.isEnabled=true;menu.item(at:0)?.title=offer==nil ? "Pasar datos":"Pasar datos •"}
            do{let result=try await task();if !Task.isCancelled {alert(result)}}
            catch{if !Task.isCancelled {alert((error as? AlertMessage)?.errorDescription ?? "No se completó la transferencia. Comprueba el permiso y la conexión.")}}
        }
    }
    @objc private func sendText(){
        guard let text=NSPasteboard.general.string(forType:.string),!text.isEmpty else{return alert("Primero copia texto o un enlace en la Mac.")}
        run{[api] in let _:Empty=try await api.request("api/clipboard",["text":text]);return "Texto enviado. Ya puedes pegarlo en el otro equipo."}
    }
    @objc private func getText(){
        struct Reply:Decodable{let text:String}
        run{[api] in
            let value:Reply=try await api.request("api/clipboard")
            guard !value.text.isEmpty else{throw AlertMessage("El portapapeles remoto no contiene texto.")}
            try Task.checkCancellation()
            NSPasteboard.general.clearContents();NSPasteboard.general.setString(value.text,forType:.string)
            return "Texto copiado en la Mac."
        }
    }
    @objc private func upload(){choose(false)}
    @objc private func folder(){choose(true)}
    private func choose(_ folder:Bool){
        guard let window else{return}
        let panel=NSOpenPanel()
        panel.canChooseFiles = !folder;panel.canChooseDirectories=folder;panel.allowsMultipleSelection = !folder
        panel.prompt=folder ? "Enviar como ZIP":"Enviar"
        panel.beginSheetModal(for:window){[weak self] result in
            guard result == .OK,let self else{return}
            let files=panel.urls
            self.run{
                for file in files {
                    try Task.checkCancellation()
                    if folder {
                        let zip=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".zip")
                        defer{try? FileManager.default.removeItem(at:zip)}
                        try await Task.detached{
                            let tool=Process();tool.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
                            tool.arguments=["-c","-k","--norsrc","--keepParent",file.path,zip.path]
                            tool.standardError=FileHandle.nullDevice
                            try tool.run();tool.waitUntilExit()
                            guard tool.terminationStatus==0 else{throw AlertMessage("No se pudo crear el ZIP.")}
                        }.value
                        try Task.checkCancellation()
                        try await self.uploadFile(zip,name:file.lastPathComponent+".zip")
                    }else{try await self.uploadFile(file,name:file.lastPathComponent)}
                }
                return "Envío completado en Descargas del equipo remoto."
            }
        }
    }
    private func uploadFile(_ file:URL,name:String)async throws{
        let metadata=try file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard metadata.isRegularFile==true,let size=metadata.fileSize else{throw AlertMessage("Selecciona un archivo normal.")}
        var request=URLRequest(url:api.url.appendingPathComponent("api/files/upload"))
        request.httpMethod="POST";request.timeoutInterval=120
        request.setValue(api.url.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue(name.addingPercentEncoding(withAllowedCharacters:.alphanumerics),forHTTPHeaderField:"X-Filename")
        request.setValue("downloads",forHTTPHeaderField:"X-Destination")
        request.setValue(String(size),forHTTPHeaderField:"Content-Length")
        request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        let (data,response)=try await api.session.upload(for:request,fromFile:file)
        struct Saved:Decodable{let size:Int}
        guard (response as? HTTPURLResponse)?.statusCode==200,
              try JSONDecoder().decode(Saved.self,from:data).size==size else{throw AlertMessage("El equipo no confirmó la recepción completa.")}
    }
    @objc private func download(){
        Task{
            let fresh:IncomingFile?=try? await api.request("api/clipboard-file")
            guard let file=fresh ?? offer,file.valid else{return alert("Primero copia un archivo local en el Explorador o en Finder.")}
            save(file)
        }
    }
    private func save(_ file:IncomingFile){
        guard let window,window.isVisible else{return}
        let panel=NSSavePanel();panel.nameFieldStringValue=file.name
        panel.message="Guardar "+ByteCountFormatter.string(fromByteCount:file.size,countStyle:.file)
        panel.beginSheetModal(for:window){[weak self] response in
            guard response == .OK,let self,let destination=panel.url else{return}
            self.run{
                var parts=URLComponents(url:self.api.url.appendingPathComponent("api/files/download"),resolvingAgainstBaseURL:false)!
                parts.queryItems=[URLQueryItem(name:"token",value:file.token)]
                var request=URLRequest(url:parts.url!);request.timeoutInterval=120
                request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
                let (tmp,http)=try await self.api.session.download(for:request)
                defer{try? FileManager.default.removeItem(at:tmp)}
                guard (http as? HTTPURLResponse)?.statusCode==200,
                      try tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize==Int(file.size) else{throw AlertMessage("Archivo incompleto o vencido. Vuelve a copiarlo.")}
                try Task.checkCancellation()
                let fm=FileManager.default
                if fm.fileExists(atPath:destination.path){_ = try fm.replaceItemAt(destination,withItemAt:tmp)}
                else{try fm.moveItem(at:tmp,to:destination)}
                if self.offer?.token==file.token{self.offer=nil}
                return "Archivo guardado en la Mac."
            }
        }
    }
}
