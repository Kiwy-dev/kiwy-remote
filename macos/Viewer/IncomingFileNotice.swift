import AppKit
import Combine
import SwiftUI

/// Attach to the session window before it can be minimized. Receiving an offer
/// must work even while the SwiftUI scroll view isn't being drawn.
@MainActor struct IncomingFileNotice:NSViewRepresentable {
    let files:DirectFiles
    let peer:()->String

    func makeNSView(context:Context)->Anchor {Anchor(frame:.zero)}
    func updateNSView(_ anchor:Anchor,context:Context){anchor.bind(files,peer:peer)}
    static func dismantleNSView(_ anchor:Anchor,coordinator:()){anchor.stop()}

    final class Anchor:NSView {
        private weak var files:DirectFiles?
        private var peer:(()->String)?
        private var subscription:AnyCancellable?
        private var panel:NoticePanel?
        private var dismissal:DispatchWorkItem?

        override func hitTest(_ point:NSPoint)->NSView? {nil}
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            if window==nil {stop()} else {observe()}
        }
        func bind(_ files:DirectFiles,peer:@escaping()->String){
            self.peer=peer
            if self.files !== files {stop();self.files=files}
            observe()
        }
        private func observe(){
            guard subscription==nil,window != nil,let files else{return}
            subscription=files.noticeTokens.receive(on:DispatchQueue.main).sink { [weak self] token in
                self?.display(token)
            }
        }
        func stop(){
            subscription?.cancel();subscription=nil
            hide()
        }
        private func hide(){
            dismissal?.cancel();dismissal=nil
            panel?.orderOut(nil)
            panel?.close()
            panel=nil
        }
        private func display(_ token:String?){
            hide()
            guard let token,window != nil,let files,files.incomingOfferID==token,
                  files.reviewingOfferID==nil,!files.incomingOffers.isEmpty else{return}
            let items=files.incomingOffers
            let count=items.count==1 ? "1 archivo":"\(items.count) archivos"
            let size=ByteCountFormatter.string(fromByteCount:Int64(items.reduce(0){$0+$1.size}),countStyle:.file)
            let content=NoticeCard(peer:peer?() ?? "Sesión de Kiwy",detail:count+" · "+size,
                dismiss:{ [weak self] in self?.hide() },
                review:{ [weak self] in self?.respond(token,review:true) },
                reject:{ [weak self] in self?.respond(token,review:false) })
            let notice=NoticePanel(content)
            panel=notice
            notice.orderFrontRegardless()
            // The inline offer stays available even after the corner notice disappears.
            let timeout=DispatchWorkItem { [weak self,weak notice] in
                if let self,let notice,self.panel===notice { self.hide() }
            }
            dismissal=timeout
            DispatchQueue.main.asyncAfter(deadline:.now()+12,execute:timeout)
            NSAccessibility.post(element:notice,notification:.announcementRequested,userInfo:[
                .announcement:"Kiwy Remote. "+count+" para revisar.",
                .priority:NSAccessibilityPriorityLevel.medium.rawValue])
        }
        private func respond(_ token:String,review:Bool){
            guard let files,files.incomingOfferID==token,files.reviewingOfferID==nil,let window else{return}
            if !review {hide();files.declineOffers();return}
            guard files.reviewOffer(token) else{return}
            hide()
            // Only an explicit local Review can bring Kiwy and its chooser to the front.
            if NSApp.isHidden {NSApp.unhide(nil)}
            let owner=window.sheetParent ?? window
            if owner.isMiniaturized {owner.deminiaturize(nil)}
            NSApp.activate(ignoringOtherApps:true)
            window.makeKeyAndOrderFront(nil)
        }
    }
}

@MainActor private final class NoticePanel:NSPanel {
    private final class Content:NSHostingView<NoticeCard> {
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    }
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
    init(_ content:NoticeCard){
        let view=Content(rootView:content)
        super.init(contentRect:NSRect(origin:.zero,size:view.fittingSize),
                   styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isReleasedWhenClosed=false
        level = .statusBar
        collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        canHide=false;hidesOnDeactivate=false
        sharingType = .none
        isOpaque=false;backgroundColor = .clear;hasShadow=true
        contentView=view
        setAccessibilityLabel("Kiwy Remote · Archivos entrantes")
        place(nil)
        NotificationCenter.default.addObserver(self,selector:#selector(place(_:)),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
    }
    @objc private func place(_ notification:Notification?){
        guard let area=(NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else{return}
        var top=area.maxY-12
        for other in NSApp.windows.compactMap({$0 as? NoticePanel}) where other !== self && other.isVisible && area.intersects(other.frame) {
            top=min(top,other.frame.minY-10)
        }
        setFrameTopLeftPoint(NSPoint(x:max(area.minX,area.maxX-frame.width-16),y:top))
    }
}

/// The private network already has an allowed destination. Only report completed
/// writes, without exposing filenames, adding a second prompt or opening a file.
@MainActor public enum SavedFileNotice {
    private static var panel:NoticePanel?
    private static var count=0
    private static var total:Int64=0
    private static var dismissal:DispatchWorkItem?
    private static var refresh:DispatchWorkItem?

    public static func received(bytes:Int64){
        count += 1;total += bytes
        dismissal?.cancel()
        guard refresh==nil else{return}
        let work=DispatchWorkItem {
            refresh=nil
            panel?.close()
            let label=count==1 ? "1 archivo guardado":"\(count) archivos guardados"
            let size=ByteCountFormatter.string(fromByteCount:total,countStyle:.file)
            let notice=NoticePanel(NoticeCard(peer:"Red privada",detail:label+" · "+size,
                dismiss:{hide()},review:nil,reject:nil))
            panel=notice;notice.orderFrontRegardless()
            let close=DispatchWorkItem {hide()}
            dismissal=close
            DispatchQueue.main.asyncAfter(deadline:.now()+8,execute:close)
        }
        refresh=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4,execute:work)
    }
    private static func hide(){
        refresh?.cancel();refresh=nil
        dismissal?.cancel();dismissal=nil
        panel?.close();panel=nil;count=0;total=0
    }
}

private struct NoticeCard:View {
    let peer,detail:String
    let dismiss:()->Void
    let review,reject:(()->Void)?
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                RoleIcon(symbol:"tray.and.arrow.down")
                VStack(alignment:.leading,spacing:3) {
                    Text("Kiwy Remote · Archivos entrantes").font(.headline)
                    Text(peer).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:0)
                Button(action:dismiss){Image(systemName:"xmark").frame(width:22,height:22)}
                    .buttonStyle(.plain).accessibilityLabel("Ocultar aviso")
            }
            HStack {
                Text(detail).font(.callout).foregroundStyle(.secondary)
                Spacer(minLength:4)
                if let reject,let review {
                    Button("Rechazar",role:.destructive,action:reject)
                    Button("Revisar",action:review).buttonStyle(KiwyAction())
                }
            }
        }
        .padding(14).frame(width:360)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:16,style:.continuous).strokeBorder(.primary.opacity(0.12)))
    }
}

/// Reveal the editor inside the existing Quick or QR scroll view once per review.
struct RevealFileReview:NSViewRepresentable {
    func makeNSView(context:Context)->NSView {
        let view=NSView()
        DispatchQueue.main.async { [weak view] in
            guard let view,view.window != nil else{return}
            view.scrollToVisible(view.bounds)
        }
        return view
    }
    func updateNSView(_ view:NSView,context:Context){}
}
