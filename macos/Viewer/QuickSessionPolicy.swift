import Foundation

/// Pure rules shared with Android through tests/direct/session-permissions.txt.
/// They only narrow what a call may do. Identity, visibility, screen lock and
/// system permissions are still checked by the caller.
struct QuickSessionPolicy:Equatable {
    let incoming:Bool
    let temporary:Bool
    let trusted:Bool
    let automatic:Bool
    let negotiating:Bool
    let exchanged:Bool
    let verified:Bool

    /// Automatic acceptance may be considered. This never grants control.
    var mayAuto:Bool {incoming && !temporary && trusted}
    // Losing the grant ends an automatic call. It never becomes a manual one.
    private var stillAllowed:Bool {!automatic || mayAuto}
    var mayOpen:Bool {negotiating && exchanged && stillAllowed}
    var mayFinish:Bool {verified && stillAllowed}
    /// Permits a history entry, never new trust.
    var mayRemember:Bool {mayFinish && !temporary}
}
