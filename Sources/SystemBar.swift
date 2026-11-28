// The private AppKit / DFRFoundation calls that let a background app put a Touch Bar on top of whichever
// app is in front (the same ones MTMR, Pock and BetterTouchTool use). Apple has no public API for this:
// a Touch Bar normally belongs to the frontmost app, and Orca (Electron) does not let plugins set one.
// Everything is looked up at run time, so a macOS that drops one of them makes `available` false instead of crashing.
import AppKit

enum SystemBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    private static let presentSel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
    private static let dismissSel = NSSelectorFromString("dismissSystemModalTouchBar:")
    private static let addTraySel = NSSelectorFromString("addSystemTrayItem:")

    static var available: Bool {
        class_getClassMethod(NSTouchBar.self, presentSel) != nil && class_getClassMethod(NSTouchBar.self, dismissSel) != nil
    }

    /// `fullWidth` takes the whole strip (Control Strip hidden); otherwise the Control Strip stays and macOS adds
    /// its own close box on the left. `tray` is the Control Strip item that brings the bar back.
    static func present(_ bar: NSTouchBar, fullWidth: Bool, tray: NSTouchBarItem.Identifier?) {
        guard let m = class_getClassMethod(NSTouchBar.self, presentSel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, Int, NSString?) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, presentSel, bar, fullWidth ? 1 : 0, tray?.rawValue as NSString?)
    }

    static func dismiss(_ bar: NSTouchBar) {
        guard let m = class_getClassMethod(NSTouchBar.self, dismissSel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, dismissSel, bar)
    }

    /// Registers `item` as this app's Control Strip button.
    static func addTrayItem(_ item: NSTouchBarItem) {
        guard let m = class_getClassMethod(NSTouchBarItem.self, addTraySel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, addTraySel, item)
    }

    /// Takes the button out again. Without this macOS leaves a placeholder icon in the Control Strip after the app quits.
    static func removeTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("removeSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    /// Shows or hides that button. macOS forgets it now and then (app switches, Control Strip restarts), so the
    /// app sets it again on every app activation.
    static func setTrayVisible(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let p = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (NSString, Bool) -> Void
        unsafeBitCast(p, to: F.self)(id.rawValue as NSString, on)
    }
}

/// Keeps the Touch Bar lit. macOS dims it after 60 s without keyboard or trackpad input and switches it off at
/// 75 s, which is exactly what happens while you dictate: you talk, you do not type, and the stop button goes
/// dark. Nothing an app can declare resets that timer (declaring user activity does not), so this watches the
/// bar's dimming step through the system's own brightness client and puts it back to full.
final class BarLight {
    private let client: NSObject?

    init() {
        dlopen("/System/Library/PrivateFrameworks/DFRBrightness.framework/DFRBrightness", RTLD_NOW)
        client = (NSClassFromString("DFRBrightnessClient") as? NSObject.Type)?.init()
    }

    /// Call it a couple of times a second for as long as the bar must stay on.
    /// Returns true when the bar had dimmed (step 2) or gone off (step 4) and was lit again.
    @discardableResult
    func keepOn() -> Bool {
        let get = NSSelectorFromString("getDimmingStep"), set = NSSelectorFromString("dimToStep:")
        guard let client = client, client.responds(to: get), client.responds(to: set) else { return false }
        typealias Get = @convention(c) (AnyObject, Selector) -> Int
        typealias Set = @convention(c) (AnyObject, Selector, Int) -> Bool
        guard unsafeBitCast(client.method(for: get), to: Get.self)(client, get) != 0 else { return false }
        return unsafeBitCast(client.method(for: set), to: Set.self)(client, set, 0)
    }
}
