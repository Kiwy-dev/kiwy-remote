import AppKit
import SwiftUI

@MainActor
private final class Workspace: ObservableObject {
    enum Section { case devices, sharing }
    @Published var section: Section = UserDefaults.standard.object(forKey:"KiwyLastShare") as? Bool == false ? .devices : .sharing {
        didSet {
            UserDefaults.standard.set(section == .sharing, forKey:"KiwyLastShare")
            local.pairing = false
            local.message = ""
        }
    }
    @Published var settings = false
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
    private let window = NSWindow(contentRect: NSRect(x:0, y:0, width:750, height:550),
                                  styleMask:[.titled,.closable,.resizable,.miniaturizable],
                                  backing:.buffered, defer:false)
    private var polling: Task<Void,Never>?
    public init(permission: @escaping (String) -> Void, unlock: @escaping (Bool) throws -> Void) {
        super.init()
        window.title = "Kiwy Remote"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: Home(model:model, permission:permission, unlock:unlock))
        window.setContentSize(NSSize(width:750, height:550))
        window.contentMinSize = NSSize(width:650, height:460)
        window.center()
        window.setFrameAutosaveName("KiwyRemoteHomeV2")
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
    public func shutdown() {
        polling?.cancel()
        model.remote?.cancel()
    }
    public func windowWillClose(_ notification: Notification) {
        polling?.cancel()
        polling = nil
        model.local.pairing = false
        model.settings = false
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

private struct Home: View {
    @ObservedObject var model: Workspace
    let permission: (String) -> Void
    let unlock: (Bool) throws -> Void

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:34,height:34)
                Text("Kiwy Remote").font(.title3.bold())
                Spacer()
                if model.settings {
                    Button("Volver") { model.settings=false }
                } else {
                    Picker("Sección",selection:$model.section) {
                        Text("Conectarme").tag(Workspace.Section.devices)
                        Text("Compartir esta Mac").tag(Workspace.Section.sharing)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:295).controlSize(.large)
                    Button { model.settings=true } label: {
                        Image(systemName:"gearshape").font(.title3).frame(width:30,height:30)
                    }.buttonStyle(.plain).accessibilityLabel("Ajustes").help("Ajustes")
                }
            }.padding(.horizontal,22).padding(.vertical,14)
            Divider()
            ScrollView {
                VStack(alignment:.leading, spacing:17) {
                    if model.settings {
                        Preferences(store:model.local,unlock:unlock)
                    } else {
                        if model.section == .devices && model.remote == nil {
                            HStack {
                                Text("Mis equipos").font(.title.bold())
                                Spacer()
                                Button(model.manual ? "Cancelar" : "Usar enlace") {
                                    model.manual.toggle()
                                    model.invalid=false
                                    model.address=""
                                }
                            }
                            if model.manual {
                                HStack {
                                    TextField("Pega el enlace privado del otro equipo",text:$model.address)
                                        .textFieldStyle(.roundedBorder).onSubmit { model.open(model.address) }
                                    Button("Conectar") { model.open(model.address) }
                                        .disabled(model.address.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                                }.controlSize(.large)
                                if model.invalid { Text("Copia el enlace en el equipo que quieres controlar y pégalo aquí.").foregroundStyle(.orange) }
                            }
                        }
                        DirectoryView(store:model.directory, sharing:model.section == .sharing,
                                      open:model.open,back:model.back,permission:permission)
                            .id(model.directory.origin)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(24)
            }
        }.frame(minWidth:650,minHeight:460).tint(Color(red:0.02,green:0.51,blue:0.46))
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.local.refreshStatus() }
        }
    }
}

extension View {
    func card() -> some View {
        self.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(.primary.opacity(0.08)))
    }
}
