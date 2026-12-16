import AppKit

@_silgen_name("kiwy_start") private func beginWindows(_ ip:UnsafePointer<CChar>,_ fingerprint:UnsafePointer<CChar>,_ user:UnsafePointer<CChar>,_ secret:UnsafePointer<CChar>)->Int32
@_silgen_name("kiwy_stop") private func stopWindows(_ id:Int32)
@_silgen_name("kiwy_frame") private func windowsFrame(_ id:Int32,_ pixels:UnsafeMutablePointer<UInt8>,_ capacity:Int)->Int32
@_silgen_name("kiwy_send") private func windowsEvent(_ id:Int32,_ type:Int32,_ x:Int32,_ y:Int32)

extension Directory {
    func enterWindows(_ device:Device){
        guard origin != PrivateEndpoint.local,device.host,device.os.lowercased()=="windows" else{return}
        run{
            let login:Login=try await self.endpoint.request("kiwy/me")
            try Task.checkCancellation()
            guard login.authenticated,let pc=login.devices?.first(where:{$0.host && $0.id==device.id}),
                  let pin=login.windowsCertificate,pin.range(of:"^[A-F0-9]{64}$",options:.regularExpression) != nil
            else{throw AlertMessage("Actualiza Kiwy en Windows, revisa Escritorio remoto y la autenticación de nivel de red y vuelve a compartir.")}
            let prompt=NSAlert()
            prompt.messageText="Entrar a Windows"
            prompt.informativeText="\(self.origin.host ?? pc.name)\nCódigo de la PC   \(pin.prefix(12))\n\nConfirma el código en Ajustes de Kiwy en la PC. Entrar puede bloquear su pantalla local."
            let fields=NSView(frame:NSRect(x:0,y:0,width:326,height:70))
            let user=NSTextField(frame:NSRect(x:0,y:37,width:326,height:28))
            user.placeholderString="Usuario de Windows"
            let secret=NSSecureTextField(frame:NSRect(x:0,y:2,width:326,height:28))
            secret.placeholderString="Contraseña de Windows, no el PIN"
            fields.addSubview(user);fields.addSubview(secret);user.nextKeyView=secret
            prompt.accessoryView=fields;prompt.window.initialFirstResponder=user
            prompt.addButton(withTitle:"Entrar");prompt.addButton(withTitle:"Cancelar")
            defer{secret.stringValue=""}
            guard prompt.runModal() == .alertFirstButtonReturn else{return}
            try Task.checkCancellation()
            guard !user.stringValue.isEmpty,!secret.stringValue.isEmpty else{throw AlertMessage("Escribe tu usuario y la contraseña de Windows.")}
            self.closeDesktop()
            let token=beginWindows(pc.ip,pin,user.stringValue,secret.stringValue)
            guard token>0 else{throw AlertMessage("Revisa la IP privada y comprueba que no haya otra sesión abierta.")}
            let session=WindowsDesktop(token,pc.name,api:self.endpoint)
            self.windowsDesktop=session
            session.finished={ [weak owner=self] reason in owner?.message=reason;owner?.windowsDesktop=nil }
        }
    }
}

@MainActor final class WindowsDesktop:NSObject,NSWindowDelegate{
    private let window:NSWindow
    private let canvas:WindowsCanvas
    private var timer:Timer?
    private var transfers:Transfers?
    private var closed=false
    var finished:((String)->Void)?
    private let title:String
    init(_ token:Int32,_ title:String,api:PrivateEndpoint){
        self.title=title
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1040,height:585),
            styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        canvas=WindowsCanvas(token)
        super.init()
        window.title="Conectando a "+title+"…"
        window.isReleasedWhenClosed=false;window.delegate=self;window.acceptsMouseMovedEvents=true
        window.contentView=canvas
        let secure=NSButton(title:"Seguridad",target:self,action:#selector(security))
        secure.frame=NSRect(x:0,y:0,width:104,height:26)
        let item=NSTitlebarAccessoryViewController();item.view=secure;item.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(item)
        transfers=Transfers(api,window)
        window.center();window.makeKeyAndOrderFront(nil);window.makeFirstResponder(canvas)
        timer=Timer.scheduledTimer(withTimeInterval:1.0/30,repeats:true){[weak self] _ in
            Task{@MainActor in self?.refresh()}
        }
    }
    @objc private func security(){
        for k:Int32 in [29,56,0xe053]{windowsEvent(canvas.id,5,k,0)}
        for k:Int32 in [0xe053,56,29]{windowsEvent(canvas.id,6,k,0)}
    }
    private var reason=""
    private func refresh(){
        guard !closed else{return}
        let code=canvas.update()
        if code>0 && window.title != title{window.title=title}
        if code<0{
            switch code {
            case -1: reason="Comprueba Escritorio remoto, la autenticación de nivel de red y Tailscale."
            case -2: reason="No se pudo verificar el certificado de la PC. Revisa los ajustes y vuelve a compartir."
            case -3: reason="Windows no completó el inicio de sesión. Comprueba tu cuenta y permisos."
            default: reason="La sesión de Windows terminó."
            }
            window.close()
        }
    }
    func close(){if !closed{window.close()}}
    func windowWillClose(_ notification:Notification){
        closed=true;timer?.invalidate();timer=nil;stopWindows(canvas.id)
        transfers?.cancel();finished?(reason)
    }
}

