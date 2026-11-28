// The buttons the bar can show: Orca's own actions, plus the ones a user adds in config.json.
import AppKit

/// What a button does when tapped.
enum Effect: Equatable {
    /// Types an Orca shortcut, e.g. "cmd+shift+j". Needs the Accessibility permission.
    case keys(String)
    /// Sends text to the terminal on screen (through `orca terminal send`, no permission needed).
    /// Outside a terminal it is typed into whatever has the focus.
    case type(String, enter: Bool)
    /// Runs an `orca` CLI command. `{worktree}` is the worktree on screen, `{agent}` Orca's default agent.
    case orca([String])
    /// Runs a shell command in the folder of the worktree on screen.
    case shell(String)
    /// Starts or stops Orca's dictation.
    case dictate
    /// Opens Orca's search through its own menu item, whatever shortcut the profile has for it.
    case search
    /// Opens a second row with these buttons (their ids), e.g. everything that can be created.
    case menu([String])
    /// Deletes the worktree on screen, after asking on the bar.
    case deleteWorktree
}

struct BarAction: Equatable {
    var id: String
    var title: String
    var symbol: String?   // SF Symbol name
    var effect: Effect
    /// The bar shows the icon without the title, which makes the button the same size in every language.
    var iconOnly = false
    /// A small second symbol on the icon's corner: "plus" turns a terminal into "new terminal".
    var badge: String?
}

/// What is on screen in Orca, which decides the buttons in the middle of the contextual bar.
enum FocusKind: String, CaseIterable { case agent, terminal, file, browser, other }

/// A built-in action. They all have an icon and are shown as the icon alone; the title is for menus and tooltips.
private func A(_ id: String, _ title: String, _ symbol: String, _ effect: Effect, badge: String? = nil) -> BarAction {
    BarAction(id: id, title: title, symbol: symbol, effect: effect, iconOnly: true, badge: badge)
}

/// Orca's actions. The shortcuts are Orca's defaults; an action whose shortcut you changed in Orca can be
/// redefined in config.json under the same id.
let builtinActions: [BarAction] = [
    A("new", tr("Nuevo", "New"), "plus", .menu(["worktree.new", "agent.new", "terminal.new", "browser.new"])),
    A("worktree.new", "Worktree", "arrow.triangle.branch", .keys("cmd+n"), badge: "plus"),
    // Not Orca's own shortcut (⇧⌘⌫): Orca only takes that one while the keyboard focus is in its sidebar.
    A("worktree.delete", tr("Eliminar worktree", "Delete worktree"), "trash", .deleteWorktree),
    A("worktree.prev", tr("Worktree anterior", "Previous worktree"), "arrow.up", .keys("cmd+shift+up")),
    A("worktree.next", tr("Worktree siguiente", "Next worktree"), "arrow.down", .keys("cmd+shift+down")),
    A("agent.new", tr("Agente", "Agent"), "sparkles", .orca(["agent", "launch", "--agent", "{agent}", "--worktree", "{worktree}", "--focus"]), badge: "plus"),
    A("terminal.new", "Terminal", "terminal", .orca(["terminal", "create", "--worktree", "{worktree}", "--focus"]), badge: "plus"),
    // The list of changed files in the sidebar. `changes.open` opens every one of them as a diff tab instead.
    A("sourceControl", tr("Cambios", "Changes"), "plus.forwardslash.minus", .keys("cmd+shift+g")),
    A("changes.open", tr("Abrir cambios", "Open changes"), "doc.on.doc", .orca(["file", "open-changed", "--mode", "diff", "--worktree", "{worktree}", "--focus"])),
    A("search", tr("Buscar", "Search"), "magnifyingglass", .search),
    A("file.go", tr("Archivo", "File"), "doc.text.magnifyingglass", .keys("cmd+p")),
    A("dictate", tr("Dictar", "Dictate"), "mic.fill", .dictate),
    A("agent.stop", tr("Interrumpir", "Interrupt"), "stop.circle", .keys("escape")),   // only offered while the agent is working
    A("send", tr("Enviar", "Send"), "paperplane.fill", .keys("return")),
    A("chat.toggle", "Chat/Terminal", "arrow.left.arrow.right", .keys("cmd+shift+j")),
    A("terminal.clear", tr("Limpiar", "Clear"), "eraser", .type("clear", enter: true)),
    A("terminal.split", tr("Dividir", "Split"), "rectangle.split.2x1", .keys("cmd+d")),
    A("terminal.splitDown", tr("Dividir abajo", "Split down"), "rectangle.split.1x2", .keys("cmd+shift+d")),
    A("change.prev", tr("Anterior", "Previous"), "chevron.up", .keys("shift+f7")),
    A("change.next", tr("Siguiente", "Next"), "chevron.down", .keys("f7")),
    A("review.note", tr("Nota", "Note"), "note.text.badge.plus", .keys("cmd+shift+a")),
    A("file.save", tr("Guardar", "Save"), "square.and.arrow.down", .keys("cmd+s")),
    A("browser.back", tr("Atrás", "Back"), "chevron.left", .keys("cmd+[")),
    A("browser.forward", tr("Adelante", "Forward"), "chevron.right", .keys("cmd+]")),
    A("browser.reload", tr("Recargar", "Reload"), "arrow.clockwise", .keys("cmd+r")),
    A("browser.address", tr("Dirección", "Address"), "link", .keys("cmd+l")),
    A("browser.new", tr("Navegador", "Browser"), "globe", .keys("cmd+shift+b"), badge: "plus"),
    A("tab.prev", tr("Pestaña anterior", "Previous tab"), "arrow.left.to.line", .keys("cmd+shift+[")),
    A("tab.next", tr("Pestaña siguiente", "Next tab"), "arrow.right.to.line", .keys("cmd+shift+]")),
    A("tab.close", tr("Cerrar pestaña", "Close tab"), "xmark", .keys("cmd+w")),
    A("sidebar", tr("Barra lateral", "Sidebar"), "sidebar.left", .keys("cmd+b")),
]

