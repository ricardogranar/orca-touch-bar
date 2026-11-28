// Talks to Orca through its `orca` CLI (the same contract Orca Deck uses) and turns `worktree ps` into agents.
import AppKit

let orcaBundleID = "com.stablyai.orca"

/// The bar speaks Spanish on a Mac set to Spanish and English everywhere else (`OTB_LANG=es|en` overrides it).
let spanish = (ProcessInfo.processInfo.environment["OTB_LANG"] ?? Locale.preferredLanguages.first ?? "en").hasPrefix("es")
func tr(_ es: String, _ en: String) -> String { spanish ? es : en }

var orcaAppURL: URL? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: orcaBundleID)
        ?? [URL(fileURLWithPath: "/Applications/Orca.app")].first { FileManager.default.fileExists(atPath: $0.path) }
}

var orcaRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: orcaBundleID).isEmpty }

let orcaBin: String = {
    if let p = ProcessInfo.processInfo.environment["ORCA_CLI_COMMAND"], FileManager.default.isExecutableFile(atPath: p) { return p }
    let bundled = (orcaAppURL ?? URL(fileURLWithPath: "/Applications/Orca.app")).appendingPathComponent("Contents/Resources/bin/orca").path
    if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
    for p in ["/opt/homebrew/bin/orca", "/usr/local/bin/orca"] where FileManager.default.isExecutableFile(atPath: p) { return p }
    return bundled
}()

func log(_ msg: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OrcaTouchBar.log")
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(msg)\n"
    if let h = try? FileHandle(forWritingTo: url) {
        if (try? h.seekToEnd()) ?? 0 > 512_000 { try? h.truncate(atOffset: 0) }
        h.write(line.data(using: .utf8)!); try? h.close()
    } else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}

/// Runs `orca <args> --json` and returns the `result` object, or nil with the error logged.
@discardableResult
func orca(_ args: [String], timeout: TimeInterval = 15) -> [String: Any]? { orcaResult(args, timeout: timeout).result }

/// The same, with Orca's own words for why it failed.
func orcaResult(_ args: [String], timeout: TimeInterval = 15) -> (result: [String: Any]?, error: String?) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: orcaBin)
    p.arguments = args + ["--json"]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
    p.environment = env
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { log("orca \(args.prefix(2).joined(separator: " ")): cannot run \(orcaBin)"); return (nil, "cannot run orca") }
    let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    timer.cancel()
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        log("orca \(args.prefix(2).joined(separator: " ")): no JSON (exit \(p.terminationStatus))"); return (nil, "no answer")
    }
    if obj["ok"] as? Bool == true { return (obj["result"] as? [String: Any] ?? [:], nil) }
    let msg = (obj["error"] as? [String: Any])?["message"] as? String ?? "failed"
    log("orca \(args.prefix(2).joined(separator: " ")): \(msg)")
    return (nil, msg)
}

/// Whether the last status read went through Orca's socket. The app polls faster when it did.
var socketWorks = false

