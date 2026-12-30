import AppKit
import SwiftUI

@MainActor
private final class Workspace: ObservableObject {
    enum Section {case home, contacts, files, devices, sharing, permissions}
    @Published var section:Section = .home
    @Published var settings = false
    @Published var assistance = false
    @Published var direct:DirectRole?
    let quick=QuickSession(history:.shared,preferences:.standard)
    init() {
        let defaults=UserDefaults.standard
        quick.origin=defaults.string(forKey:"KiwyQuickOrigin") ?? QuickIdentity.defaultOrigin
        quick.name=defaults.string(forKey:"KiwyQuickName") ?? ComputerName.local
    }
    @Published var manual = false
    @Published var fromContacts = false
    @Published var remote: Directory?
    @Published private var browsingLocal = true
    @Published var address = ""
    @Published var invalid = false
    let local = Directory()
    var directory: Directory { section == .sharing || browsingLocal ? local : remote ?? local }

    func open(_ input: String) {
        if section != .devices {fromContacts=false}
        settings = false
        section = .devices
        guard let origin = PrivateAddress.parse(input) else { invalid = true; return }
        invalid = false
        address = ""
        manual = false
        browsingLocal = false
        if let remote, remote.origin == origin { remote.update(); return }
        remote?.cancel()
        let next = Directory(origin: origin)
        remote = next
        next.update(connectAfter:true)
    }
    func back() {
        // Browsing the local directory must not close a separate viewer window.
        remote?.cancelRequest()
        if remote?.hasViewer != true { remote = nil }
        browsingLocal = true
        invalid = false
    }
}