/// config.json: which buttons go where, and the user's own buttons.
struct Config: Equatable {
    var contexts: [FocusKind: [String]] = [:]
    var classic: [String] = []
    var custom: [BarAction] = []

    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/orca-touch-bar/config.json")

    /// The buttons out of the box, and the starting point "Editar botones" writes to config.json.
    static let defaultText = """
    {
      "contexts": {
        "agent":    ["worktree.new", "agent.new", "terminal.new", "search", "sourceControl"],
        "terminal": ["worktree.new", "agent.new", "terminal.new", "search", "sourceControl"],
        "file":     ["worktree.new", "agent.new", "terminal.new", "change.prev", "change.next", "sourceControl"],
        "browser":  ["worktree.new", "agent.new", "terminal.new", "browser.back", "browser.forward", "browser.reload"],
        "other":    ["worktree.new", "agent.new", "terminal.new", "search", "sourceControl"]
      },
      "classic": ["worktree.new", "agent.new", "terminal.new", "search"],
      "buttons": [
        { "id": "git.status", "title": "git status", "type": "git status", "enter": true }
      ]
    }

    """

    static func parse(_ text: String) -> Config? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        var c = Config()
        for (name, ids) in obj["contexts"] as? [String: Any] ?? [:] {
            if let kind = FocusKind(rawValue: name), let ids = ids as? [String] { c.contexts[kind] = ids }
        }
        c.classic = obj["classic"] as? [String] ?? []
        for b in obj["buttons"] as? [[String: Any]] ?? [] {
            guard let id = b["id"] as? String, !id.isEmpty else { continue }
            let effect: Effect
            if let k = b["keys"] as? String { effect = .keys(k) }
            else if let t = b["type"] as? String { effect = .type(t, enter: b["enter"] as? Bool ?? true) }
            else if let o = b["orca"] as? [String] { effect = .orca(o) }
            else if let s = b["shell"] as? String { effect = .shell(s) }
            else if let m = b["menu"] as? [String] { effect = .menu(m) }
            else { continue }
            // With an icon and no title, or `"iconOnly": true`, the button is its icon alone.
            let title = b["title"] as? String, symbol = b["symbol"] as? String
            c.custom.append(BarAction(id: id, title: title ?? id, symbol: symbol, effect: effect,
                                      iconOnly: b["iconOnly"] as? Bool ?? (title == nil && symbol != nil), badge: b["badge"] as? String))
        }
        return c
    }

    static var fallback: Config { parse(defaultText)! }

    /// Reads config.json. Without one the built-in defaults apply, so they can improve with the app; the file
    /// only exists once the user asks to edit the buttons.
    static func load() -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else { return fallback }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return fallback }
        guard let c = parse(text) else { log("config.json is not valid JSON; using the defaults"); return fallback }
        return c
    }

    /// Creates config.json from the defaults when it is not there yet.
    static func createIfMissing() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: url.path) else { return }
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? defaultText.write(to: url, atomically: true, encoding: .utf8)
    }

    /// A button of the user wins over a built-in one with the same id.
    func action(_ id: String) -> BarAction? {
        custom.first { $0.id == id } ?? builtinActions.first { $0.id == id }
    }

    func buttons(for kind: FocusKind) -> [BarAction] {
        (contexts[kind] ?? Config.fallback.contexts[kind] ?? []).compactMap(action)
    }

    var classicButtons: [BarAction] { (classic.isEmpty ? Config.fallback.classic : classic).compactMap(action) }
}

