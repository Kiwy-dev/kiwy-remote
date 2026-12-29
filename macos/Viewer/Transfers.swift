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

@MainActor final class Transfers:NSObject {
    private let api:PrivateEndpoint
    private weak var window:NSWindow?
    private let deviceID:String?
    private var saved:URL?
    let menu=NSPopUpButton(frame:NSRect(x:0,y:0,width:142,height:27),pullsDown:true)
    private var remaining:[URL]=[]
    private var compress=false
    private var archive:Process?
    private var retryItem:NSMenuItem?
    private var cancelItem:NSMenuItem?
    private var work:Task<Void,Never>?
    init(_ api:PrivateEndpoint,_ window:NSWindow,receive:Bool=true){
        self.api=api;self.window=window;self.deviceID=api.fileDeviceID
        super.init()
        menu.addItem(withTitle:"Archivos")
        func add(_ title:String,_ action:Selector){
            menu.addItem(withTitle:title)
            menu.lastItem?.target=self;menu.lastItem?.action=action
        }
        add("Enviar archivos…",#selector(upload))
        add("Enviar carpeta como ZIP…",#selector(folder))
        if receive {
            add("Recibir archivo copiado…",#selector(download))
            add("Abrir carpeta en esta Mac",#selector(openFolder))
            add("Cambiar carpeta para este equipo…",#selector(selectFolder))
        }
        menu.menu?.addItem(.separator())
        add("Enviar texto del portapapeles",#selector(sendText))
        add("Recibir texto del portapapeles",#selector(getText))
        menu.menu?.addItem(.separator())
        add("Reintentar pendientes…",#selector(retry))
        retryItem=menu.lastItem
        retryItem?.isHidden=true
        add("Cancelar transferencia",#selector(cancelTransfer))
        cancelItem=menu.lastItem
        cancelItem?.isHidden=true
        menu.menu?.autoenablesItems=false
        menu.setAccessibilityLabel("Archivos")
    }
    @objc private func cancelTransfer() {cancel()}
    func cancel(){
        work?.cancel()
        if let archive,archive.isRunning {archive.terminate()}
    }
    private func progress(_ message:String){
        menu.item(at:0)?.title=message
        menu.setAccessibilityValue(message)
        menu.toolTip=message
    }
    @objc private func retry() {
        guard !remaining.isEmpty,let window else{return}
        let confirm=NSAlert()
        confirm.messageText="Reintentar \(remaining.count) archivos pendientes"
        confirm.informativeText="Si la conexión se cortó justo al confirmar un archivo, revisa primero la carpeta de recepción del otro equipo para evitar duplicados."
        confirm.addButton(withTitle:"Reintentar")
        confirm.addButton(withTitle:"Cancelar")
        confirm.beginSheetModal(for:window){[weak self] result in
            if result == .alertFirstButtonReturn {self?.sendPending()}
        }
    }
    private func alert(_ text:String){
        guard let window,window.isVisible else{return}
        let alert=NSAlert();alert.messageText=text
        if let saved {
            self.saved=nil
            alert.informativeText=saved.path
            alert.addButton(withTitle:"Mostrar en Finder")
            alert.addButton(withTitle:"Listo")
            alert.beginSheetModal(for:window){choice in
                if choice == .alertFirstButtonReturn {NSWorkspace.shared.activateFileViewerSelecting([saved])}
            }
        } else {alert.beginSheetModal(for:window)}
    }
    @objc private func openFolder(){
        do {
            let folder=try ReceiveFolders.standard.resolve(deviceID)
            if !NSWorkspace.shared.open(folder){throw ReceiveFolders.Issue.unavailable}
        } catch {alert(error.localizedDescription)}
    }
    @objc private func selectFolder(){
        guard let window,let deviceID else{return}
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true
        panel.message="En esta Mac, elige la carpeta para los archivos que recibas de este equipo."
        panel.prompt="Usar esta carpeta"
        panel.beginSheetModal(for:window){[weak self] choice in
            guard choice == .OK,let url=panel.url else{return}
            do {
                try ReceiveFolders.standard.choose(url,for:deviceID)
                self?.alert("Nueva carpeta en esta Mac\n"+url.path)
            }catch {self?.alert(error.localizedDescription)}
        }
    }
    private func run(_ task:@escaping ()async throws->String){
        guard work==nil else{return}
        saved=nil
        for item in menu.itemArray.dropFirst() {item.isEnabled=(item===cancelItem)}
        cancelItem?.isHidden=false
        progress("Transfiriendo…")
        work=Task{
            defer {
                self.work=nil
                for item in menu.itemArray {item.isEnabled=true}
                cancelItem?.isHidden=true
                retryItem?.isHidden=remaining.isEmpty
                progress(remaining.isEmpty ? "Archivos":"Pendientes: \(remaining.count)")
            }
            do{let result=try await task();if !Task.isCancelled {alert(result)}}
            catch {
                if !Task.isCancelled {
                    let reason=(error as? AlertMessage)?.errorDescription ?? "No se completó la transferencia. Comprueba el permiso y la conexión."
                    alert(reason + (remaining.first.map { " Pendiente: " + $0.lastPathComponent } ?? ""))
                }
            }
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
            self.remaining=panel.urls
            self.compress=folder
            self.sendPending()
        }
    }
    private func sendPending() {
        run {
            let total=self.remaining.count
            while let file=self.remaining.first {
                try Task.checkCancellation()
                self.progress("\(total-self.remaining.count+1)/\(total) · "+file.lastPathComponent)
                if self.compress {
                    let zip=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".zip")
                    defer{try? FileManager.default.removeItem(at:zip);self.archive=nil}
                    let tool=Process()
                    tool.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
                    tool.arguments=["-c","-k","--norsrc","--keepParent",file.path,zip.path]
                    tool.standardError=FileHandle.nullDevice
                    self.archive=tool
                    try tool.run()
                    await Task.detached {tool.waitUntilExit()}.value
                    try Task.checkCancellation()
                    guard tool.terminationStatus==0 else{throw AlertMessage("No se pudo crear el ZIP.")}
                    try await self.uploadFile(zip,name:file.lastPathComponent+".zip")
                } else {try await self.uploadFile(file,name:file.lastPathComponent)}
                self.remaining.removeFirst()
            }
            return "Envío completado. En el equipo receptor abre la sección de archivos de Kiwy para localizarlo."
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
            guard let file=fresh,file.valid else{return alert("En el otro equipo, copia un archivo en Finder (⌘C) o el Explorador (Ctrl+C). Luego vuelve a elegir Recibir archivo copiado.")}
            save(file)
        }
    }
    private func save(_ file:IncomingFile){
        guard let window,window.isVisible else{return}
        let panel=NSSavePanel();panel.nameFieldStringValue=file.name
        do{panel.directoryURL=try ReceiveFolders.standard.resolve(deviceID)}
        catch{alert(error.localizedDescription);return}
        panel.message="Recibir en esta Mac · "+ByteCountFormatter.string(fromByteCount:file.size,countStyle:.file)+" · Puedes cambiar la carpeta solo para este archivo."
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
                self.saved=destination
                return "Archivo guardado en esta Mac."
            }
        }
    }
}
