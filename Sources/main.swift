// Orca Touch Bar — puts Orca's agents and actions on the MacBook Pro Touch Bar while Orca is in front.
// A background app (no Dock icon): it watches which app is active, polls the `orca` CLI, and presents
// its own Touch Bar over Orca's. Settings live in its menu bar icon.
import AppKit
import ApplicationServices
import CoreAudio

enum Prefs {
    private static let d = UserDefaults.standard
    private static func flag(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
    /// Take the whole strip (1004 pt) instead of sharing it with the Control Strip (~620 pt).
    static var fullWidth: Bool { get { flag("fullWidth", true) } set { d.set(newValue, forKey: "fullWidth") } }
    /// Show the bar by itself whenever Orca becomes the active app.
    static var autoShow: Bool { get { flag("autoShow", true) } set { d.set(newValue, forKey: "autoShow") } }
    /// Also take the Touch Bar in other apps while an agent is waiting for you.
    static var alertEverywhere: Bool { get { flag("alertEverywhere", false) } set { d.set(newValue, forKey: "alertEverywhere") } }
    /// Keep an Orca button in the Control Strip: agent status from any app, and the way back to the bar.
    /// macOS has one such slot, so it takes the place of the Now Playing button.
    static var trayIcon: Bool { get { flag("trayIcon", true) } set { d.set(newValue, forKey: "trayIcon") } }
    /// The contextual layout (buttons follow what is on screen in Orca) or the classic one (agents + fixed buttons).
    static var contextual: Bool { get { flag("contextual", true) } set { d.set(newValue, forKey: "contextual") } }
    /// Run as a launchd agent: started with the Mac and started again if it dies, so the bar is already there
    /// whenever Orca is opened, like any app's own Touch Bar.
    static var openAtLogin: Bool { get { flag("openAtLogin", true) } set { d.set(newValue, forKey: "openAtLogin") } }
}

/// True while some app is recording from the default microphone. Orca's dictation is the one that matters here;
/// it has no way to report its state, and this needs no permission.
func microphoneInUse() -> Bool {
    var dev = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr, dev != 0 else { return false }
    var running: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    addr.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
    guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &running) == noErr else { return false }
    return running != 0
}

final class App: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate, BarActions {
    let rootID = NSTouchBarItem.Identifier("local.orca-touch-bar.root")
    let trayID = NSTouchBarItem.Identifier("local.orca-touch-bar.tray")
    let touchBar = NSTouchBar()
    var view: BarView!
    var trayItem: NSCustomTouchBarItem!
    var trayButton: NSButton!
    var statusItem: NSStatusItem!
    let q = DispatchQueue(label: "orca-touch-bar.cli", attributes: .concurrent)

    var snapshot = Snapshot()
    var presented = false
    var presentedFull = true
    var presentedAt = Date.distantPast
    var orcaFront = false
    var manualOpen = false          // opened from the Control Strip button
    var hiddenByUser = false        // closed with the system's ✕ or from the menu, until Orca is entered again
    var showingAgents = false       // contextual layout: the agent list is open
    var menu: [BarAction] = []      // the second row a button opened ("Nuevo"…)
    var subpageSince = Date.distantPast   // when the agent list or a menu was opened
    /// The worktree the bar is asking about, kept as it was when the trash can was tapped: the one named in the
    /// question is the one that goes, whatever is on screen by the time it is answered.
    var deleting: (worktree: String, question: DeleteQuestion)?
    var deletingSince = Date.distantPast
    var config = Config.load()
    var configStamp = Date.distantPast
    var signals: [DispatchSourceSignal] = []
    let light = BarLight()
    var lightRestores = 0
    var later = Set<String>()       // prompts the user put off or already answered
    var attentionKey: String?       // which waiting agent to ask about first (after "+N")
    var polling = false
    var lastPoll = Date.distantPast
    var defaultAgent: String?
    var waitingForAccessibility = false
    var lastTray = ""
    var exitStatus: Int32 = 0       // what the process exits with; not 0 asks launchd to start it again
    var ownerGoneSince: Date?       // installed by the Orca plugin, and its worker is not running

