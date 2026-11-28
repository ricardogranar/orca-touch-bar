// Presses items of Orca's own menu bar through the Accessibility API. A menu item runs whatever has the keyboard
// focus and whatever shortcut the profile gives it, which a typed shortcut does not: Orca's search is ⌘K on a
// new profile and ⌘J on an older one (where ⌘K clears the terminal), and Orca leaves ⌘K to a rich-text field
// that has the focus.
import AppKit
import ApplicationServices

enum OrcaMenu {
    /// View → "Open Worktree Palette" in every language Orca ships. It opens the search; it never closes it.
    private static let searchTitles: Set<String> = [
        "Open Worktree Palette", "Abrir paleta de worktrees", "Worktree-Palette öffnen", "Ouvrir la palette des worktrees",
        "Abrir Paleta de Worktree", "Worktree Paletini Aç", "Открыть палитру рабочих деревьев", "ワークツリーパレットを開く",
        "워크트리 팔레트 열기", "打开工作树面板", "開啟工作樹面板",
    ]

    private static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

    /// Orca writes an item's shortcut into its title after a tab ("Zoom In\t⌘="); this is the name before it.
    private static func name(_ title: String) -> String { String(title.split(separator: "\t", omittingEmptySubsequences: false).first ?? "") }

    /// The menu item that opens the search, or nil when Orca's menus cannot be read.
    static func searchItem() -> (item: AXUIElement, title: String)? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: orcaBundleID).first?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        guard let bar = attr(app, kAXMenuBarAttribute) else { return nil }
        // The Apple menu comes first and is not Orca's.
        let menus = children(bar as! AXUIElement).dropFirst().map { top in
            children(top).flatMap(children).compactMap { item in (attr(item, kAXTitleAttribute) as? String).map { (item: item, title: $0) } }
        }
        if let known = menus.joined().first(where: { searchTitles.contains(name($0.title)) }) { return known }
        // A language this list does not have: the search is the last item with a shortcut in its title in the
        // menu that has the most of them (View: reload, the zoom items, then the search).
        let withShortcut = menus.map { $0.filter { $0.title.contains("\t") } }
        guard let view = withShortcut.max(by: { $0.count < $1.count }), view.count >= 3 else { return nil }
        return view.last
    }

    /// Opens Orca's search. False when the menu item could not be found or pressed.
    static func openSearch() -> Bool {
        guard let found = searchItem() else { log("search: Orca's menu item was not found"); return false }
        let result = AXUIElementPerformAction(found.item, kAXPressAction as CFString)
        if result != .success { log("search: pressing “\(found.title)” failed (\(result.rawValue))") }
        return result == .success
    }
}
