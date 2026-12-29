import AppKit
import SwiftUI

@MainActor
private final class Workspace: ObservableObject {
    enum Section {case home, devices, sharing, permissions}
    @Published var section:Section = .home
    @Published var folders=false
    @Published var settings = false
    @Published var assistance = false
    @Published var direct:DirectRole?
    @Published var quick=false
    @Published var manual = false
    @Published var remote: Directory?
    @Published var address = ""
    @Published var invalid = false
    let local = Directory()
    var directory: Directory { section == .sharing ? local : remote ?? local }

    func open(_ input: String) {
        settings = false
        section = .devices
        guard let origin = PrivateAddress.parse(input) else { invalid = true; return }
        invalid = false
        address = ""
        manual = false
        if let remote, remote.origin == origin { remote.update(); return }
        remote?.cancel()
        let next = Directory(origin: origin)
        remote = next
        next.update(connectAfter:true)
    }
    func back() {
        remote?.cancel()
        remote = nil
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
    public init(permission: @escaping (String) -> Void, unlock: @escaping (Bool) throws -> Void) {
        super.init()
        window.title = "Kiwy Remote"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: Home(model:model, permission:permission, unlock:unlock))
        window.setContentSize(NSSize(width:1000, height:690))
        window.contentMinSize = NSSize(width:825, height:525)
        window.center()
        window.setFrameAutosaveName("KiwyRemoteHomeV3")
    }
    public func show(sharing: Bool? = nil, destination: URL? = nil, settings: Bool = false, activate: Bool = true) {
        if sharing != nil || settings { model.settings = settings }
        if let sharing { model.section = sharing ? .sharing : .devices }
        if let destination { model.open(destination.absoluteString) }
        if polling == nil {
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
        let sections:[Workspace.Section] = [.home,.sharing,.permissions,.devices,.devices,.home]
        for (step,section) in sections.enumerated() {
            model.section = section
            model.manual = step == 4
            model.settings = step == 5
            window.setContentSize(NSSize(width:step % 2 == 0 ? 825:1000,height:step % 2 == 0 ? 525:690))
            try? await Task.sleep(nanoseconds:80_000_000)
            window.contentView?.layoutSubtreeIfNeeded()
            guard window.isVisible,window.contentViewController is NSHostingController<Home>,
                  (window.contentView?.bounds.width ?? 0)>=825 else{return false}
        }
        return true
    }
    #endif
    public func shutdown() {
        polling?.cancel()
        model.remote?.cancel()
    }
    public func windowWillClose(_ notification: Notification) {
        polling?.cancel()
        polling = nil
        model.local.pairing = false
        model.settings = false
        model.assistance = false
        model.direct = nil
        model.quick = false
        model.folders = false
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
    let permission:(String)->Void
    let unlock:(Bool)throws->Void
    @FocusState private var focusLink:Bool
    private func go(_ section:Workspace.Section) {
        model.settings=false
        if model.section == .sharing && section != .sharing {model.local.pairing=false}
        model.section=section
    }
    var body:some View {
        HStack(spacing:0) {
            sidebar
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if model.settings {
                        Preferences(store:model.local,unlock:unlock)
                    } else {
                        switch model.section {
                        case .home:
                            Overview(store:model.local,go:go,direct:{model.direct=$0},quick:{model.quick=true})
                        case .permissions:
                            AccessGuide(store:model.local,permission:permission,folders:{model.folders=true},
                                        settings:{model.settings=true})
                        case .devices,.sharing:
                            if model.section == .devices && model.remote == nil { connectHeader }
                            DirectoryView(store:model.directory,sharing:model.section == .sharing,
                                          open:model.open,back:model.back,
                                          permissions:{go(.permissions)},folders:{model.folders=true})
                                .id(model.directory.origin)
                        }
                    }
                }
                .frame(maxWidth:920,alignment:.leading)
                .padding(.horizontal,28).padding(.vertical,27)
                .frame(maxWidth:.infinity,alignment:.center)
            }
            .id(model.settings ? "settings":String(describing:model.section))
            .background(KiwyStyle.surface)
        }
        .frame(minWidth:825,minHeight:525)
        .tint(KiwyStyle.tint)
        .sheet(isPresented:$model.quick){QuickView(permission:permission)}
        .sheet(item:$model.direct){role in DirectView(role:role,permission:permission)}
        .sheet(isPresented:$model.assistance){KiwyPairingView(permission:permission)}
        .sheet(isPresented:$model.folders){ReceiveFoldersView()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            Task {await model.local.refreshStatus()}
        }
    }
    private var connectHeader:some View {
        VStack(alignment:.leading,spacing:15) {
            PageHeading("Mis equipos","Abre una computadora desde esta Mac. Para usar la red privada, inicia Tailscale en ambos equipos.")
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
                if model.invalid {Notice(message:"Usa el enlace HTTPS de Tailscale que termina en .ts.net. Si tienes un código de un solo uso, abre Con servidor.")}
            }
        }
    }
    private var sidebar:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:9) {
                Image(nsImage:KiwyStyle.mark).renderingMode(.template).resizable().scaledToFit().foregroundStyle(KiwyStyle.tint).frame(width:43,height:43).accessibilityHidden(true)
                Text("Kiwy Remote").font(.system(size:18,weight:.bold,design:.rounded))
            }.padding(.vertical,13).padding(.horizontal,6)
            row("Inicio","house",selected:!model.settings && model.section == .home){go(.home)}
            row("Por código","number"){model.quick=true}
            row("Directo por QR","qrcode"){model.direct = .create}
            row("Mis equipos","desktopcomputer",selected:!model.settings && model.section == .devices){go(.devices)}
            row("Compartir esta Mac","rectangle.on.rectangle",selected:!model.settings && model.section == .sharing){go(.sharing)}
            row("Con servidor","person.2.wave.2"){model.assistance=true}
            Divider().padding(.vertical,11)
            row("Permisos","hand.raised",selected:!model.settings && model.section == .permissions){go(.permissions)}
            row("Archivos recibidos","folder"){model.folders=true}
            Spacer(minLength:8)
            row("Ajustes","gearshape",selected:model.settings){model.settings=true}
            Divider().padding(.vertical,10)
            SidebarStatus(store:model.local).padding(.horizontal,9)
        }
        .frame(width:196,alignment:.leading)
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
    @ObservedObject var store:Directory
    var body:some View {
        let online = store.status?.url.flatMap(PrivateAddress.parse) != nil
        VStack(alignment:.leading,spacing:5) {
            Text(ComputerName.local).font(.headline).lineLimit(1).truncationMode(.middle)
            Label(store.status==nil ? "Comprobando red…" : (online ? "Tailscale conectado":"Sin red de Tailscale"),systemImage:online ? "checkmark.circle.fill":"network.slash")
                .font(.callout).foregroundStyle(online ? KiwyStyle.tint:Color.secondary)
        }
        .accessibilityElement(children:.combine)
    }
}