    let env = ProcessInfo.processInfo.environment
    var mock: String? { env["OTB_MOCK"] }
    var forced: Bool { env["OTB_FORCE"] != nil }

    // MARK: launch

    func applicationDidFinishLaunching(_ n: Notification) {
        view = BarView(width: Prefs.fullWidth ? 1004 : 621)
        view.actions = self
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [rootID]

        trayButton = NSButton(image: trayImage(nil), target: self, action: #selector(trayTapped))
        trayItem = NSCustomTouchBarItem(identifier: trayID)
        trayItem.view = trayButton
        SystemBar.addTrayItem(trayItem)
        SystemBar.setTrayVisible(trayID, Prefs.trayIcon)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let glyph = ["menubar.dock.rectangle", "dock.rectangle", "hand.tap"].lazy.compactMap { NSImage(systemSymbolName: $0, accessibilityDescription: "Orca Touch Bar") }.first
        statusItem.button?.image = glyph
        if glyph == nil { statusItem.button?.title = "TB" }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        if !SystemBar.available { log("this macOS no longer has the system Touch Bar calls; nothing will be shown") }
        // Killed without dismissing a full-width bar, macOS leaves the Control Strip black. Quit properly on signals.
        // Somebody else stopping the app is not the user quitting it: exit with an error, so launchd starts it again.
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                log("stopped by signal \(sig)")
                self?.exitStatus = 1
                NSApp.terminate(nil)
            }
            src.resume()
            signals.append(src)
        }
        // Stand-ins for touches, for testing without a finger: `OTB_DEBUG=1`, then post a distributed
        // notification named local.orca-touch-bar.debug whose object is width, agents, tray or hide.
        if env["OTB_DEBUG"] != nil {
            DistributedNotificationCenter.default().addObserver(forName: .init("local.orca-touch-bar.debug"), object: nil, queue: .main) { [weak self] n in
                switch n.object as? String {
                case "width": self?.toggleWidth()
                case "agents": self?.toggleAgents()
                case "new": if let plus = self?.config.action("new") { self?.perform(plus) }
                case "tray": self?.trayTapped()
                case "hide": self?.hiddenByUser = true; self?.refresh()
                default: break
                }
            }
        }
        log("started\(Launchd.isJob ? " by launchd" : ""); accessibility=\(AXIsProcessTrusted())")

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appsChanged(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appsChanged(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // The Touch Bar is handed to the lock screen and comes back empty, so these all put the bar up again.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(self, selector: #selector(woke), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(woke), name: .init("com.apple.screenIsUnlocked"), object: nil)
        orcaFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == orcaBundleID
        hiddenByUser = env["OTB_HIDE"] != nil

        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        poll()
        refresh()
        if let s = env["OTB_EXIT_AFTER"], let secs = Double(s) {
            DispatchQueue.main.asyncAfter(deadline: .now() + secs) { NSApp.terminate(nil) }
        }
        if let text = env["OTB_TOAST"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.view.toast(text, seconds: 60) } }
    }

    func applicationWillTerminate(_ n: Notification) {
        if presented { SystemBar.dismiss(touchBar) }
        SystemBar.setTrayVisible(trayID, false)
        SystemBar.removeTrayItem(trayItem)
        if exitStatus != 0 { exit(exitStatus) }
    }

    func touchBar(_ tb: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == rootID else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = view
        return item
    }

    // MARK: which app is in front

    @objc func appActivated(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let isOrca = app.bundleIdentifier == orcaBundleID
        if isOrca && !orcaFront { hiddenByUser = false }   // entering Orca again brings the bar back
        manualOpen = false
        orcaFront = isOrca
        SystemBar.setTrayVisible(trayID, Prefs.trayIcon)
        if isOrca { poll() }
        refresh()
    }

    /// The Touch Bar restarts with the Mac's sleep, a display that slept or a locked screen, so put the bar and
    /// the Control Strip button up again.
    @objc func woke() {
        if presented { SystemBar.dismiss(touchBar); presented = false }
        hiddenByUser = false
        orcaFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == orcaBundleID
        SystemBar.setTrayVisible(trayID, Prefs.trayIcon)
        poll()
        refresh()
    }