/// Asks the running Orca directly, over the same local socket its CLI uses: one JSON line out, one back.
/// This takes ~10 ms, against ~200 ms and a whole process for the CLI, so it is what the status poll uses.
/// It is Orca's internal protocol, not a public contract: any failure returns nil and the caller uses the CLI.
func orcaSocket(_ method: String, params: [String: Any] = [:], timeout: Int = 4) -> [String: Any]? {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/orca")
    guard let raw = try? Data(contentsOf: dir.appendingPathComponent("orca-runtime.json")),
          let meta = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
          let token = meta["authToken"] as? String,
          let endpoint = (meta["transports"] as? [[String: Any]])?.first(where: { $0["kind"] as? String == "unix" })?["endpoint"] as? String,
          // The token only ever goes to the socket inside Orca's own private folder.
          endpoint.hasPrefix(dir.path + "/") else { return nil }

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var tv = timeval(tv_sec: timeout, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let capacity = MemoryLayout.size(ofValue: addr.sun_path)
    guard endpoint.utf8.count < capacity else { return nil }
    withUnsafeMutablePointer(to: &addr.sun_path) { p in
        p.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, endpoint, capacity) }
    }
    let connected = withUnsafePointer(to: &addr) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else { return nil }

    let id = UUID().uuidString
    guard var request = try? JSONSerialization.data(withJSONObject: ["id": id, "authToken": token, "method": method, "params": params]) else { return nil }
    request.append(0x0A)
    let written = request.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    guard written == request.count else { return nil }

    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 65536)
    while buffer.count < 32_000_000 {
        let n = read(fd, &chunk, chunk.count)
        guard n > 0 else { return nil }
        buffer.append(contentsOf: chunk[0..<n])
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let frame = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if frame["_keepalive"] != nil { continue }
            guard frame["id"] as? String == id else { return nil }
            return frame["ok"] as? Bool == true ? frame["result"] as? [String: Any] : nil
        }
    }
    return nil
}

enum Kind: Int { case waiting = 0, working, done, idle }

struct Agent: Equatable {
    var key = ""            // worktreeId|paneKey
    var paneKey = ""
    var kind = Kind.idle
    var title = ""
    var repo = ""
    var workspace = ""
    var worktree = ""       // selector for --worktree
    var toolName: String?
    var toolInput: String?
    var lastMessage: String?
    var at: Double = 0      // ms since 1970, when it entered this state
    var active = false      // its worktree is the one on screen in Orca
    var unread = false

    /// Orca chats ("structured agent sessions") have no terminal, so the CLI cannot answer their prompts.
    var isChat: Bool { paneKey.hasPrefix("structured-agent-session-") }

    /// Enter/Esc only answers a permission prompt. A question with choices has to be answered in Orca.
    var canAnswerYesNo: Bool {
        guard kind == .waiting, !isChat, let t = toolName, !t.isEmpty else { return false }
        return t.range(of: "question|plan", options: [.regularExpression, .caseInsensitive]) == nil
    }

    private var toolDetail: String {
        var inp = (toolInput ?? "").split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        if ["Read", "Edit", "Write", "MultiEdit", "Glob", "NotebookEdit"].contains(toolName ?? ""), inp.contains("/") {
            inp = inp.split(separator: "/").last.map(String.init) ?? inp
        }
        return inp.count > 80 ? String(inp.prefix(80)) + "…" : inp
    }

    /// What it is doing right now, e.g. "Editando main.swift".
    var activity: String {
        guard let t = toolName, !t.isEmpty else { return "" }
        let es = ["Read": "Leyendo", "Edit": "Editando", "MultiEdit": "Editando", "Write": "Escribiendo", "Bash": "Ejecutando",
                  "Grep": "Buscando", "Glob": "Buscando", "WebFetch": "Leyendo web", "WebSearch": "Buscando en la web",
                  "Task": "Delegando", "Agent": "Delegando"]
        let en = ["Read": "Reading", "Edit": "Editing", "MultiEdit": "Editing", "Write": "Writing", "Bash": "Running",
                  "Grep": "Searching", "Glob": "Searching", "WebFetch": "Reading the web", "WebSearch": "Searching the web",
                  "Task": "Delegating", "Agent": "Delegating"]
        let verb = (spanish ? es : en)[t] ?? t
        let d = toolDetail
        return d.isEmpty ? verb : "\(verb) \(d)"
    }

