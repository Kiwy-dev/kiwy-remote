import AppKit

@MainActor
final class SessionBar: NSObject {
    let status = NSTextField(labelWithString:"Conectando…")
    let audioStatus = NSTextField(labelWithString:"")
    let start = NSButton(title:"Controlar",target:nil,action:nil)
    let stop = NSButton(title:"Desconectar",target:nil,action:nil)
    let controls = NSStackView()
    private weak var canvas: RemoteInputView?
    private weak var window: NSWindow?
    private var title: String = ""

    init(_ window:NSWindow, canvas:RemoteInputView, title:String) {
        super.init()
        self.window=window
        self.canvas=canvas
        self.title=title
        let content = window.contentView!
        window.contentMinSize=NSSize(width:750,height:360)
        let messages=NSStackView(views:[status,audioStatus])
        messages.distribution = .fillProportionally
        messages.spacing = 16
        status.lineBreakMode = .byTruncatingTail
        status.textColor = .white
        status.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        audioStatus.textColor = .white
        controls.orientation = .horizontal
        controls.spacing = 6
        for v in [controls, messages] {
            content.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints=false
        }
        canvas.setAccessibilityElement(true)
        canvas.setAccessibilityRole(.group)
        canvas.setAccessibilityLabel("Escritorio remoto de " + title)
        canvas.setAccessibilityHelp("Pulsa " + canvas.releaseName + " para volver a los controles locales. El video requiere un lector en el equipo remoto.")
        start.target=self; start.action = #selector(toggle)
        stop.target=window; stop.action = #selector(NSWindow.performClose(_:))
        controls.addArrangedSubview(start)
        controls.addArrangedSubview(stop)
        canvas.releaseToToolbar = { [weak self] in self?.release() }
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo:content.topAnchor,constant:5),
            controls.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:8),
            controls.trailingAnchor.constraint(lessThanOrEqualTo:content.trailingAnchor,constant:-8),
            messages.topAnchor.constraint(equalTo:controls.bottomAnchor,constant:4),
            messages.leadingAnchor.constraint(equalTo:controls.leadingAnchor),
            messages.trailingAnchor.constraint(lessThanOrEqualTo:content.trailingAnchor,constant:-8),
        ])
        updateFocus()
    }
    func add(_ view: NSView) { controls.insertArrangedSubview(view,at:controls.arrangedSubviews.count-1) }
    func fit(_ view:NSView, below: NSView? = nil) {
        guard let content=window?.contentView else {return}
        content.addSubview(view,positioned:.below,relativeTo:below ?? controls)
        view.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo:status.bottomAnchor,constant:6),
            view.leadingAnchor.constraint(equalTo:content.leadingAnchor),
            view.trailingAnchor.constraint(equalTo:content.trailingAnchor),
            view.bottomAnchor.constraint(equalTo:content.bottomAnchor)
        ])
    }
    func report(_ message:String) {
        guard status.stringValue != message else { return }
        status.stringValue=message
        status.toolTip=message
        guard let window,window.isVisible else {return}
        NSAccessibility.post(element:window,notification:.announcementRequested,userInfo:[
            .announcement:message, .priority:NSAccessibilityPriorityLevel.medium.rawValue])
    }
    func available(_ enabled:Bool) {
        guard let canvas, canvas.inputReady != enabled else {return}
        canvas.inputReady=enabled
        updateFocus()
    }
    func updateFocus() {
        guard let canvas else {return}
        start.isEnabled = canvas.inputReady
        start.title = canvas.captured ? "Liberar (\(canvas.releaseName))" : "Controlar"
        start.setAccessibilityLabel(start.title + " · " + title)
        canvas.setAccessibilityValue(canvas.captured ? "Teclado remoto · \(canvas.releaseName) para salir" : "Teclado local")
    }
    @objc private func toggle() {
        guard let canvas,canvas.inputReady else{return}
        if canvas.captured {release()}
        else { window?.makeFirstResponder(canvas); updateFocus() }
    }
    func release() {
        canvas?.clearKeys()
        window?.makeFirstResponder(start.isEnabled ? start : stop)
        updateFocus()
    }
}