    @objc func appsChanged(_ n: Notification) {
        guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == orcaBundleID else { return }
        orcaFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == orcaBundleID
        if !orcaRunning { snapshot = Snapshot() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.poll() }
        refresh()
    }

    // MARK: data

    func tick() {
        // The close box macOS adds next to the Control Strip dismisses the bar without telling the app.
        if env["OTB_DEBUG"] != nil { log("tick presented=\(presented) visible=\(touchBar.isVisible) front=\(orcaFront) hidden=\(hiddenByUser)") }
        if presented, !presentedFull, !touchBar.isVisible, Date().timeIntervalSince(presentedAt) > 1.5 {
            presented = false
            hiddenByUser = true
            showTray()
        }
        reloadConfigIfChanged()
        if mock == nil, !forced { leaveWithPlugin() }
        // A question nobody answers is a no.
        if deleting != nil, Date().timeIntervalSince(deletingSince) > 12 { cancelDelete() }
        // A list or menu left open goes back to the main bar by itself.
        if showingAgents || !menu.isEmpty, Date().timeIntervalSince(subpageSince) > 20 { showingAgents = false; menu = []; refresh() }
        // Reading the socket is nearly free; the CLI fallback starts a process each time, so it polls slower.
        let every: TimeInterval = socketWorks ? (presented ? 1 : 4) : (presented ? 3 : 10)
        if Date().timeIntervalSince(lastPoll) >= every - 0.1 { poll() }
        if presented {
            render()
            view.tick()
        }
        // Dictating means talking, not typing, and macOS dims a Touch Bar nobody types at. Keep it lit.
        if presented, view.model.recording, light.keepOn() {
            lightRestores += 1
            if lightRestores <= 20 { log("the Touch Bar dimmed while dictating: lit again") }
        }
        if waitingForAccessibility, AXIsProcessTrusted() {
            waitingForAccessibility = false
            log("Accessibility permission granted")
            view.toast(tr("Permiso concedido: ya puedes dictar y buscar", "Permission granted: dictation and search now work"), color: Palette.done, seconds: 2.5)
        }
    }

    /// Installed by the Orca plugin, the app goes when the plugin does. A worker that only restarts (an update,
    /// a reload) is back within seconds, so a worker that vanished gets a moment before the app quits.
    func leaveWithPlugin() {
        guard PluginOwner.managed, !PluginOwner.alive else { ownerGoneSince = nil; return }
        let since = ownerGoneSince ?? Date()
        ownerGoneSince = since
        guard PluginOwner.stopped || Date().timeIntervalSince(since) > 8 else { return }
        log("the Orca plugin \(PluginOwner.removed ? "was removed" : "stopped"): quitting")
        if PluginOwner.removed { Launchd.remove() }
        NSApp.terminate(nil)   // a clean exit, so launchd leaves it stopped
    }

    func poll() {
        guard !polling else { return }
        lastPoll = Date()
        if mock == nil, !orcaRunning {
            if snapshot != Snapshot() { snapshot = Snapshot(); refresh() }
            return
        }
        polling = true
        q.async {
            let snap = self.mock.map(mockSnapshot) ?? loadSnapshot()
            if self.defaultAgent == nil, self.mock == nil, snap.online,
               let list = orca(["agent", "installed"])?["agents"] as? [[String: Any]] {
                let id = (list.first { $0["default"] as? Bool == true } ?? list.first)?["id"] as? String
                DispatchQueue.main.async { self.defaultAgent = id }
            }
            DispatchQueue.main.async {
                self.polling = false
                self.apply(snap)
            }
        }
    }