    /// What it is asking for, e.g. "Quiere ejecutar: pnpm test".
    var ask: String {
        guard let t = toolName, !t.isEmpty else { return tr("Está esperando tu respuesta", "Waiting for your answer") }
        let es = ["Read": "leer", "Edit": "editar", "MultiEdit": "editar", "Write": "crear", "Bash": "ejecutar", "WebFetch": "abrir",
                  "WebSearch": "buscar", "Grep": "buscar", "Glob": "buscar", "Task": "lanzar un subagente", "Agent": "lanzar un subagente"]
        let en = ["Read": "read", "Edit": "edit", "MultiEdit": "edit", "Write": "create", "Bash": "run", "WebFetch": "open",
                  "WebSearch": "search", "Grep": "search", "Glob": "search", "Task": "start a subagent", "Agent": "start a subagent"]
        let inf = (spanish ? es : en)[t] ?? tr("usar \(t)", "use \(t)")
        let wants = tr("Quiere \(inf)", "Wants to \(inf)")
        let d = toolDetail
        return d.isEmpty ? wants : "\(wants): \(d)"
    }

    /// Second line of its pill.
    var subtitle: String {
        switch kind {
        case .waiting: return tr("Te necesita", "Needs you")
        case .working: return activity.isEmpty ? tr("Pensando…", "Thinking…") : activity
        case .done: return [tr("Listo", "Done"), ago(at), repo].filter { !$0.isEmpty }.joined(separator: " · ")
        case .idle: return [tr("En pausa", "Idle"), ago(at), repo].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}

func ago(_ ms: Double) -> String {
    guard ms > 0 else { return "" }
    let s = max(0, Date().timeIntervalSince1970 - ms / 1000)
    if s < 60 { return tr("ahora", "now") }
    if s < 3600 { return "\(Int(s / 60)) min" }
    if s < 86400 { return "\(Int(s / 3600)) h" }
    return "\(Int(s / 86400)) d"
}

private func kind(of state: String) -> Kind {
    let s = state.lowercased()
    func has(_ re: String) -> Bool { s.range(of: re, options: .regularExpression) != nil }
    if has("wait|block|perm|input|question|approv|attention|ask") { return .waiting }
    if has("work|run|think|busy|stream|start") { return .working }
    if has("done|complete|finish|success") { return .done }
    return .idle
}

private let genericTitle = try! NSRegularExpression(pattern: #"^(claude|codex|gemini|agent|chat|new|terminal \d+)( (chat|session|agent))?$"#, options: .caseInsensitive)

private func title(of a: [String: Any], repo: String) -> String {
    let candidates = [a["taskTitle"], a["displayName"], a["conversationName"], a["prompt"]]
        .map { (($0 as? String) ?? "").split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "" }
    let pick = candidates.first { !$0.isEmpty && genericTitle.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) == nil }
    return pick ?? (a["conversationName"] as? String) ?? repo
}

/// The tab on screen in Orca.
struct Focus: Equatable {
    var kind = FocusKind.other
    var title = ""          // the tab's title
    var agentKey: String?   // Agent.key, when the tab is an agent (a chat, or a terminal running one)
    var terminal: String?   // terminal handle, when the tab is a terminal
    var isDiff = false
}

struct Snapshot: Equatable {
    var online = false
    var agents: [Agent] = []
    var focus = Focus()
    /// "repo · branch" and folder of the worktree on screen.
    var activeName = ""
    var activePath: String?
    /// A repository's main checkout cannot be deleted as a worktree, so the bar offers no trash can for it.
    var activeIsMain = true
    /// Selector of the worktree on screen in Orca. The CLI's own `active` selector means "the worktree of the
    /// current directory", which is nothing for an app, so every action names the worktree explicitly.
    var activeWorktree: String?

    /// Agents worth a pill, most urgent first: whoever needs you or is working, then what finished today.
    /// Older ones only fill the bar up to five, so it is never one lonely pill.
    var visible: [Agent] {
        let now = Date().timeIntervalSince1970 * 1000
        let sorted = agents.sorted { ($0.kind.rawValue, -$0.at) < ($1.kind.rawValue, -$1.at) }
        func current(_ a: Agent) -> Bool { a.kind == .waiting || a.kind == .working || a.unread || a.active || now - a.at < 24 * 3600e3 }
        var keep = Set(sorted.filter(current).map(\.key))
        for a in sorted where keep.count < 5 { keep.insert(a.key) }
        return Array(sorted.filter { keep.contains($0.key) }.prefix(10))
    }

    var waiting: [Agent] { agents.filter { $0.kind == .waiting }.sorted { $0.at < $1.at } }
}

func loadSnapshot() -> Snapshot {
    let direct = orcaSocket("worktree.ps")
    socketWorks = direct != nil
    guard let r = direct ?? orca(["worktree", "ps"]) else { return Snapshot() }
    var list: [Agent] = []
    var active: String?
    var activeID = "", activeName = ""
    var activePath: String?
    var activeIsMain = true
    for w in r["worktrees"] as? [[String: Any]] ?? [] {
        let repo = w["repo"] as? String ?? ""
        let wid = w["worktreeId"] as? String ?? ""
        let selector = (w["address"] as? [String: Any])?["worktree"] as? String ?? "id:" + wid
        if w["isActive"] as? Bool == true {
            active = selector
            activeID = wid
            activeName = [repo, w["displayName"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            activePath = w["path"] as? String
            activeIsMain = w["isMainWorktree"] as? Bool ?? true
        }
        for a in w["agents"] as? [[String: Any]] ?? [] {
            var x = Agent()
            x.paneKey = a["paneKey"] as? String ?? ""
            x.key = wid + "|" + x.paneKey
            x.kind = kind(of: a["state"] as? String ?? "")
            x.title = title(of: a, repo: repo)
            x.repo = repo
            x.workspace = w["displayName"] as? String ?? ""
            x.worktree = selector
            x.toolName = a["toolName"] as? String
            x.toolInput = a["toolInput"] as? String
            x.lastMessage = a["lastAssistantMessage"] as? String
            x.at = (a["stateStartedAt"] as? Double) ?? (a["updatedAt"] as? Double) ?? 0
            x.active = w["isActive"] as? Bool ?? false
            x.unread = w["unread"] as? Bool ?? false
            list.append(x)
        }
    }
    var snap = Snapshot(online: true, agents: list, activeName: activeName, activePath: activePath, activeIsMain: activeIsMain, activeWorktree: active)
    // Only Orca's socket says which tab is on screen; with the CLI fallback the bar stays on its general buttons.
    if direct != nil, !activeID.isEmpty, let tabs = orcaSocket("session.tabs.list", params: ["worktree": "id:" + activeID]) {
        snap.focus = focus(from: tabs, worktreeID: activeID, agents: list)
    }
    return snap
}

private func focus(from r: [String: Any], worktreeID: String, agents: [Agent]) -> Focus {
    let activeID = r["activeTabId"] as? String
    let tabs = r["tabs"] as? [[String: Any]] ?? []
    guard let tab = tabs.first(where: { $0["id"] as? String == activeID }) ?? tabs.first(where: { $0["isActive"] as? Bool == true }) else { return Focus() }
    var f = Focus()
    f.title = (tab["customTitle"] as? String) ?? (tab["title"] as? String) ?? ""
    switch (tab["type"] as? String) ?? (r["activeTabType"] as? String) ?? "" {
    case "agent-session":
        f.kind = .agent
        let prefix = "structured-agent-session-" + (tab["sessionId"] as? String ?? "?") + ":"
        f.agentKey = agents.first { $0.paneKey.hasPrefix(prefix) }?.key
    case "terminal":
        f.terminal = tab["terminal"] as? String
        let pane = "\(tab["parentTabId"] as? String ?? ""):\(tab["leafId"] as? String ?? "")"
        if let a = agents.first(where: { $0.paneKey == pane && $0.key.hasPrefix(worktreeID + "|") }) {
            f.kind = .agent
            f.agentKey = a.key
        } else {
            f.kind = .terminal
        }
    case "browser":
        f.kind = .browser
    case "file", "markdown", "editor", "image":
        f.kind = .file
        f.isDiff = tab["mode"] as? String == "diff"
    default:
        f.kind = .other
    }
    return f
}

/// The live terminal behind a terminal agent, needed to switch to it or type into it.
func terminalHandle(for a: Agent) -> String? {
    guard !a.isChat, let r = orca(["terminal", "list"]) else { return nil }
    for t in r["terminals"] as? [[String: Any]] ?? [] {
        // A terminal whose tab was restored after a restart keeps the agent's pane under `recordedPaneKey`.
        if "\(t["tabId"] as? String ?? ""):\(t["leafId"] as? String ?? "")" == a.paneKey || t["recordedPaneKey"] as? String == a.paneKey {
            return t["handle"] as? String
        }
    }
    return nil
}

/// Snapshots for building the bar without touching Orca: `OTB_MOCK=home|waiting|chat|many|offline|empty`.
func mockSnapshot(_ name: String) -> Snapshot {
    let now = Date().timeIntervalSince1970 * 1000
    func A(_ i: Int, _ k: Kind, _ title: String, _ repo: String, tool: String? = nil, input: String? = nil, chat: Bool = false, active: Bool = false, mins: Double = 2) -> Agent {
        Agent(key: "k\(i)", paneKey: chat ? "structured-agent-session-\(i)" : "t\(i):l", kind: k, title: title, repo: repo, workspace: "main",
              worktree: "id:\(i)", toolName: tool, toolInput: input, lastMessage: nil, at: now - mins * 60e3, active: active, unread: false)
    }
    // Invented work in an invented company: what the screenshots show must not be anybody's real projects.
    let home = [A(1, .working, tr("Modo oscuro", "Dark mode"), "acme-web", tool: "Edit", input: "src/theme/colors.ts", chat: true, active: true),
                A(2, .working, tr("Migración de la base de datos", "Database migration"), "acme-api", tool: "Bash", input: "pnpm db:migrate"),
                A(3, .done, tr("Página de pago", "Checkout page"), "acme-web", mins: 12),
                A(4, .done, tr("Documentación de la API", "API docs"), "acme-docs", chat: true, mins: 95)]
    var focus = Focus(kind: .agent, title: tr("Modo oscuro", "Dark mode"), agentKey: "k1")
    switch ProcessInfo.processInfo.environment["OTB_FOCUS"] ?? "" {
    case "terminal": focus = Focus(kind: .terminal, title: "zsh", terminal: "term_x")
    case "file": focus = Focus(kind: .file, title: "colors.ts", isDiff: true)
    case "browser": focus = Focus(kind: .browser, title: "localhost:3000")
    case "other": focus = Focus()
    default: break
    }
    func S(_ agents: [Agent]) -> Snapshot {
        Snapshot(online: true, agents: agents, focus: focus, activeName: "acme-web · dark-mode", activePath: NSTemporaryDirectory(),
                 activeIsMain: ProcessInfo.processInfo.environment["OTB_MAIN"] != nil, activeWorktree: "id:1")
    }
    switch name {
    case "offline": return Snapshot()
    case "empty": return S([])
    case "waiting": return S([A(9, .waiting, tr("Migración de la base de datos", "Database migration"), "acme-api", tool: "Bash", input: "pnpm db:migrate --env staging", mins: 1)] + home)
    case "chat": return S([A(9, .waiting, tr("Notas de la versión", "Release notes"), "acme-docs", chat: true, mins: 1)] + home)
    case "many": return S([A(8, .waiting, tr("Arreglar la redirección del login", "Fix login redirect"), "acme-web", tool: "Edit", input: "src/auth/redirect.ts", mins: 3),
                           A(9, .waiting, tr("Actualizar dependencias", "Update dependencies"), "acme-api", tool: "Bash", input: "pnpm update --latest", mins: 1)] + home)
    default: return S(home)
    }
}
