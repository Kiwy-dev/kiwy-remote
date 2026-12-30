import AppKit
import KiwyViewer
import Carbon
import Network
import ServiceManagement

@main
@MainActor
enum TailRemoteApp {
    static func main() {
        if TailRemoteCLI.shouldHandle(CommandLine.arguments) {
            TailRemoteCLI.run(CommandLine.arguments)
        }
        if CommandLine.arguments.count == 1 {
            TailRemoteCLI.activateExistingIfRunning()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let host = HostController()
    private let updater: AppUpdater
    var statusItem: NSStatusItem!

    init(updater: AppUpdater? = nil) {
        self.updater = updater ?? .shared
        super.init()
    }
    private var server: HostHTTPServer!
    private var startupError: String?
    private var peers: [DesktopPeer] = []
    var mainWindow: MainWindowController?
    private var home: KiwyHomeController?
    private func showHome(sharing: Bool? = nil, destination: URL? = nil, settings: Bool = false, activate: Bool = true) {
        if startupError != nil { showStartupFailure(); return }
        if home == nil {
            home = KiwyHomeController(permission: { _ = PlatformPermissions.request($0) },
                                      unlock: { try PrivilegedDaemonService.setEnabled($0) })
        }
        home?.show(sharing: sharing, destination: destination, settings: settings, activate: activate)
    }
    private var recent: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "RecentDesktopNames") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "RecentDesktopNames") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
        let uiTestMode = UITestHarness.isEnabled(CommandLine.arguments)
        #else
        let uiTestMode = false
        #endif
        if !uiTestMode {
            // Attended assistance can only use the normal, unlocked desktop.
            KiwyPairInput.make = { display in
                let session = PlatformInputSession(display: display)
                return KiwyPairInput(receive: { session.handleDirect($0) }, release: { session.releaseHeld() })
            }
        }
        let appMenu = NSMenu()
        let root = NSMenuItem()
        appMenu.addItem(root)
        let actions = NSMenu(title: "Kiwy Remote")
        root.submenu = actions
        actions.addItem(withTitle: "Conectarme", action: #selector(openDirectory), keyEquivalent: "e").target = self
        actions.addItem(withTitle: "Compartir por Tailscale", action: #selector(openSharing), keyEquivalent: "2").target = self
        actions.addItem(withTitle: "Ajustes…", action: #selector(openMainWindow), keyEquivalent: ",").target = self
        actions.addItem(withTitle: "Buscar actualizaciones…", action: #selector(checkKiwyUpdates), keyEquivalent: "").target = self
        actions.addItem(withTitle: "Cerrar ventana", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        actions.addItem(.separator())
        actions.addItem(withTitle: "Salir de Kiwy Remote", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        let edit = NSMenu(title: "Edición")
        appMenu.addItem(withTitle: "Edición", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = appMenu
        let headlessLaunch = CommandLine.arguments.contains("--headless")
        let loginLaunch = headlessLaunch || NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == AEKeyword(keyAELaunchedAsLogInItem)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.makeStatusBarIcon()
        statusItem.button?.toolTip = "Kiwy Remote"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Launch at login is opt-in for this private build.
        let resources = Bundle.main.resourceURL!.appendingPathComponent("Web")
        server = HostHTTPServer(
            webRoot: resources,
            port: uiTestMode ? 0 : TSAccess.localPort,
            handler: { [host] request in
                await host.handle(request)
            },
            createUpload: { [host] filename, destination, relativePath, transferId, isDirectory, destinationPath, authenticatedDevice in
                try await MainActor.run {
                    try host.transfer.createUploadFileWithLease(
                        filename: filename,
                        destination: destination,
                        relativePath: relativePath,
                        transferId: transferId,
                        isDirectory: isDirectory,
                        destinationPath: destinationPath,
                        baseDirectoryOverride: try ReceiveFolders.uploadDirectory(for: authenticatedDevice, destination: destination)
                    )
                }
            },
            downloadLookup: { [host] token in
                await MainActor.run {
                    guard let entry = host.transfer.download(for: token) else { return nil }
                    return (entry.url, entry.name)
                }
            },
            uploadCompleted: { bytes in
                Task { @MainActor in SavedFileNotice.received(bytes:bytes) }
            },
            closeMedia: { [host] id in
                await MainActor.run { host.media.close(sessionID: id) }
            }
        )
        host.onDirectConfigChanged = { [server] config in
            guard let server else { return }
            try await server.configureDirect(config)
        }
        Task {
            do { try await server.run() }
            catch {
                startupError = error.localizedDescription
                NSLog("Kiwy Remote HTTP: %@", error.localizedDescription)
            }
        }
        #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
        if uiTestMode {
            if CommandLine.arguments.contains("--ui-smoke") {
                Task { @MainActor in
                    let ui=KiwyHomeController(permission:{_ in}, unlock:{_ in})
                    guard await ui.smokeTest() else{exit(1)}
                    print("[ui-smoke] PASS Kiwy Home")
                    print("[ui-test] terminating cleanly")
                    exit(0)
                }
                return
            }
            if !loginLaunch { showMainWindow(refreshPeers: false) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do { try await self.server.waitUntilListening() }
                catch {
                    fputs("[ui-test] server failed\n", stderr)
                    exit(1)
                }
                UITestHarness.run(delegate: self, args: CommandLine.arguments)
            }
            return
        }
        #endif
        Task {
            do {
                try await server.waitUntilListening()
                if !loginLaunch {
                    let restoring = CommandLine.arguments.contains("--restore-settings")
                    showHome(settings: restoring, activate: !restoring)
                }
                if host.directConfig.enabled {
                    do {
                        _ = try await host.updateDirect(enabled: true)
                        mainWindow?.model.refreshLocal()
                    } catch {
                        NSLog("Kiwy Remote Direct Network: %@", error.localizedDescription)
                    }
                }
                Task {
                    do { try await host.displays.restoreVirtual() }
                    catch { host.displayError = error.localizedDescription }
                    mainWindow?.model.refreshLocal()
                }
                // GitHub release checks are initiated by the user.
                startTailnetObservers()
                await connectTailnet()
            } catch {
                startupError = error.localizedDescription
                if !loginLaunch { showStartupFailure() }
            }
        }
    }

    private var logTailnetErrors = false
    private lazy var tailnetRecovery = TailnetRecoveryController(
        sync: { [weak self] in
            guard let self else { return true }
            return await self.executeTailnetSync(logErrors: self.logTailnetErrors)
        }
    )
    private var wakeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    private let pathMonitorQueue = DispatchQueue(label: "dev.kiwy.remote.path-monitor", qos: .utility)
    private var lastNetworkPathStatus: NWPath.Status?

    private func startTailnetObservers() {
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.tailnetRecovery.handleWake()
                }
            }
        }
        if pathMonitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let status = path.status
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let hadInitialSnapshot = self.lastNetworkPathStatus != nil
                    self.lastNetworkPathStatus = status
                    if hadInitialSnapshot && status == .satisfied {
                        self.home?.networkAvailable()
                        self.tailnetRecovery.handleNetworkSatisfied(isConnected: self.host.access != nil)
                    }
                }
            }
            monitor.start(queue: pathMonitorQueue)
            pathMonitor = monitor
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        home?.shutdown()
        tailnetRecovery.stop()
        pathMonitor?.cancel()
        pathMonitor = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    private func connectTailnet() async {
        await syncTailnetStatus(logErrors: true)
        if let model = mainWindow?.model {
            await model.refreshPeers(skipSync: true)
        }
    }

    private func syncTailnetStatus(logErrors: Bool = false) async {
        #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
        if UITestHarness.isEnabled(CommandLine.arguments) { return }
        #endif
        if logErrors { logTailnetErrors = true }
        await tailnetRecovery.performSync()
    }

    private func executeTailnetSync(logErrors: Bool) async -> Bool {
        let wasConnected = host.access != nil
        do {
            let access = try await TSAccess.connectWithGrace(wasConnected: wasConnected)
            guard !Task.isCancelled else { return host.access != nil }
            await server.setRemoteURL(access.url)
            host.access = access
            host.networkError = nil
        } catch is CancellationError {
            return host.access != nil
        } catch {
            guard !Task.isCancelled else { return host.access != nil }
            await server.setRemoteURL(nil)
            host.access = nil
            host.networkError = error.localizedDescription
            if logErrors {
                NSLog("Kiwy Remote Tailscale: %@", error.localizedDescription)
            }
        }
        mainWindow?.model.refreshLocal()
        return host.access != nil
    }

    private func showStartupFailure() {
        let alert = NSAlert()
        alert.messageText = "Kiwy Remote no pudo iniciar"
        alert.informativeText = startupError ?? "Cierra otras instancias y vuelve a abrir la app."
        alert.runModal()
    }

    @objc func openDirectory() { showHome(sharing: false) }
    @objc private func openSharing() { showHome(sharing: true) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = startupError ?? (host.access == nil
            ? AppLanguage.t("menu.local")
            : AppLanguage.t("menu.connected", ["count": "\(host.media.sessionCount)"]))
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Conectarme", action: #selector(openDirectory), keyEquivalent: "e").target = self
        menu.addItem(withTitle: "Ajustes…", action: #selector(openMainWindow), keyEquivalent: ",").target = self
        let network=NSMenu(title:"Tailscale")
        network.addItem(withTitle:"Compartir esta Mac",action:#selector(openSharing),keyEquivalent:"2").target=self
        if host.networkError != nil {
            network.addItem(withTitle:AppLanguage.t("menu.connectTailscale"),action:#selector(connectAgain),keyEquivalent:"").target=self
        }
        menu.addItem(withTitle:"Tailscale",action:nil,keyEquivalent:"").submenu=network
        menu.addItem(withTitle: "Buscar actualizaciones…", action: #selector(checkKiwyUpdates), keyEquivalent: "").target = self
        #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
        let updateTitle: String?
        switch updater.state {
        case .available(let release):
            updateTitle = AppLanguage.t("menu.updateAvailable", ["version": release.version])
        case .downloading(let version, let progress):
            updateTitle = AppLanguage.t("update.downloading", ["version": version, "pct": "\(Int(progress * 100))"])
        case .verifying:
            updateTitle = AppLanguage.t("update.verifying")
        case .installing:
            updateTitle = AppLanguage.t("update.installing")
        case .idle, .checking, .error:
            updateTitle = nil
        }
        if let updateTitle {
            menu.addItem(withTitle: updateTitle, action: #selector(checkForUpdates), keyEquivalent: "").target = self
        }
        #endif
        menu.addItem(.separator())
        menu.addItem(withTitle: AppLanguage.t("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func checkKiwyUpdates() {
        showHome(settings: true)
        KiwyUpdates.shared.check()
    }

    #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
    @objc private func checkForUpdates() {
        switch updater.state {
        case .available(let release):
            updater.install(release: release)
        case .idle, .error:
            Task { await updater.checkForUpdates(manual: true) }
        case .checking, .downloading, .verifying, .installing:
            break
        }
        showHome(settings: true)
    }

    #endif

    @objc func openMainWindow() { showHome(settings: true) }

    #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
    private var openingPeerIDs: [String] = [] {
        didSet { hubModel?.connectingPeerIDs = openingPeerIDs }
    }
    private weak var hubModel: HubViewModel?

    private func openPeer(id: String, fallbackTitle: String) async {
        guard !openingPeerIDs.contains(id) else { return }
        openingPeerIDs.append(id)
        defer { openingPeerIDs.removeAll { $0 == id } }
        do {
            let nodes = try await TSAccess.peers()
            guard let node = nodes.first(where: { $0.ID == id && $0.Online }),
                  let url = node.url else { throw CocoaError(.fileNoSuchFile) }
            let peerName = peers.first { $0.id == id }?.name ?? fallbackTitle
            recent[id] = peerName
            showHome(sharing: false, destination: url)
        } catch {
            NonModalAlert.presentError(
                tag: "open-peer-failed",
                title: AppLanguage.t("alert.openFailed", ["name": fallbackTitle]),
                summary: AppLanguage.t("alert.checkTailscale"),
                context: "Open remote desktop (\(fallbackTitle))",
                rawError: error.localizedDescription,
                status: "peer=\(fallbackTitle), tailscaleConnected=\(host.access != nil), networkError=\(host.networkError ?? "none")"
            )
        }
    }

    func showMainWindow(refreshPeers: Bool) {
        if mainWindow == nil {
            let model = HubViewModel(
                host: host,
                updater: updater,
                onSyncTailnet: { [weak self] in await self?.syncTailnetStatus() },
                onOpenPeer: { [weak self] peer in await self?.openPeer(id: peer.id, fallbackTitle: peer.name) },
                onPeersUpdated: { [weak self] found in
                    self?.peers = found
                },
                readRecent: { [weak self] in self?.recent ?? [:] }
            )
            model.connectingPeerIDs = openingPeerIDs
            hubModel = model
            mainWindow = MainWindowController(model: model)
        }
        mainWindow?.show(refreshPeers: refreshPeers)
    }

    #endif

    @objc private func connectAgain() { Task { await connectTailnet() } }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showHome()
        return false
    }

    private static func makeStatusBarIcon() -> NSImage {
        let image = NSImage(systemSymbolName: "rectangle.connected.to.line.below", accessibilityDescription: "Kiwy Remote")
            ?? NSImage(systemSymbolName: "display", accessibilityDescription: "Kiwy Remote")!
        image.isTemplate = true
        image.accessibilityDescription = "Kiwy Remote"
        return image
    }
}