// MARK: keystrokes

/// One key with its modifiers, as key codes.
struct Chord {
    var key: CGKeyCode
    var flags: CGEventFlags
    var modifiers: [CGKeyCode]
}

private let keyCodes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
    "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
    "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41,
    "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "backspace": 51,
    "escape": 53, "esc": 53, "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
    "f10": 109, "f11": 103, "f12": 111, "left": 123, "right": 124, "down": 125, "up": 126,
]

/// "cmd+shift+j" → key codes. Nil when a part is not a known key.
func parseChord(_ text: String) -> Chord? {
    var flags: CGEventFlags = []
    var modifiers: [CGKeyCode] = []
    var key: CGKeyCode?
    // "cmd++" style is not supported; "+" itself is "shift+=".
    for part in text.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        switch part {
        case "cmd", "command", "mod", "meta": flags.insert(.maskCommand); modifiers.append(55)
        case "shift": flags.insert(.maskShift); modifiers.append(56)
        case "alt", "opt", "option": flags.insert(.maskAlternate); modifiers.append(58)
        case "ctrl", "control": flags.insert(.maskControl); modifiers.append(59)
        default:
            guard let code = keyCodes[part] else { return nil }
            key = code
            if part.hasPrefix("f") && part.count > 1 || ["left", "right", "up", "down"].contains(part) { flags.insert(.maskSecondaryFn) }
        }
    }
    return key.map { Chord(key: $0, flags: flags, modifiers: modifiers) }
}

/// Presses the chord the way a keyboard does: modifiers down, key down and up, modifiers up.
/// Orca tells a tap of its dictation shortcut from a hold by the modifier's key-up, so that part matters.
func post(_ chord: Chord) {
    let src = CGEventSource(stateID: .hidSystemState)
    func send(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
        usleep(15_000)
    }
    var held: CGEventFlags = chord.flags.intersection(.maskSecondaryFn)
    let flagOf: [CGKeyCode: CGEventFlags] = [55: .maskCommand, 56: .maskShift, 58: .maskAlternate, 59: .maskControl]
    for m in chord.modifiers { held.insert(flagOf[m] ?? []); send(m, true, held) }
    send(chord.key, true, chord.flags)
    send(chord.key, false, chord.flags)
    for m in chord.modifiers.reversed() { held.remove(flagOf[m] ?? []); send(m, false, held) }
}

/// Types text into whatever has the keyboard focus.
func typeText(_ text: String, enter: Bool) {
    let src = CGEventSource(stateID: .hidSystemState)
    let units = Array(text.utf16)
    var i = 0
    while i < units.count {
        let chunk = Array(units[i..<min(i + 16, units.count)])
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
            e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
            e?.post(tap: .cghidEventTap)
            usleep(8_000)
        }
        i += chunk.count
    }
    if enter { post(Chord(key: 36, flags: [], modifiers: [])) }
}
