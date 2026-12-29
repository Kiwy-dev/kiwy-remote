import AppKit
import Carbon

/// Host-side interlock. This object never requests a permission or connects to
/// the privileged input service. Revocation lasts through this session.
@MainActor final class PairControlSafety:NSObject {
    private let display:CGDirectDisplayID
    private let initialUUID:String?
    private let initialBounds:CGRect
    private let stopAction:()->Void
    private var status:NSStatusItem?
    private var shortcut:EventHotKeyRef?
    private var handler:EventHandlerRef?
    private var checkTimer:Timer?
    private var active=true
    private var workObservers:[NSObjectProtocol]=[]
    private var lockObserver:NSObjectProtocol?

    static func unlocked(_ session:[String:Any]?) -> Bool {
        guard let session else{return false}
        return session[kCGSessionOnConsoleKey as String] as? Bool == true &&
            session[kCGSessionLoginDoneKey as String] as? Bool == true &&
            session["CGSSessionScreenIsLocked"] as? Bool != true
    }
    private static func stableUUID(_ id:CGDirectDisplayID)->String? {
        guard let uuid=CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else{return nil}
        return (CFUUIDCreateString(nil,uuid) as String).lowercased()
    }
    static func readyMainDisplay()->(id:CGDirectDisplayID,uuid:String)? {
        let id=CGMainDisplayID()
        guard id != kCGNullDirectDisplay,CGDisplayIsActive(id) != 0,!CGDisplayBounds(id).isEmpty,
              unlocked(CGSessionCopyCurrentDictionary() as? [String:Any]),
              CGPreflightScreenCaptureAccess(),AXIsProcessTrusted(),!IsSecureEventInputEnabled(),
              let uuid=stableUUID(id),id==CGMainDisplayID() else{return nil}
        return (id,uuid)
    }
    var canResume:Bool {
        available && initialUUID != nil && initialUUID==Self.stableUUID(display) && CGPreflightScreenCaptureAccess()
    }
    var available:Bool {
        active && CGDisplayIsActive(display) != 0 && !initialBounds.isEmpty &&
        CGDisplayBounds(display)==initialBounds && AXIsProcessTrusted() &&
        !IsSecureEventInputEnabled() &&
        Self.unlocked(CGSessionCopyCurrentDictionary() as? [String:Any])
    }
    init(display:CGDirectDisplayID, stop:@escaping()->Void) {
        self.display=display
        initialUUID=Self.stableUUID(display)
        initialBounds=CGDisplayBounds(display)
        stopAction=stop
        super.init()
    }

    func arm()->Bool {
        guard canResume else{return false}
        let button=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        guard let trigger=button.button else {NSStatusBar.system.removeStatusItem(button);return false}
        status=button
        trigger.image=NSImage(systemSymbolName:"stop.circle.fill",accessibilityDescription:"Retirar control remoto")
        trigger.imagePosition = .imageLeading
        trigger.title=" Retirar control"
        trigger.target=self
        trigger.action = #selector(revoke)
        var event=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let hotKeyID=EventHotKeyID(signature:0x4B575243,id:1)
        let target=GetApplicationEventTarget()
        let result=InstallEventHandler(target,{ _,e,context in
            guard let e,let context else{return OSStatus(eventNotHandledErr)}
            var identifier=EventHotKeyID()
            guard GetEventParameter(e,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&identifier)==noErr,
                  identifier.signature==0x4B575243,identifier.id==1 else{return OSStatus(eventNotHandledErr)}
            let safety=Unmanaged<PairControlSafety>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {safety.revoke()}
            return noErr
        },1,&event,Unmanaged.passUnretained(self).toOpaque(),&handler)
        if result==noErr {
            RegisterEventHotKey(UInt32(kVK_F8),UInt32(controlKey|shiftKey),hotKeyID,target,0,&shortcut)
        }
        trigger.toolTip=shortcut==nil ? "Retirar el control de esta sesión":"Retirar el control de esta sesión (⌃⇧F8)"
        trigger.setAccessibilityLabel(trigger.toolTip)
        let center=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.willSleepNotification] {
            workObservers.append(center.addObserver(forName:name,object:nil,queue:.main){ [weak self] _ in
                MainActor.assumeIsolated {self?.revoke()}
            })
        }
        lockObserver=DistributedNotificationCenter.default().addObserver(forName:Notification.Name("com.apple.screenIsLocked"),object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated {self?.revoke()}
        }
        let timer=Timer(timeInterval:0.3,repeats:true){[weak self] _ in
            MainActor.assumeIsolated {
                guard let self else{return}
                if !self.canResume {self.revoke()}
            }
        }
        checkTimer=timer
        RunLoop.main.add(timer,forMode:.common)
        return true
    }
    // Text and keys affect the focused window. When multiple displays are
    // active, refuse keyboard input unless that window is on the shared one.
    func keyboardOnDisplay()->Bool {
        guard NSScreen.screens.count>1 else{return true}
        let system=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.05)
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(system,kAXFocusedApplicationAttribute as CFString,&value) == .success,
              let value,CFGetTypeID(value)==AXUIElementGetTypeID() else{return false}
        let app=value as! AXUIElement
        AXUIElementSetMessagingTimeout(app,0.05)
        var focused:CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute as CFString,&focused) == .success,
              let focused,CFGetTypeID(focused)==AXUIElementGetTypeID() else{return false}
        let window=focused as! AXUIElement
        AXUIElementSetMessagingTimeout(window,0.05)
        var rawPosition:CFTypeRef?,rawSize:CFTypeRef?
        var point=CGPoint.zero,size=CGSize.zero
        guard AXUIElementCopyAttributeValue(window,kAXPositionAttribute as CFString,&rawPosition) == .success,
              AXUIElementCopyAttributeValue(window,kAXSizeAttribute as CFString,&rawSize) == .success,
              let rawPosition,let rawSize,CFGetTypeID(rawPosition)==AXValueGetTypeID(),CFGetTypeID(rawSize)==AXValueGetTypeID(),
              AXValueGetValue(rawPosition as! AXValue,.cgPoint,&point),AXValueGetValue(rawSize as! AXValue,.cgSize,&size) else{return false}
        return initialBounds.contains(CGPoint(x:point.x+size.width/2,y:point.y+size.height/2))
    }
    @objc private func revoke() {if active {stopAction()}}
    func stop() {
        guard active else{return}
        active=false
        checkTimer?.invalidate();checkTimer=nil
        if let shortcut {UnregisterEventHotKey(shortcut);self.shortcut=nil}
        if let handler {RemoveEventHandler(handler);self.handler=nil}
        if let status {NSStatusBar.system.removeStatusItem(status);self.status=nil}
        for item in workObservers {NSWorkspace.shared.notificationCenter.removeObserver(item)}
        workObservers=[]
        if let lockObserver {DistributedNotificationCenter.default().removeObserver(lockObserver);self.lockObserver=nil}
    }
    deinit {
        if let shortcut {UnregisterEventHotKey(shortcut)}
        if let handler {RemoveEventHandler(handler)}
        if let status {Task { @MainActor in NSStatusBar.system.removeStatusItem(status) }}
        checkTimer?.invalidate()
        for item in workObservers {NSWorkspace.shared.notificationCenter.removeObserver(item)}
        if let lockObserver {DistributedNotificationCenter.default().removeObserver(lockObserver)}
    }
}
