import AppKit

struct DesktopKey: Equatable {
    let name: String
    let scan: Int32
    init(_ name: String, _ scan: Int32) { self.name = name; self.scan = scan }

    static let modifiers: [(NSEvent.ModifierFlags, DesktopKey)] = [
        (.shift, .init("ShiftLeft",42)), (.control, .init("ControlLeft",29)),
        (.option, .init("AltLeft",56)), (.command, .init("MetaLeft",0xe05b))
    ]
    static let keys: [UInt16:DesktopKey] = {
        var rows: [UInt16:DesktopKey] = [
            36:.init("Enter",28),48:.init("Tab",15),49:.init("Space",57),51:.init("Backspace",14),
            53:.init("Escape",1),76:.init("NumpadEnter",0xe01c),114:.init("Insert",0xe052),
            115:.init("Home",0xe047),116:.init("PageUp",0xe049),117:.init("Delete",0xe053),
            119:.init("End",0xe04f),121:.init("PageDown",0xe051),123:.init("ArrowLeft",0xe04b),
            124:.init("ArrowRight",0xe04d),125:.init("ArrowDown",0xe050),126:.init("ArrowUp",0xe048),
            24:.init("Equal",13),27:.init("Minus",12),30:.init("BracketRight",27),
            33:.init("BracketLeft",26),39:.init("Quote",40),41:.init("Semicolon",39),
            42:.init("Backslash",43),43:.init("Comma",51),44:.init("Slash",53),
            47:.init("Period",52),50:.init("Backquote",41),10:.init("IntlBackslash",86)
        ]
        for (i, key) in [122,120,99,118,96,97,98,100,101,109,103,111].enumerated() {
            rows[UInt16(key)] = DesktopKey("F\(i+1)", Int32(i < 10 ? i + 59 : i + 77))
        }
        for (i, key) in [12,13,14,15,17,16,32,34,31,35,0,1,2,3,5,4,38,40,37,6,7,8,9,11,45,46].enumerated() {
            rows[UInt16(key)] = DesktopKey("Key" + String(Array("QWERTYUIOPASDFGHJKLZXCVBNM")[i]), Int32(i < 10 ? i + 16 : (i < 19 ? i + 20 : i + 25)))
        }
        for (i,key) in [18,19,20,21,23,22,26,28,25,29].enumerated() {
            rows[UInt16(key)] = DesktopKey("Digit\((i+1)%10)", Int32(i+2))
        }
        return rows
    }()
    func packet(down: Bool, modifiers: UInt8, repeating: Bool) -> Data {
        Data([down ? 5 : 6, modifiers, repeating ? 1 : 0, UInt8(name.utf8.count)]) + Data(name.utf8)
    }
}

@MainActor
class RemoteInputView: NSView, NSTextInputClient {
    var releaseToToolbar: (() -> Void)?
    var inputReady = false { willSet { if !newValue { clearKeys() } } }
    var translateCommand = false
    private var held: [UInt16:DesktopKey] = [:]
    private var bits: UInt8 = 0
    private var marked = NSAttributedString()
    override var acceptsFirstResponder: Bool { true }
    var captured: Bool { inputReady && window?.isKeyWindow == true && window?.firstResponder === self }
    var releaseKey: UInt16 { UserDefaults.standard.bool(forKey:"KiwyReleaseF9") ? 101 : 100 }
    var releaseName: String { releaseKey == 101 ? "F9" : "F8" }

    func sendKey(_ key: DesktopKey, down: Bool, bits: UInt8, repeating: Bool) {}
    func sendText(_ text: String) {}
    func releasePointer() {}

    private func modifiers(_ flags: NSEvent.ModifierFlags) {
        var next = flags
        if translateCommand && flags.contains(.command) { next.remove(.command); next.insert(.control) }
        for (index, pair) in DesktopKey.modifiers.enumerated() {
            let mask: UInt8 = 1 << index
            let pressed = next.contains(pair.0)
            if (bits & mask != 0) != pressed {
                bits ^= mask
                sendKey(pair.1, down: pressed, bits: bits, repeating: false)
            }
        }
    }
    func clearKeys() {
        for key in held.values { sendKey(key,down:false,bits:bits,repeating:false) }
        held.removeAll()
        modifiers([])
        releasePointer()
        unmarkText()
    }
    override func resignFirstResponder() -> Bool {
        clearKeys()
        return super.resignFirstResponder()
    }
    override func flagsChanged(with event: NSEvent) {
        if captured { modifiers(event.modifierFlags) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard captured, event.type == .keyDown, event.modifierFlags.contains(.command),
              ![12,13,46,4,43].contains(event.keyCode), DesktopKey.keys[event.keyCode] != nil else {
            return super.performKeyEquivalent(with:event)
        }
        keyDown(with:event)
        return true
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == releaseKey {
            if !event.isARepeat { clearKeys(); releaseToToolbar?() }
            return
        }
        guard captured else { if event.keyCode == 48 { releaseToToolbar?() }; return }
        let flags = event.modifierFlags
        let physical = DesktopKey.keys[event.keyCode]
        let chord = !flags.intersection([.command,.control]).isEmpty
        let printable = physical.map { key in
            key.name.hasPrefix("Digit") || key.name.hasPrefix("Key") || [10,24,27,30,33,39,41,42,43,44,47,50].contains(event.keyCode)
        } ?? true
        if !chord && (printable || hasMarkedText()) {
            // The input method commits Unicode after any combining/dead keys.
            modifiers([])
            interpretKeyEvents([event])
        } else if let key = physical {
            modifiers(flags)
            held[event.keyCode] = key
            sendKey(key,down:true,bits:bits,repeating:event.isARepeat)
        }
    }
    override func keyUp(with event: NSEvent) {
        if let key = held.removeValue(forKey:event.keyCode) { sendKey(key,down:false,bits:bits,repeating:false) }
    }
    func insertText(_ string: Any, replacementRange: NSRange) {
        guard captured else { return }
        unmarkText()
        let text = (string as? NSAttributedString)?.string ?? (string as? String ?? "")
        if !text.isEmpty { sendText(text) }
    }
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString) ?? NSAttributedString(string:string as? String ?? "")
    }
    func unmarkText() { marked = NSAttributedString() }
    func hasMarkedText() -> Bool { marked.length > 0 }
    func markedRange() -> NSRange { NSRange(location:hasMarkedText() ? 0 : NSNotFound,length:marked.length) }
    func selectedRange() -> NSRange { NSRange(location:marked.length,length:0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point:NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range:NSRange, actualRange:NSRangePointer?) -> NSRect {
        window?.convertToScreen(convert(NSRect(x:0,y:0,width:1,height:18),to:nil)) ?? .zero
    }
}