private final class WindowsCanvas:NSView{
    let id:Int32
    private var pixels=[UInt8](repeating:0,count:2560*1600*4)
    private var image:CGImage?
    private var mods=NSEvent.ModifierFlags()
    init(_ id:Int32){self.id=id;super.init(frame:NSRect(x:0,y:0,width:1040,height:585))}
    required init?(coder:NSCoder){nil}
    override var acceptsFirstResponder:Bool{true}
    func update()->Int32{
        let count=pixels.count
        let size=windowsFrame(id,&pixels,count)
        guard size>0 else{return size}
        let w=Int(size>>16),h=Int(size&65535)
        guard w*h*4<=count,let provider=CGDataProvider(data:Data(pixels.prefix(w*h*4)) as CFData) else{return -4}
        image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
        needsDisplay=true;return size
    }
    private var viewport:CGRect{
        guard let image else{return .zero}
        let w=CGFloat(image.width),h=CGFloat(image.height)
        let scale=min(bounds.width/w,bounds.height/h)
        return CGRect(x:bounds.midX-w*scale/2,y:bounds.midY-h*scale/2,width:w*scale,height:h*scale)
    }
    override func draw(_ dirtyRect:NSRect){
        NSColor.black.setFill();bounds.fill()
        if let image{NSGraphicsContext.current?.cgContext.draw(image,in:viewport)}
    }
    private func pointer(_ event:NSEvent,_ action:Int32){
        let v=viewport,p=convert(event.locationInWindow,from:nil)
        guard !v.isEmpty && (v.contains(p) || action==3) else{return}
        func unit(_ v:CGFloat)->Int32{Int32(max(0,min(1,v))*65535)}
        windowsEvent(id,1,unit((p.x-v.minX)/v.width),unit(1-(p.y-v.minY)/v.height))
        if action>1{windowsEvent(id,action,event.buttonNumber==1 ? 2:0,0)}
    }
    override func mouseMoved(with e:NSEvent){pointer(e,1)}
    override func mouseDragged(with e:NSEvent){pointer(e,1)}
    override func mouseDown(with e:NSEvent){pointer(e,2)}
    override func mouseUp(with e:NSEvent){pointer(e,3)}
    override func rightMouseDown(with e:NSEvent){pointer(e,2)}
    override func rightMouseUp(with e:NSEvent){pointer(e,3)}
    override func scrollWheel(with e:NSEvent){windowsEvent(id,4,Int32(e.scrollingDeltaY*(e.hasPreciseScrollingDeltas ? 3:120)),0)}
    override func flagsChanged(with event:NSEvent){
        let next=event.modifierFlags
        let mapping:[(NSEvent.ModifierFlags,Int32)]=[(.control,29),(.shift,42),(.option,56)]
        for (flag,code) in mapping where next.contains(flag) != mods.contains(flag){windowsEvent(id,next.contains(flag) ? 5:6,code,0)}
        mods=next
    }
    override func keyDown(with e:NSEvent){
        let special:[UInt16:Int32]=[36:28,48:15,51:14,53:1,117:0xe053,123:0xe04b,124:0xe04d,125:0xe050,126:0xe048]
        if let code=special[e.keyCode]{windowsEvent(id,5,code,0);windowsEvent(id,6,code,0);return}
        if mods.contains(.control),let letter=e.charactersIgnoringModifiers?.lowercased().first,
           let i=Array("qwertyuiopasdfghjklzxcvbnm").firstIndex(of:letter){
            let scan=Int32(i<10 ? i+16 : (i<19 ? i+20:i+25))
            windowsEvent(id,5,scan,0);windowsEvent(id,6,scan,0);return
        }
        for c in (e.characters ?? "").unicodeScalars{windowsEvent(id,7,Int32(c.value),0)}
    }
}