    /// Picks up edits to config.json while running.
    func reloadConfigIfChanged() {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: Config.url.path)[.modificationDate] as? Date) ?? .distantPast
        guard stamp != configStamp else { return }
        if configStamp != .distantPast { log("config.json changed: reloaded") }
        configStamp = stamp
        config = Config.load()
        if presented { render() }
    }

    /// Identifies one prompt, so putting it off does not silence the agent's next one.
    func promptID(_ a: Agent) -> String { [a.key, a.toolName ?? "", a.toolInput ?? ""].joined(separator: "|") }

    func apply(_ snap: Snapshot) {
        let wasAsking = Set(snapshot.waiting.map(promptID))
        let asking = Set(snap.waiting.map(promptID))
        later.formIntersection(asking)
        if !asking.subtracting(wasAsking).isEmpty, snapshot.online { hiddenByUser = false }   // a new prompt brings the bar back
        snapshot = snap
        refresh()
    }

    var pendingAttention: [Agent] { snapshot.waiting.filter { !later.contains(promptID($0)) } }

    var attention: Agent? {
        let p = pendingAttention
        return p.first { $0.key == attentionKey } ?? p.first
    }

    // MARK: showing the bar

    var wantsBar: Bool {
        if forced { return true }
        if hiddenByUser { return false }
        if orcaFront && Prefs.autoShow { return true }
        if manualOpen { return true }
        return Prefs.alertEverywhere && attention != nil
    }

    func refresh() {
        let full = env["OTB_WIDE"].map { $0 != "0" } ?? Prefs.fullWidth   // the env var is for screenshots
        if wantsBar {
            if presented && presentedFull != full { SystemBar.dismiss(touchBar); presented = false }
            if !presented {
                render()
                SystemBar.present(touchBar, fullWidth: full, tray: Prefs.trayIcon ? trayID : nil)
                presented = true; presentedFull = full; presentedAt = Date()
            }
        } else if presented {
            SystemBar.dismiss(touchBar)
            presented = false
            showTray()
        }
        if presented { render() }
        paintTray()
    }

    /// Puts the Orca button back in the Control Strip. macOS takes it out together with the bar it belongs
    /// to, and without it a hidden bar has no way back until Orca is left and entered again.
    func showTray() {
        SystemBar.setTrayVisible(trayID, Prefs.trayIcon)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self, !self.presented else { return }
            SystemBar.setTrayVisible(self.trayID, Prefs.trayIcon)
        }
    }

    func render() {
        var m = BarModel()
        m.orcaRunning = mock != nil || orcaRunning
        m.snapshot = snapshot
        m.attention = attention
        m.moreWaiting = max(0, pendingAttention.count - 1)
        m.wide = presentedFull
        m.recording = env["OTB_REC"] != nil || (orcaFront && microphoneInUse())
        m.contextual = env["OTB_LAYOUT"].map { $0 != "classic" } ?? Prefs.contextual
        m.showingAgents = showingAgents || env["OTB_AGENTS"] != nil
        m.buttons = (m.contextual ? config.buttons(for: snapshot.focus.kind) : config.classicButtons).filter(isOffered)
        // The trash can is Orca's own "delete workspace", so Orca asks before deleting. No worktree on screen,
        // or the repository's main checkout: nothing to delete.
        m.trash = snapshot.activeWorktree != nil && !snapshot.activeIsMain ? config.action("worktree.delete") : nil
        m.menu = env["OTB_MENU"] != nil ? menuButtons(of: config.action("new")) : menu
        m.deleting = deleting?.question ?? env["OTB_CONFIRM"].map { DeleteQuestion(name: snapshot.activeName, changes: Int($0)) }
        view.render(m)
    }

    // MARK: Control Strip button

    /// Orca's icon with a dot: amber when an agent needs you, blue while any is working.
    func trayImage(_ dot: NSColor?) -> NSImage {
        let icon = orcaAppURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
        return NSImage(size: NSSize(width: 24, height: 22), flipped: false) { _ in
            if let icon = icon { icon.draw(in: NSRect(x: 1, y: 1, width: 20, height: 20)) }
            else { NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 4, y: 4, width: 14, height: 14)).fill() }
            if let dot = dot {
                NSColor.black.setFill(); NSBezierPath(ovalIn: NSRect(x: 14, y: 0, width: 10, height: 10)).fill()
                dot.setFill(); NSBezierPath(ovalIn: NSRect(x: 15.5, y: 1.5, width: 7, height: 7)).fill()
            }
            return true
        }
    }

    func paintTray() {
        let state = !snapshot.waiting.isEmpty ? "waiting" : snapshot.agents.contains { $0.kind == .working } ? "working" : "quiet"
        guard state != lastTray else { return }
        lastTray = state
        trayButton.image = trayImage(state == "waiting" ? Palette.waiting : state == "working" ? Palette.working : nil)
    }

    @objc func trayTapped() {
        if presented { hiddenByUser = true; manualOpen = false }
        else { hiddenByUser = false; manualOpen = true; poll() }
        refresh()
    }

    // MARK: actions

    func activateOrca() {
        guard !orcaFront, let url = orcaAppURL else { return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: c)
    }

    /// Runs CLI work off the main thread, then reports on the bar.
    func run(_ work: @escaping () -> (String, NSColor)?) {
        q.async {
            let r = work()
            DispatchQueue.main.async {
                if let (text, color) = r { self.view.toast(text, color: color) }
                self.poll()
            }
        }
    }

    func jump(to a: Agent) {
        showingAgents = false
        if a.kind == .waiting { later.insert(promptID(a)) }
        view.toast(tr("Abriendo \(a.title)…", "Opening \(a.title)…"))
        activateOrca()
        refresh()
        run {
            let ok = orca(["worktree", "activate", "--worktree", a.worktree]) != nil
            let handle = terminalHandle(for: a)
            if let handle = handle { orca(["terminal", "switch", "--terminal", handle]) }
            return ok || handle != nil ? nil : (tr("No se pudo abrir desde aquí: ábrelo en la barra lateral de Orca", "Could not open it from here: open it in Orca's sidebar"), Palette.waiting)
        }
    }

    func answer(_ a: Agent, yes: Bool) {
        later.insert(promptID(a))
        view.toast(yes ? tr("Aprobando…", "Approving…") : tr("Rechazando…", "Declining…"))
        refresh()
        run {
            // Enter accepts the highlighted (default "Yes") option; Esc declines. Works for Claude Code and Codex prompts.
            guard let h = terminalHandle(for: a) else { return (tr("No encuentro su terminal: respóndele en Orca", "Cannot find its terminal: answer it in Orca"), Palette.waiting) }
            let sent = orca(["terminal", "send", "--terminal", h, "--text", yes ? "\r" : "\u{1b}"]) != nil
            return sent ? (yes ? tr("Aprobado", "Approved") : tr("Rechazado", "Declined"), yes ? Palette.done : .white) : (tr("No se envió: respóndele en Orca", "Not sent: answer it in Orca"), Palette.waiting)
        }
    }

    func later(_ a: Agent) {
        later.insert(promptID(a))
        refresh()
    }

    func nextWaiting(after a: Agent) {
        let p = pendingAttention
        guard let i = p.firstIndex(where: { $0.key == a.key }) else { return }
        attentionKey = p[(i + 1) % p.count].key
        refresh()
    }

    /// Some buttons only make sense in a certain state.
    func isOffered(_ a: BarAction) -> Bool {
        guard a.id == "agent.stop" else { return true }
        // Interrupting is for an agent that is working. In the classic bar there is no "agent in front".
        return snapshot.agents.first { $0.key == snapshot.focus.agentKey }?.kind == .working
    }

    func menuButtons(of a: BarAction?) -> [BarAction] {
        guard case .menu(let ids)? = a?.effect else { return [] }
        return ids.compactMap(config.action)
    }

    func closeMenu() {
        menu = []
        refresh()
    }

    /// Runs what a button stands for.
    func perform(_ a: BarAction) {
        if env["OTB_DEBUG"] != nil { log("perform \(a.id)") }
        if case .menu = a.effect {
            menu = menuButtons(of: a)
            subpageSince = Date()
            refresh()
            return
        }
        if !menu.isEmpty { menu = []; refresh() }   // an item of the second row: do it and go back
        switch a.effect {
        case .menu:
            break
        case .deleteWorktree:
            askDelete()
        case .dictate:
            dictate()
        case .search:
            // Orca's own menu item; if its menus cannot be read, the shortcut a new Orca profile has for it.
            typing { if !OrcaMenu.openSearch(), let chord = parseChord("cmd+k") { post(chord) } }
        case .keys(let keys):
            press(keys)
        case .type(let text, let enter):
            // In a terminal the text goes straight to its shell through Orca. Anywhere else it is typed.
            if snapshot.focus.kind == .terminal, let handle = snapshot.focus.terminal {
                run { orca(["terminal", "send", "--terminal", handle, "--text", text] + (enter ? ["--enter"] : [])) != nil ? nil : (tr("No se pudo enviar al terminal", "Could not send it to the terminal"), Palette.waiting) }
            } else {
                typing { typeText(text, enter: enter) }
            }
        case .orca(let template):
            var args = template
            if args.contains(where: { $0.contains("{worktree}") }) {
                guard let wt = snapshot.activeWorktree else { view.toast(tr("Abre primero un worktree en Orca", "Open a worktree in Orca first"), color: Palette.waiting, seconds: 2.5); return }
                args = args.map { $0.replacingOccurrences(of: "{worktree}", with: wt) }
            }
            if args.contains(where: { $0.contains("{agent}") }) {
                guard let agent = defaultAgent else { view.toast(tr("Orca no dice qué agente usar por defecto", "Orca does not say which agent is the default"), color: Palette.waiting, seconds: 2.5); return }
                args = args.map { $0.replacingOccurrences(of: "{agent}", with: agent) }
            }
            view.toast(a.title + "…")
            activateOrca()
            run {
                guard let r = orca(args) else { return (tr("No se pudo: \(a.title)", "Could not: \(a.title)"), Palette.waiting) }
                return (r["opened"] as? [Any])?.isEmpty == true ? (tr("Este worktree no tiene cambios", "This worktree has no changes"), .white) : nil
            }
        case .shell(let command):
            view.toast(a.title + "…")
            let folder = snapshot.activePath
            q.async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/zsh")
                p.arguments = ["-lc", command]
                if let folder = folder { p.currentDirectoryURL = URL(fileURLWithPath: folder) }
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { log("shell \(a.id): \(error.localizedDescription)") }
            }
        }
    }

    /// Step one of deleting the worktree on screen: say which one and what goes with it, and ask.
    func askDelete() {
        guard let worktree = snapshot.activeWorktree, !snapshot.activeIsMain else { return }
        let name = snapshot.activeName, path = snapshot.activePath
        q.async {
            // What `git worktree remove` refuses to throw away without being forced: changed and untracked files.
            var changes: Int?
            if let path = path, self.mock == nil, FileManager.default.fileExists(atPath: path) {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                p.arguments = ["-C", path, "status", "--porcelain"]
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                if (try? p.run()) != nil {
                    let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    p.waitUntilExit()
                    if p.terminationStatus == 0 { changes = text.split(separator: "\n").count }
                }
            }
            DispatchQueue.main.async {
                self.deleting = (worktree, DeleteQuestion(name: name, changes: changes))
                self.deletingSince = Date()
                self.refresh()
            }
        }
    }

    /// Step two. Orca removes the worktree and stops what runs in it; the branch stays. It is forced only when
    /// the question said how many changed files go with it.
    func confirmDelete() {
        guard let d = deleting else { return }
        deleting = nil
        view.toast(tr("Eliminando \(d.question.name)…", "Deleting \(d.question.name)…"))
        refresh()
        guard mock == nil else { return }
        run {
            let force = (d.question.changes ?? 0) > 0
            let r = orcaResult(["worktree", "rm", "--worktree", d.worktree] + (force ? ["--force"] : []), timeout: 60)
            if r.result != nil { return (tr("Worktree eliminado", "Worktree deleted"), Palette.done) }
            return (tr("No se eliminó: \(r.error ?? "elimínalo desde Orca")", "Not deleted: \(r.error ?? "delete it in Orca")"), Palette.waiting)
        }
    }

    func cancelDelete() {
        deleting = nil
        refresh()
    }

    func dictate() { press("cmd+e") }            // Orca's dictation shortcut: starts and stops it
    func cancelDictation() { press("escape") }   // Esc while dictating discards it
    func sendDictation() { press("return") }     // Return while dictating finishes it and sends the message

    func toggleAgents() {
        showingAgents.toggle()
        subpageSince = Date()
        refresh()
    }

    /// ‹ on the full-width bar makes room for the Control Strip (volume, brightness); the arrows on the
    /// shorter bar take the whole strip back. The bar itself never goes away.
    func toggleWidth() {
        Prefs.fullWidth.toggle()
        refresh()
    }

    func openOrca() {
        view.toast(tr("Abriendo Orca…", "Opening Orca…"))
        guard let url = orcaAppURL else { view.toast(tr("No encuentro Orca.app", "Cannot find Orca.app"), color: Palette.waiting, seconds: 3); return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: c)
    }

    /// Types an Orca shortcut such as "cmd+k". Orca has no CLI command for these, and macOS only lets an app
    /// with the Accessibility permission post keystrokes.
    func press(_ keys: String) {
        guard let chord = parseChord(keys) else { view.toast(tr("Atajo no válido: \(keys)", "Not a valid shortcut: \(keys)"), color: Palette.waiting, seconds: 2.5); return }
        typing { post(chord) }
    }

    /// Runs `work` (which posts key events) once Orca is the app that will receive them.
    func typing(_ work: @escaping () -> Void) {
        guard AXIsProcessTrusted() else { log("keys: no Accessibility permission"); requestAccessibility(); return }
        if orcaFront { q.async(execute: work) }
        else { activateOrca(); q.asyncAfter(deadline: .now() + 0.45, execute: work) }
    }

    /// macOS shows its own dialog only the first time, and never when the app is already listed (for example
    /// switched on for an older build it no longer recognises), so always open the Accessibility list as well.
    func requestAccessibility() {
        view.toast(tr("Falta permiso de Accesibilidad: actívalo para «Orca Touch Bar» en Ajustes", "Accessibility permission needed: allow “Orca Touch Bar” in Settings"), color: Palette.waiting, seconds: 5)
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        waitingForAccessibility = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if !AXIsProcessTrusted(), let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(u)
            }
        }
    }

    // MARK: menu bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ sel: Selector?, on: Bool = false) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            menu.addItem(i)
        }
        let w = snapshot.waiting.count, k = snapshot.agents.filter { $0.kind == .working }.count
        let needs = tr("\(w) te \(w > 1 ? "necesitan" : "necesita")", "\(w) \(w > 1 ? "need" : "needs") you")
        let status = !orcaRunning ? tr("Orca está cerrado", "Orca is closed") : !snapshot.online ? tr("Orca no responde", "Orca is not answering")
            : w + k == 0 ? tr("Orca: sin agentes trabajando", "Orca: no agents working")
            : "Orca: " + [w > 0 ? needs : nil, k > 0 ? tr("\(k) trabajando", "\(k) working") : nil].compactMap { $0 }.joined(separator: " · ")
        add(status, nil)
        menu.addItem(.separator())
        add(presented ? tr("Ocultar la barra", "Hide the bar") : tr("Mostrar la barra ahora", "Show the bar now"), #selector(trayTapped))
        menu.addItem(.separator())
        add(tr("Diseño contextual (sigue lo que tienes en pantalla)", "Contextual layout (follows what is on screen)"), #selector(useContextual), on: Prefs.contextual)
        add(tr("Diseño clásico (agentes y botones fijos)", "Classic layout (agents and fixed buttons)"), #selector(useClassic), on: !Prefs.contextual)
        add(tr("Editar botones (config.json)…", "Edit buttons (config.json)…"), #selector(editConfig))
        menu.addItem(.separator())
        add(tr("Mostrar al entrar en Orca", "Show when Orca becomes active"), #selector(toggleAutoShow), on: Prefs.autoShow)
        add(tr("Ancho completo (sin volumen ni brillo al lado)", "Full width (no volume or brightness beside it)"), #selector(toggleFullWidth), on: Prefs.fullWidth)
        add(tr("Avisar en otras apps si un agente te necesita", "Alert in other apps when an agent needs you"), #selector(toggleAlertEverywhere), on: Prefs.alertEverywhere)
        add(tr("Icono de Orca en el Control Strip", "Orca icon in the Control Strip"), #selector(toggleTray), on: Prefs.trayIcon)
        menu.addItem(.separator())
        add(tr("Mantener siempre abierta (y abrir al iniciar sesión)", "Keep it running (and open at login)"), isInstalledCopy ? #selector(toggleLogin) : nil, on: isInstalledCopy && Launchd.installed)
        add(tr("Permiso de Accesibilidad (dictado y atajos)", "Accessibility permission (dictation and shortcuts)"), #selector(openAccessibility), on: AXIsProcessTrusted())
        menu.addItem(.separator())
        add(tr("Salir de Orca Touch Bar", "Quit Orca Touch Bar"), #selector(quit))
    }

    @objc func toggleAutoShow() { Prefs.autoShow.toggle(); refresh() }
    @objc func useContextual() { Prefs.contextual = true; showingAgents = false; refresh() }
    @objc func useClassic() { Prefs.contextual = false; showingAgents = false; refresh() }
    @objc func editConfig() { Config.createIfMissing(); NSWorkspace.shared.open(Config.url) }
    @objc func toggleFullWidth() { Prefs.fullWidth.toggle(); refresh() }
    @objc func toggleAlertEverywhere() { Prefs.alertEverywhere.toggle(); refresh() }
    @objc func toggleTray() { Prefs.trayIcon.toggle(); SystemBar.setTrayVisible(trayID, Prefs.trayIcon) }
    @objc func openAccessibility() {
        if AXIsProcessTrusted() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
        else { requestAccessibility() }
    }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func toggleLogin() {
        Prefs.openAtLogin.toggle()
        if !Prefs.openAtLogin {
            Launchd.remove()
            log("launchd agent: removed")
        } else if !Launchd.start() {
            log("launchd agent: launchd would not take it; allow the app in System Settings → General → Login Items")
            view.toast(tr("macOS no lo permite: actívala en Ajustes → General → Ítems de inicio", "macOS will not allow it: switch it on in Settings → General → Login Items"), color: Palette.waiting, seconds: 5)
        } else if !Launchd.isJob {
            NSApp.terminate(nil)   // launchd's copy takes over
        }
    }

    var isInstalledCopy: Bool { installedCopy }
}

/// Only the installed copy sets itself up with launchd: a build run from the project folder must not.
let installedCopy = Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.contains("/Applications/")

/// Other running copies of the app, as process ids.
func otherCopies() -> [pid_t] {
    guard let id = Bundle.main.bundleIdentifier else { return [] }
    return NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier)
        .filter { $0 != ProcessInfo.processInfo.processIdentifier }
}

// One copy at a time: a second one would fight the first for the Touch Bar. The copy that stays is launchd's.
do {
    let env = ProcessInfo.processInfo.environment
    let others = otherCopies()
    // Installed by the Orca plugin and its worker is not there (launchd starts the app at login, before Orca):
    // nothing to do until the plugin opens the app again.
    if installedCopy, env["OTB_MOCK"] == nil, env["OTB_FORCE"] == nil, PluginOwner.managed, !PluginOwner.alive {
        // At login Orca is often reopened seconds later. Wait for it: launchd holds back for 10 s the next
        // start of a job that has just exited at once.
        if Launchd.isJob { for _ in 0..<24 where !PluginOwner.alive && !PluginOwner.removed { usleep(500_000) } }
        if !PluginOwner.alive {
            if PluginOwner.removed { Launchd.remove() }
            exit(0)
        }
    }
    if Launchd.isJob {
        // A copy opened by hand has just set this one up and is quitting: give it a moment to go.
        for _ in 0..<50 where others.contains(where: { kill($0, 0) == 0 }) { usleep(100_000) }
        if others.contains(where: { kill($0, 0) == 0 }) { exit(0) }
    } else if installedCopy, env["OTB_MOCK"] == nil, env["OTB_FORCE"] == nil, Prefs.openAtLogin {
        if Launchd.start() { exit(0) }
        log("launchd would not take the app (allow it in System Settings → General → Login Items); running without it")
        if !others.isEmpty { exit(0) }
    } else if !others.isEmpty {
        exit(0)
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