private struct Overview:View {
    @ObservedObject var store:Directory
    let go:(Workspace.Section)->Void
    let direct:(DirectRole)->Void
    let quick:()->Void
    var body:some View {
        PageHeading("Conecta tus equipos","Comparte la pantalla o envía archivos entre dos equipos.")
        HStack(alignment:.top,spacing:16) {
            Image(systemName:"number").font(.system(size:32)).foregroundStyle(KiwyStyle.onDark).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:10) {
                Text("Conexión por código").font(.system(size:20,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                Text("Usa un número de 12 dígitos con tu servidor de Kiwy. Tú decides qué equipos son de confianza. Sin servidor, elige Directo por QR.")
                    .fixedSize(horizontal:false,vertical:true).lineSpacing(2)
                HStack(spacing:12) {
                    Button("Por código y guardados",action:quick).buttonStyle(.plain).font(.headline)
                        .padding(.horizontal,16).frame(height:36).foregroundStyle(.black)
                        .background(KiwyStyle.onDark,in:RoundedRectangle(cornerRadius:10))
                    Button("Directo por QR"){direct(.create)}.buttonStyle(.plain).font(.headline)
                        .padding(.horizontal,13).frame(height:36)
                        .overlay(RoundedRectangle(cornerRadius:10).stroke(.white.opacity(0.6)))
                }.padding(.top,4)
            }
        }.padding(20).frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(.white)
            .background(KiwyStyle.ink,in:RoundedRectangle(cornerRadius:16))
        SectionCaption("Red privada de Tailscale")
        HStack(alignment:.top,spacing:14) {
            action("desktopcomputer","Controlar otro equipo","Abre el escritorio de una Mac o PC y usa tu teclado y mouse.","Mis equipos"){go(.devices)}
            action("rectangle.on.rectangle","Compartir esta Mac","Autoriza a uno de tus equipos para ver y controlar esta Mac.","Preparar acceso"){go(.sharing)}
        }
        if let status=store.status {
            HStack(spacing:12) {
                RoleIcon(symbol:"hand.raised")
                VStack(alignment:.leading,spacing:4) {
                    Text("Permisos de esta Mac").font(.headline)
                    Text([status.screenRecording ? "Pantalla permitida":"Pantalla pendiente",status.accessibility ? "Control permitido":"Control pendiente"].joined(separator:"  ·  "))
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Button("Revisar"){go(.permissions)}.accessibilityLabel("Revisar permisos de esta Mac")
            }.card()
            if status.connections>0 {
                Button("Ver conexiones activas (\(status.connections))"){go(.sharing)}
            }
        }
    }
    private func action(_ icon:String,_ title:String,_ description:String,_ action:String,_ perform:@escaping()->Void)->some View {
        VStack(alignment:.leading,spacing:13) {
            RoleIcon(symbol:icon)
            SectionCaption(title)
            Guidance(text:description).frame(minHeight:52,alignment:.topLeading)
            Button(action:perform) {
                HStack {Text(action);Spacer();Image(systemName:"arrow.right")}
                    .padding(.horizontal,5)
            }.buttonStyle(KiwyAction())
        }.card()
    }
}