@MainActor
public final class KiwyHomeController: NSObject, NSWindowDelegate {
    private let model = Workspace()
    private let window = NSWindow(contentRect: NSRect(x:0, y:0, width:1000, height:690),
                                  styleMask:[.titled,.closable,.resizable,.miniaturizable],
                                  backing:.buffered, defer:false)
    private var polling: Task<Void,Never>?
    private var deferredOpen:Bool?
    private var unlockObserver:NSObjectProtocol?,sleepObserver:NSObjectProtocol?,wakeObserver:NSObjectProtocol?
    private var sleeping=false
    public init(permission: @escaping (String) -> Void, unlock: @escaping (Bool) throws -> Void) {
        super.init()
        window.title = "Kiwy Remote"
        model.quick.event={ [weak self] event in
            guard let self,event=="ring" || event=="automatic" else{return}
            if NSApp.isHidden {NSApp.unhideWithoutActivation()}
            if self.window.isMiniaturized {self.window.deminiaturize(nil)}
            self.window.orderFront(nil)
            if !NSApp.isActive {NSApp.requestUserAttention(.informationalRequest)}
        }
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: Home(model:model, quick:model.quick, permission:permission, unlock:unlock))
        window.setContentSize(NSSize(width:1000, height:690))
        window.contentMinSize = NSSize(width:825, height:525)
        window.center()
        window.setFrameAutosaveName("KiwyRemoteHomeV3")
        model.quick.mayRestore={ [weak self] in
            guard let self,!self.sleeping,self.polling != nil,self.model.direct==nil,!self.model.assistance else{return false}
            return PairControlSafety.unlocked(CGSessionCopyCurrentDictionary() as? [String:Any])
        }
        sleepObserver=NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.willSleepNotification,object:nil,queue:.main
        ){ [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleeping=true
                self?.model.quick.prepareForSleep()
            }
        }
        wakeObserver=NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.didWakeNotification,object:nil,queue:.main
        ){ [weak self] _ in
            Task { @MainActor in self?.sleeping=false;self?.model.quick.checkListener() }
        }
        unlockObserver=DistributedNotificationCenter.default().addObserver(
            forName:Notification.Name("com.apple.screenIsUnlocked"),object:nil,queue:.main
        ){ [weak self] _ in
            Task { @MainActor in
                guard let self,self.polling != nil else{return}
                if let foreground=self.deferredOpen {self.openCode(foreground:foreground)}
                else {self.model.quick.checkListener()}
            }
        }
    }
    deinit {
        if let sleepObserver {NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)}
        if let wakeObserver {NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)}
        if let unlockObserver {DistributedNotificationCenter.default().removeObserver(unlockObserver)}
    }
    private func openCode(foreground:Bool){
        let quick=model.quick
        deferredOpen=nil
        guard quick.stage == .idle,model.direct==nil,!model.assistance else{return}
        guard PairControlSafety.unlocked(CGSessionCopyCurrentDictionary() as? [String:Any]) else{
            deferredOpen=foreground
            quick.notice="El código estará disponible al desbloquear esta Mac."
            return
        }
        quick.notice=""
        quick.prepareNumber()
        if quick.background || (foreground && quick.foregroundVisible && quick.foregroundEnabled) {
            quick.enable()
        }
    }
    public func show(sharing: Bool? = nil, destination: URL? = nil, settings: Bool = false, activate: Bool = true) {
        if sharing != nil || settings { model.settings = settings }
        if let sharing { model.section = sharing ? .sharing : .home }
        if let destination { model.open(destination.absoluteString) }
        if polling == nil {
            model.quick.foregroundVisible=true
            openCode(foreground:activate && destination==nil && !settings)
            polling = Task { [local = model.local] in await local.poll() }
        }
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        if activate {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
        } else {
            window.orderBack(nil)
        }
    }
    #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
    public func smokeTest() async -> Bool {
        // Exercise the same SwiftUI tree without contacting a remote computer.
        window.makeKeyAndOrderFront(nil)
        defer {window.close()}
        let sections:[Workspace.Section] = [.home,.sharing,.permissions,.devices,.devices,.home,.contacts,.files,.home]
        for (step,section) in sections.enumerated() {
            model.section = section
            model.manual = step == 4
            model.settings = step == 5 || step == 8
            window.setContentSize(NSSize(width:step % 2 == 0 ? 825:1000,height:step % 2 == 0 ? 525:690))
            try? await Task.sleep(nanoseconds:80_000_000)
            window.contentView?.layoutSubtreeIfNeeded()
            guard window.isVisible,window.contentViewController is NSHostingController<Home>,
                  (window.contentView?.bounds.width ?? 0)>=825 else{return false}
        }
        return true
    }
    #endif
    public func networkAvailable(){model.quick.checkListener()}
    public func shutdown() {
        polling?.cancel()
        model.remote?.cancel()
        model.quick.stop()
    }
    public func windowDidMiniaturize(_ notification: Notification) {
        model.quick.foregroundVisible=false
        if !model.quick.background && model.quick.stage != .live && (model.quick.stage != .idle || model.quick.retrying) {
            model.quick.stop("Se pausaron las solicitudes al minimizar la ventana.")
        }
    }
    public func windowDidDeminiaturize(_ notification: Notification) {
        model.quick.foregroundVisible=true
    }
    public func windowWillClose(_ notification: Notification) {
        deferredOpen=nil
        polling?.cancel()
        polling = nil
        model.local.pairing = false
        model.settings = false
        model.assistance = false
        model.direct = nil
        model.quick.stop()
        Self.hideDockWhenIdle()
    }
    static func hideDockWhenIdle() {
        DispatchQueue.main.async {
            if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }) {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

private struct Home:View {
    @ObservedObject var model:Workspace
    @ObservedObject var quick:QuickSession
    let permission:(String)->Void
    let unlock:(Bool)throws->Void
    @FocusState private var focusLink:Bool
    private func go(_ section:Workspace.Section) {
        model.fromContacts = !model.settings && model.section == .contacts && [.devices,.sharing].contains(section)
        model.settings=false
        if model.section == .sharing && section != .sharing {model.local.pairing=false}
        model.section=section
    }
    private var session:Bool { quick.stage != .idle && quick.stage != .listening }
    private var settingsSelected:Bool {
        model.settings || (!model.fromContacts && [.devices,.sharing,.permissions].contains(model.section))
    }
    private func settings() {
        if model.section == .sharing {model.local.pairing=false}
        model.settings=true
    }
    private func pauseForAlternative(){
        if quick.stage == .listening || quick.retrying {quick.stop("Tu código está en pausa. Actívalo para volver a recibir solicitudes.")}
    }
    var body:some View {
        HStack(spacing:0) {
            sidebar
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    content
                }
                .frame(maxWidth:920,alignment:.leading)
                .padding(.horizontal,26).padding(.vertical,26)
                .frame(maxWidth:.infinity,alignment:.center)
            }
            .id(session ? "session-"+String(describing:quick.stage) : (model.settings ? "settings":String(describing:model.section)))
            .background(KiwyStyle.surface)
        }
        .frame(minWidth:825,minHeight:525)
        .tint(KiwyStyle.tint)
        .background(IncomingFileNotice(files:quick.direct.files,peer:{[weak quick] in
            guard let quick,let peer=quick.peer else{return "Conexión por código"}
            return quick.history.contact(quick.activeOrigin,peer.id)?.name ?? peer.name
        }))
        .sheet(item:$model.direct){role in DirectView(role:role,permission:permission)}
        .sheet(isPresented:$model.assistance){KiwyPairingView(permission:permission)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            Task {await model.local.refreshStatus()}
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)){_ in
            quick.foregroundVisible=false
            if !quick.background && quick.stage != .live && (quick.stage != .idle || quick.retrying) {quick.stop("Se pausaron las solicitudes al ocultar Kiwy.")}
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didUnhideNotification)){_ in
            quick.foregroundVisible=true
        }
        .onChange(of:quick.stage){ stage in
            if session {
                go(.home)
            }
            if !quick.number.isEmpty && !quick.activeOrigin.isEmpty {
                let defaults=UserDefaults.standard
                defaults.set(quick.name,forKey:"KiwyQuickName")
                defaults.set(quick.activeOrigin,forKey:"KiwyQuickOrigin")
                defaults.removeObject(forKey:"KiwyQuickLastNumber")
            }
            if let peer=quick.peer,stage == .ring || (stage == .live && quick.automatic) {
                let name=quick.history.contact(quick.activeOrigin,peer.id)?.name ?? peer.name
                let prefix=stage == .ring ? "Solicitud de " : "Conexión automática de "
                NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,userInfo:[
                    .announcement:prefix+name+", "+peer.id.map(String.init).joined(separator:" "),
                    .priority:NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
    }
    @ViewBuilder private var content:some View {
        if session || (!model.settings && model.section == .home) {
            QuickView(model:quick,history:quick.history,permission:permission,
                      contacts:{go(.contacts)},qr:{pauseForAlternative();model.direct = .create},settings:settings)
        } else if model.settings {
            PageHeading("Ajustes","Personaliza esta Mac y elige cómo conectarte.")
            QuickPreferences(model:quick,permissions:{go(.permissions)})
            alternatives
            Preferences(store:model.local,unlock:unlock)
        } else {
            switch model.section {
            case .contacts:
                TailscaleShortcuts(store:model.local,discover:{model.back();go(.devices)},share:{go(.sharing)})
                if quick.hideFixed {
                    Text("Tus equipos están ocultos. Vuelve a Inicio para mostrar tu ID y tus equipos.")
                    Button("Volver a Inicio"){go(.home)}
                } else {
                    QuickContacts(model:quick,history:quick.history,compact:false,showAll:{go(.home)})
                }
            case .files:
                PageHeading("Archivos","Dónde se guardan los archivos que recibes en esta Mac.")
                ReceiveFoldersView(embedded:true)
            case .permissions:
                backToSettings
                AccessGuide(store:model.local,permission:permission,folders:{go(.files)},settings:settings)
            case .devices,.sharing:
                if model.fromContacts {
                    Button {go(.contacts)} label:{Label("Equipos",systemImage:"chevron.left")}
                        .buttonStyle(.plain).foregroundStyle(KiwyStyle.tint)
                } else {backToSettings}
                if model.section == .devices && model.directory === model.local {connectHeader}
                DirectoryView(store:model.directory,sharing:model.section == .sharing,
                              open:model.open,back:model.back,permissions:{go(.permissions)},folders:{go(.files)})
                    .id(model.directory.origin)
            case .home: EmptyView()
            }
        }
    }
    private var backToSettings:some View {
        Button(action:settings){Label("Ajustes",systemImage:"chevron.left")}.buttonStyle(.plain).foregroundStyle(KiwyStyle.tint)
    }
    private var alternatives:some View {
        DisclosureGroup("Más formas de conectar") {
            VStack(alignment:.leading,spacing:12) {
                Guidance(text:"Para usar un código de Kiwy puedes omitir estas opciones.")
                HStack {
                    Button("Equipos de Tailscale"){model.back();go(.devices)}
                    Button("Compartir por Tailscale"){go(.sharing)}
                }
                Button("Asistencia con servidor…"){pauseForAlternative();model.assistance=true}
                if quick.stage == .listening {Guidance(text:"Al abrir la asistencia se pausarán las solicitudes por código.")}
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,10)
        }.card()
    }
    private var connectHeader:some View {
        VStack(alignment:.leading,spacing:15) {
            PageHeading("Equipos de Tailscale","Usa la misma red privada en ambos equipos.")
            HStack(spacing:12) {
                RoleIcon(symbol:"link")
                VStack(alignment:.leading,spacing:4) {
                    Text("Conectar con un enlace").font(.headline)
                    Guidance(text:"Cópialo en Compartir del otro equipo.")
                }
                Spacer()
                Button(model.manual ? "Cancelar":"Usar enlace") {
                    model.manual.toggle();model.invalid=false;model.address=""
                }.controlSize(.large)
            }
            if model.manual {
                HStack {
                    TextField("equipo.tu-red.ts.net",text:$model.address)
                        .accessibilityLabel("Enlace privado de Tailscale")
                        .focused($focusLink).onAppear {focusLink=true}
                        .onSubmit {model.open(model.address)}
                    Button("Conectar"){model.open(model.address)}
                        .buttonStyle(.borderedProminent)
                        .disabled(model.address.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.controlSize(.large)
                if model.invalid {Notice(message:"Usa el enlace HTTPS de Tailscale que termina en .ts.net. Para usar una invitación, ve a Ajustes → Más formas de conectar.")}
            }
        }
    }
    private var sidebar:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:9) {
                Image(nsImage:KiwyStyle.mark).renderingMode(.template).resizable().scaledToFit().foregroundStyle(KiwyStyle.tint).frame(width:43,height:43).accessibilityHidden(true)
                Text("Kiwy Remote").font(.system(size:18,weight:.bold,design:.rounded))
            }.padding(.vertical,13).padding(.horizontal,6)
            row(session ? "Conexión":"Inicio",session ? "rectangle.connected.to.line.below":"house",
                selected:session || (!model.settings && model.section == .home)){go(.home)}
            Group {
                row("Equipos","desktopcomputer",selected:!session && !model.settings && (model.section == .contacts || model.fromContacts)){go(.contacts)}
                row("Archivos","folder",selected:!session && !model.settings && model.section == .files){go(.files)}
            }.disabled(session).opacity(session ? 0.52:1)
            Spacer(minLength:8)
            if let count=model.local.status?.connections,count>0 {
                row("Tailscale (\(count))","dot.radiowaves.left.and.right"){go(.sharing)}.disabled(session)
            }
            row("Ajustes","gearshape",selected:!session && settingsSelected,action:settings)
                .disabled(session).opacity(session ? 0.52:1)
            Divider().padding(.vertical,10)
            SidebarStatus(model:quick).padding(.horizontal,9)
        }
        .frame(width:184,alignment:.leading)
        .padding(.horizontal,13).padding(.bottom,22)
        .foregroundStyle(.primary)
        .background(KiwyStyle.sidebar)
        .overlay(alignment:.trailing){Divider()}
    }
    private func row(_ title:String,_ icon:String,selected:Bool=false,action:@escaping()->Void)->some View {
        Button(action:action) {
            HStack(spacing:11) {
                Image(systemName:icon).font(.system(size:15,weight:.medium)).frame(width:20)
                Text(title).font(.system(size:13,weight:selected ? .semibold:.regular))
                Spacer(minLength:0)
            }
            .padding(.horizontal,11).frame(height:33)
            .foregroundStyle(selected ? KiwyStyle.tint:Color.primary)
            .background(selected ? KiwyStyle.tint.opacity(0.10):.clear,in:RoundedRectangle(cornerRadius:11))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected:[])
    }
}

private struct SidebarStatus:View {
    @ObservedObject var model:QuickSession
    private var status:String {
        switch model.stage {
        case .idle:
            if model.retrying {return "Reconectando…"}
            if model.codeOccupied {return "Código ocupado"}
            return model.background ? "Sin conexión":"Código inactivo"
        case .listening:return model.temporary ? "Disponible · Temporal":"Disponible"
        case .live:return "En sesión"
        case .ring:return "Solicitud entrante"
        default:return "Conectando…"
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            Text(model.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Label(status,systemImage:model.stage == .idle ? "circle":"circle.fill")
                .font(.callout).foregroundStyle(model.stage == .idle ? Color.secondary:KiwyStyle.tint)
        }.accessibilityElement(children:.combine)
    }
}
