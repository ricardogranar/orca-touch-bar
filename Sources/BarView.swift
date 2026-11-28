// What is drawn on the Touch Bar: one view as wide as the strip, showing one of these layouts.
//   contextual  new worktree, agent and terminal · buttons for what is on screen · status · dictation   (the default)
//   menu        a second row opened by a button, for a config that groups buttons behind one
//   classic     agent pills on the left, the same buttons everywhere on the right
//   agents      the agent pills alone, opened from the contextual bar's status button
//   attention   an agent needs you: what it asks, and Sí / No / Ver
//   confirm     the trash can was tapped: which worktree goes, what is lost with it, and ✕ / Delete
//   offline     Orca is closed or not answering
// Layouts are rebuilt only when their structure changes. Text that changes while an agent works is written
// into the existing views, so a button is never replaced under the finger that is pressing it.
import AppKit

enum Palette {
    static let waiting = NSColor(srgbRed: 0.98, green: 0.75, blue: 0.14, alpha: 1)   // Orca's dark tokens
    static let working = NSColor(srgbRed: 0.38, green: 0.65, blue: 0.98, alpha: 1)
    static let done = NSColor(srgbRed: 0.20, green: 0.83, blue: 0.60, alpha: 1)
    static let idle = NSColor(srgbRed: 0.62, green: 0.62, blue: 0.65, alpha: 1)
    static let recording = NSColor(srgbRed: 0.70, green: 0.15, blue: 0.12, alpha: 1)
    static let danger = NSColor(srgbRed: 0.97, green: 0.44, blue: 0.44, alpha: 1)
    static func color(_ k: Kind) -> NSColor { [waiting, working, done, idle][k.rawValue] }
}

struct BarModel: Equatable {
    var orcaRunning = false
    var snapshot = Snapshot()
    var attention: Agent?      // the waiting agent the bar is asking about
    var moreWaiting = 0        // others waiting behind it
    var wide = true            // the whole strip (1004 pt); false = beside the Control Strip (~620 pt)
    var recording = false      // Orca's dictation has the microphone
    var contextual = true      // false = the classic layout
    var showingAgents = false  // contextual: the agent list is open
    var buttons: [BarAction] = []   // the buttons for what is on screen (contextual) or the fixed set (classic)
    var trash: BarAction?           // deletes the worktree on screen; nil when it cannot be deleted
    var menu: [BarAction] = []      // the open second row; empty when none is open
    var deleting: DeleteQuestion?   // the trash can was tapped and the bar is asking
}

/// "Delete this worktree?", as the bar asks it.
struct DeleteQuestion: Equatable {
    var name = ""
    /// Files with changes that are not committed, which go with the worktree; nil when they could not be counted.
    var changes: Int?
}

protocol BarActions: AnyObject {
    func jump(to a: Agent)
    func answer(_ a: Agent, yes: Bool)
    func later(_ a: Agent)
    func nextWaiting(after a: Agent)
    func perform(_ a: BarAction)
    func dictate()
    func cancelDictation()
    func sendDictation()
    func toggleAgents()
    func closeMenu()
    func confirmDelete()
    func cancelDelete()
    func toggleWidth()
    func openOrca()
}

class TBButton: NSButton {
    var onTap: (() -> Void)?
    @objc func fire() { onTap?() }
}

/// An SF Symbol as a Touch Bar icon. `badge` puts a small second symbol on its top right corner, so that a
/// terminal with a plus reads as "new terminal" without a word.
private func symbol(_ name: String, size: CGFloat = 15, badge: String? = nil) -> NSImage? {
    // macOS 11 knows this one by the name it had before it was renamed.
    let older = ["plus.forwardslash.minus": "plus.slash.minus"]
    guard let base = (NSImage(systemSymbolName: name, accessibilityDescription: nil)
        ?? older[name].flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) })?
        .withSymbolConfiguration(.init(pointSize: size, weight: .medium)) else { return nil }
    guard let badge = badge, let mark = NSImage(systemSymbolName: badge, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size * 0.6, weight: .heavy)) else { return base }
    let b = base.size, k = mark.size
    let both = NSImage(size: NSSize(width: b.width + k.width * 0.8, height: b.height + k.height * 0.3), flipped: false) { _ in
        base.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
        // Clear a little room around the badge, so it does not run into the icon under it.
        let at = NSPoint(x: b.width - k.width * 0.2, y: b.height - k.height * 0.7)
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        NSBezierPath(ovalIn: NSRect(origin: at, size: k).insetBy(dx: -1.5, dy: -1.5)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        mark.draw(at: at, from: .zero, operation: .sourceOver, fraction: 1)
        return true
    }
    both.isTemplate = true
    return both
}

/// A Touch Bar button. `width` fixes its size; without it the button is as wide as its content, at least `minWidth`.
private func button(_ title: String = "", symbol name: String? = nil, badge: String? = nil, bezel: NSColor? = nil, width: CGFloat? = nil, minWidth: CGFloat = 52,
                    _ tap: @escaping () -> Void) -> TBButton {
    let b = TBButton(title: title, target: nil, action: nil)
    b.target = b
    b.action = #selector(TBButton.fire)
    b.onTap = tap
    if let name = name, let img = symbol(name, badge: badge) {
        b.image = img
        b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
    }
    if let bezel = bezel { b.bezelColor = bezel }
    b.translatesAutoresizingMaskIntoConstraints = false
    if let width = width { b.widthAnchor.constraint(equalToConstant: width).isActive = true }
    else { b.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth).isActive = true }
    b.setContentCompressionResistancePriority(.required, for: .horizontal)
    b.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    return b
}

private func label(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .white) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingTail
    l.maximumNumberOfLines = 1
    l.cell?.usesSingleLineMode = true
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    l.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return l
}

/// Labels laid over a button. Hit testing skips them, so the button underneath gets every touch.
private final class PassThroughStack: NSStackView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One agent: a coloured dot and its name, and under it what it is doing.
final class PillButton: TBButton {
    private let top = label("", size: 11.5)
    private let bottom = label("", size: 10)
    private(set) var agent = Agent()

    static func make(_ tap: @escaping (Agent) -> Void) -> PillButton {
        let b = PillButton(title: "", target: nil, action: nil)
        b.target = b
        b.action = #selector(TBButton.fire)
        b.onTap = { [unowned b] in tap(b.agent) }
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 172).isActive = true
        // A button cannot lay out two lines of title in 30 pt, so the text is a layer of labels on top of an
        // empty button.
        let text = PassThroughStack(views: [b.top, b.bottom])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = -1
        text.translatesAutoresizingMaskIntoConstraints = false
        b.addSubview(text)
        NSLayoutConstraint.activate([text.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 9), text.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -7),
                                     text.centerYAnchor.constraint(equalTo: b.centerYAnchor)])
        return b
    }

    func show(_ a: Agent) {
        guard a != agent else { return }
        agent = a
        let head = NSMutableAttributedString(string: "● ", attributes: [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: Palette.color(a.kind), .baselineOffset: 1.5])
        head.append(NSAttributedString(string: a.title, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: NSColor.white]))
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        head.addAttribute(.paragraphStyle, value: cut, range: NSRange(location: 0, length: head.length))
        top.attributedStringValue = head
        bottom.stringValue = a.subtitle
        bottom.textColor = a.kind == .waiting ? Palette.waiting : NSColor(white: 1, alpha: 0.62)
        bezelColor = a.kind == .waiting ? NSColor(srgbRed: 0.42, green: 0.29, blue: 0.02, alpha: 1)
            : a.active ? NSColor(white: 0.34, alpha: 1)   // the worktree you are looking at
            : nil
    }
}

/// Two lines of text that take whatever width is left. It only informs: touches on it do nothing.
private final class InfoView: NSView {
    private let top = label("", size: 10.5, weight: .semibold)
    private let bottom = label("", size: 13)
    private let dot = NSView()

    init(showsDot: Bool = false) {
        super.init(frame: .zero)
        let col = NSStackView(views: [top, bottom])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 0
        col.translatesAutoresizingMaskIntoConstraints = false
        addSubview(col)
        var lead = leadingAnchor
        var gap: CGFloat = 4
        if showsDot {
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 4
            dot.translatesAutoresizingMaskIntoConstraints = false
            addSubview(dot)
            NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
                                         dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), dot.centerYAnchor.constraint(equalTo: centerYAnchor)])
            lead = dot.trailingAnchor
            gap = 8
        }
        NSLayoutConstraint.activate([col.leadingAnchor.constraint(equalTo: lead, constant: gap), col.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     col.centerYAnchor.constraint(equalTo: centerYAnchor)])
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(top t: String, color: NSColor, bottom b: String) {
        if top.stringValue != t { top.stringValue = t }
        if top.textColor != color { top.textColor = color; dot.layer?.backgroundColor = color.cgColor }
        if bottom.stringValue != b { bottom.stringValue = b }
    }
}

final class BarView: NSView {
    weak var actions: BarActions?
    private(set) var model = BarModel()
    private var widthC: NSLayoutConstraint!
    private let row = NSStackView()
    private var signature = ""
    private weak var host: NSView?
    private weak var pillStack: NSStackView?
    private weak var info: InfoView?
    private weak var status: TBButton?
    private weak var mic: TBButton?
    private var micState = ""
    private var statusState = ""
    private var recordingSince: Date?
    private var toastView: NSView?

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    init(width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        translatesAutoresizingMaskIntoConstraints = false
        widthC = widthAnchor.constraint(equalToConstant: width)
        widthC.isActive = true
        row.orientation = .horizontal
        row.spacing = 8
        row.distribution = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: width

    /// The strip gives the bar 1004 pt at full width and less when the Control Strip is there. AppKit does not
    /// stretch a custom item, so follow the width of the view that hosts items.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        var v = superview
        while let x = v, !String(describing: type(of: x)).contains("TouchBarView") { v = x.superview }
        host = v
        if let v = v {
            v.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(syncWidth), name: NSView.frameDidChangeNotification, object: v)
        }
        syncWidth()
    }

    @objc func syncWidth() {
        guard let w = host?.bounds.width, w > 200, abs(widthC.constant - w) > 0.5 else { return }
        widthC.constant = w
    }

    // MARK: render

    private enum Layout: String { case offline, confirm, attention, menu, agents, recording, contextual, classic }

    private func layout(for m: BarModel) -> Layout {
        if !m.orcaRunning || !m.snapshot.online { return .offline }
        if m.deleting != nil { return .confirm }   // the user has just asked: it comes before an agent's question
        if m.attention != nil { return .attention }
        if !m.menu.isEmpty { return .menu }
        if !m.contextual { return .classic }
        if m.recording { return .recording }
        return m.showingAgents ? .agents : .contextual
    }

    func render(_ m: BarModel) {
        model = m
        let l = layout(for: m)
        var parts = [l.rawValue, "\(m.wide)"]
        switch l {
        case .offline: parts.append("\(m.orcaRunning)")
        case .confirm: if let d = m.deleting { parts += [d.name, "\(d.changes ?? -1)"] }
        case .attention: if let a = m.attention { parts += [a.key, a.title, a.ask, "\(a.canAnswerYesNo)", "\(m.moreWaiting)"] }
        case .classic: parts += ["\(m.snapshot.visible.isEmpty)"] + m.buttons.map(\.id)
        case .contextual: parts += [m.snapshot.focus.kind.rawValue] + m.buttons.map { $0.id + $0.title }
        case .menu: parts += m.menu.map { $0.id + $0.title }
        case .agents, .recording: break
        }
        let sig = parts.joined(separator: "|")
        if sig != signature {
            if touching { return }   // a finger is on a button: change layout on the next tick instead
            signature = sig
            row.arrangedSubviews.forEach { row.removeArrangedSubview($0); $0.removeFromSuperview() }
            row.spacing = 8
            pillStack = nil; info = nil; status = nil; mic = nil
            micState = ""; statusState = ""
            switch l {
            case .offline: buildOffline(m)
            case .confirm: buildConfirm(m.deleting!, m)
            case .attention: buildAttention(m.attention!, m)
            case .classic: buildClassic(m)
            case .menu: buildMenu(m)
            case .agents: buildAgents(m)
            case .recording: buildRecording(m)
            case .contextual: buildContextual(m)
            }
        }
        showAgents(m.snapshot.visible)
        showStatus()
        showFocus()
        paintMic()
    }

    /// True while a button is being pressed.
    private var touching: Bool {
        func any(_ v: NSView) -> Bool { ((v as? NSButton)?.isHighlighted ?? false) || v.subviews.contains(where: any) }
        return any(row)
    }

    // MARK: layouts

    private func buildOffline(_ m: BarModel) {
        let i = InfoView(showsDot: true)
        i.show(top: "ORCA", color: Palette.idle, bottom: m.orcaRunning ? tr("Orca no responde todavía…", "Orca is not answering yet…") : tr("Orca está cerrado", "Orca is closed"))
        row.addArrangedSubview(i)
        row.addArrangedSubview(button(tr("Abrir Orca", "Open Orca"), width: 120) { [weak self] in self?.actions?.openOrca() })
        addWidthToggle(m)
    }

    private func buildAttention(_ a: Agent, _ m: BarModel) {
        let i = InfoView(showsDot: true)
        i.show(top: "\(tr("Te necesita", "Needs you")) · \(a.repo) · \(a.title)".uppercased(), color: Palette.waiting, bottom: a.ask)
        row.addArrangedSubview(i)
        if a.canAnswerYesNo {
            row.addArrangedSubview(button(symbol: "eye", width: 56) { [weak self] in self?.actions?.jump(to: a) })
            row.addArrangedSubview(button("No", width: 72) { [weak self] in self?.actions?.answer(a, yes: false) })
            row.addArrangedSubview(button(tr("Sí", "Yes"), bezel: NSColor(srgbRed: 0.07, green: 0.47, blue: 0.31, alpha: 1), width: 96) { [weak self] in self?.actions?.answer(a, yes: true) })
        } else {
            row.addArrangedSubview(button(m.wide ? tr("Responder en Orca", "Answer in Orca") : tr("Responder", "Answer"), symbol: "arrow.up.forward.app", bezel: NSColor(srgbRed: 0.62, green: 0.42, blue: 0.02, alpha: 1),
                                          width: m.wide ? 190 : 130) { [weak self] in self?.actions?.jump(to: a) })
        }
        if m.moreWaiting > 0 {
            let next = button("+\(m.moreWaiting)", symbol: "chevron.right", width: 64) { [weak self] in self?.actions?.nextWaiting(after: a) }
            next.imagePosition = .imageTrailing
            row.addArrangedSubview(next)
        }
        // "Later": back to the bar; the agent stays amber there until it is answered.
        row.addArrangedSubview(button(symbol: "xmark", width: 44) { [weak self] in self?.actions?.later(a) })
    }

    /// The double check before a worktree is deleted. ✕ comes first and is the bigger target of the two.
    private func buildConfirm(_ d: DeleteQuestion, _ m: BarModel) {
        let i = InfoView(showsDot: true)
        let lost: String
        switch d.changes {
        case nil: lost = tr("No se han podido comprobar sus cambios sin confirmar", "Its uncommitted changes could not be checked")
        case 0: lost = tr("Sin cambios pendientes. La rama se conserva", "No pending changes. The branch is kept")
        case let n?: lost = tr(n == 1 ? "Se pierde 1 archivo con cambios sin confirmar" : "Se pierden \(n) archivos con cambios sin confirmar",
                               n == 1 ? "1 file with uncommitted changes will be lost" : "\(n) files with uncommitted changes will be lost")
        }
        i.show(top: "\(tr("¿Eliminar el worktree?", "Delete the worktree?")) · \(d.name)".uppercased(), color: Palette.danger, bottom: lost)
        row.addArrangedSubview(i)
        row.addArrangedSubview(button(symbol: "xmark", width: m.wide ? 96 : 64) { [weak self] in self?.actions?.cancelDelete() })
        row.addArrangedSubview(button(m.wide ? tr("Eliminar", "Delete") : "", symbol: "trash", bezel: Palette.recording, width: m.wide ? 140 : 64) { [weak self] in self?.actions?.confirmDelete() })
    }

    private func buildClassic(_ m: BarModel) {
        addPills(or: tr("Sin agentes activos", "No active agents"), m)
        // Icons only, so the agents get the space.
        for a in m.buttons.prefix(m.wide ? 5 : 4) {
            let b = actionButton(a, .icon, m)
            if b.title.isEmpty { b.widthAnchor.constraint(equalToConstant: m.wide ? 56 : 48).isActive = true }
            row.addArrangedSubview(b)
        }
        addMic(m)
        addWidthToggle(m)
    }

    private func buildAgents(_ m: BarModel) {
        // ✕, not a back arrow: ‹ already means "make room for the Control Strip" at the other end of the bar.
        row.addArrangedSubview(button(symbol: "xmark", width: 44) { [weak self] in self?.actions?.toggleAgents() })
        addPills(or: tr("Sin agentes activos", "No active agents"), m)
        addMic(m)
        addWidthToggle(m)
    }

    /// Like an app's own Touch Bar, and icons only. The buttons of the tab on screen come first, starting with
    /// the three that open something new, which never move; then the worktree's trash can, the agents and voice.
    private func buildContextual(_ m: BarModel) {
        row.spacing = m.wide ? 8 : 6
        addGroup(Array(m.buttons.prefix(m.wide ? 8 : 6)), .auto, m)
        // At full width there is room to say what is on screen. A terminal has nothing to say.
        if m.wide, m.snapshot.focus.kind != .terminal {
            let i = InfoView()
            i.translatesAutoresizingMaskIntoConstraints = false
            i.widthAnchor.constraint(equalToConstant: 220).isActive = true
            row.addArrangedSubview(i)
            info = i
        }
        if let trash = m.trash {
            row.addArrangedSubview(button(symbol: trash.symbol ?? "trash", width: 44) { [weak self] in self?.actions?.perform(trash) })
        }
        addStatus(m)
        addMic(m)
        addWidthToggle(m)
    }

    /// A second row: its buttons, and ✕ to go back.
    private func buildMenu(_ m: BarModel) {
        row.addArrangedSubview(button(symbol: "xmark", width: 44) { [weak self] in self?.actions?.closeMenu() })
        addGroup(Array(m.menu.prefix(m.wide ? 6 : 4)), .labelled, m)
        addWidthToggle(m)
    }

    /// The buttons in the middle. Icons keep a fixed size; the ones with a name share what is left equally.
    private func addGroup(_ actions: [BarAction], _ style: Label, _ m: BarModel) {
        let buttons = actions.map { actionButton($0, style, m) }
        let named = buttons.filter { !$0.title.isEmpty }
        let group = NSStackView(views: buttons)
        group.orientation = .horizontal
        group.spacing = 8
        group.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if named.isEmpty {
            group.distribution = .fillEqually
        } else {
            group.distribution = .fill
            for b in buttons where b.title.isEmpty { b.widthAnchor.constraint(equalToConstant: m.wide ? 56 : 44).isActive = true }
            for b in named {
                b.setContentHuggingPriority(.defaultLow, for: .horizontal)
                if b !== named[0] { b.widthAnchor.constraint(equalTo: named[0].widthAnchor).isActive = true }
            }
        }
        row.addArrangedSubview(group)
    }

    /// Dictating in the contextual bar: one big stop button with the time, then discard (✕) and send.
    private func buildRecording(_ m: BarModel) {
        addStatus(m)
        let stop = button(symbol: "stop.fill", bezel: Palette.recording) { [weak self] in self?.actions?.dictate() }
        stop.imagePosition = .imageLeading
        stop.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(stop)
        mic = stop
        row.addArrangedSubview(button(symbol: "xmark", width: m.wide ? 72 : 56) { [weak self] in self?.actions?.cancelDictation() })
        row.addArrangedSubview(button(symbol: "paperplane.fill", width: m.wide ? 96 : 68) { [weak self] in self?.actions?.sendDictation() })
        addWidthToggle(m)
    }

    // MARK: pieces

    private enum Label {
        case auto       // the icon alone when it says it all; otherwise the name (with its icon when there is room)
        case labelled   // icon and name: a menu, where the names are the point
        case icon       // icons only: the classic bar, where the agents need the room
    }

    /// A button for an action. Orca's own actions are their icon alone, which keeps the bar the same size in
    /// every language; a button from config.json shows its title unless it asks to be an icon.
    private func actionButton(_ a: BarAction, _ style: Label, _ m: BarModel) -> TBButton {
        let hasImage = a.symbol.flatMap { symbol($0) } != nil
        let iconAlone: Bool
        switch style {
        case .icon: iconAlone = hasImage
        case .labelled: iconAlone = false
        // Beside the Control Strip a long name does not fit its share of the bar; its icon has to do.
        case .auto: iconAlone = hasImage && (a.iconOnly || (!m.wide && a.title.count > 12))
        }
        let showsImage = hasImage && (iconAlone || m.wide || style == .labelled)
        let b = button(iconAlone ? "" : a.title, symbol: showsImage ? a.symbol : nil, badge: a.badge, minWidth: m.wide ? 56 : 44) { [weak self] in self?.actions?.perform(a) }
        if iconAlone { b.toolTip = a.title }
        if case .type = a.effect { b.font = .monospacedSystemFont(ofSize: 13, weight: .regular) }   // reads as a command
        else if !m.wide, !iconAlone { b.font = .systemFont(ofSize: 13) }
        return b
    }

    private func addPills(or empty: String, _ m: BarModel) {
        if m.snapshot.visible.isEmpty {
            let i = InfoView()
            i.show(top: "ORCA", color: Palette.idle, bottom: empty)
            row.addArrangedSubview(i)
            return
        }
        let pills = NSStackView()
        pills.orientation = .horizontal
        pills.spacing = 6
        pills.translatesAutoresizingMaskIntoConstraints = false
        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasHorizontalScroller = false
        sv.horizontalScrollElasticity = .allowed
        sv.verticalScrollElasticity = .none
        sv.documentView = pills
        NSLayoutConstraint.activate([pills.leadingAnchor.constraint(equalTo: sv.contentView.leadingAnchor),
                                     pills.topAnchor.constraint(equalTo: sv.contentView.topAnchor),
                                     pills.bottomAnchor.constraint(equalTo: sv.contentView.bottomAnchor)])
        sv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(sv)
        pillStack = pills
    }

    private func addStatus(_ m: BarModel) {
        let b = button(width: m.wide ? 64 : 56) { [weak self] in self?.actions?.toggleAgents() }
        row.addArrangedSubview(b)
        status = b
    }

    /// The microphone needs no word. It is wider than the other icons because it is the one used most.
    private func addMic(_ m: BarModel) {
        let b = button(symbol: "mic.fill", width: m.wide ? 84 : 60) { [weak self] in self?.actions?.dictate() }
        row.addArrangedSubview(b)
        mic = b
    }

    /// At full width the Control Strip (volume, brightness) is hidden: ‹ makes room for it beside the bar.
    /// Beside the Control Strip, the arrows take the whole strip back. Either way the bar stays.
    private func addWidthToggle(_ m: BarModel) {
        row.addArrangedSubview(button(symbol: m.wide ? "chevron.left" : "arrow.left.and.right", width: m.wide ? 36 : 44) { [weak self] in self?.actions?.toggleWidth() })
    }

    // MARK: in-place updates

    /// Puts the agents in the pills. The pills themselves only change when agents come, go or change order.
    private func showAgents(_ agents: [Agent]) {
        guard let stack = pillStack else { return }
        let pills = stack.arrangedSubviews.compactMap { $0 as? PillButton }
        if pills.map(\.agent.key) != agents.map(\.key) {
            // Mid-tap, keep the pills where they are and only refresh the ones still listed.
            if touching {
                for p in pills { if let a = agents.first(where: { $0.key == p.agent.key }) { p.show(a) } }
                return
            }
            var old = Dictionary(pills.map { ($0.agent.key, $0) }, uniquingKeysWith: { a, _ in a })
            pills.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
            for a in agents {
                let p = old.removeValue(forKey: a.key) ?? PillButton.make { [weak self] in self?.actions?.jump(to: $0) }
                p.show(a)
                stack.addArrangedSubview(p)
            }
            return
        }
        for (p, a) in zip(pills, agents) { p.show(a) }
    }

    /// The status button: the most pressing thing about your agents, in one glyph and a number. Amber ● is
    /// how many need you, blue ◐ how many are working, green ✓ how many finished. Tapping it lists them.
    private func showStatus() {
        guard let status = status else { return }
        let agents = model.snapshot.visible
        let counts: [(String, Int, NSColor)] = [("●", agents.filter { $0.kind == .waiting }.count, Palette.waiting),
                                                ("◐", agents.filter { $0.kind == .working }.count, Palette.working),
                                                ("✓", agents.filter { $0.kind == .done }.count, Palette.done)]
        let top = counts.first { $0.1 > 0 } ?? ("○", 0, Palette.idle)
        let state = "\(top.0)\(top.1)"
        guard state != statusState else { return }
        statusState = state
        let s = NSMutableAttributedString(string: "\(top.0) \(top.1)", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: top.2])
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        s.addAttribute(.paragraphStyle, value: center, range: NSRange(location: 0, length: s.length))
        status.attributedTitle = s
    }

    /// The two lines about what is on screen in Orca.
    private func showFocus() {
        guard let info = info else { return }
        let snap = model.snapshot, f = snap.focus
        switch f.kind {
        case .agent:
            if let a = snap.agents.first(where: { $0.key == f.agentKey }) {
                let state = [tr("Te necesita", "Needs you"), tr("Trabajando", "Working"), tr("Listo", "Done"), tr("En pausa", "Idle")][a.kind.rawValue]
                info.show(top: "\(a.title) · \(state)".uppercased(), color: Palette.color(a.kind), bottom: a.kind == .waiting ? a.ask : a.subtitle)
            } else {
                info.show(top: tr("AGENTE", "AGENT"), color: Palette.idle, bottom: f.title.isEmpty ? "Chat" : f.title)
            }
        case .file: info.show(top: f.isDiff ? tr("CAMBIOS", "CHANGES") : tr("ARCHIVO", "FILE"), color: Palette.idle, bottom: f.title)
        case .browser: info.show(top: tr("NAVEGADOR", "BROWSER"), color: Palette.idle, bottom: f.title)
        case .terminal: info.show(top: "TERMINAL", color: Palette.idle, bottom: f.title)
        case .other: info.show(top: "ORCA", color: Palette.idle, bottom: snap.activeName.isEmpty ? tr("Sin worktree abierto", "No worktree open") : snap.activeName)
        }
    }

    // MARK: dictation

    /// Called twice a second while the bar is up: keeps the recording timer moving.
    func tick() {
        syncWidth()
        paintMic()
    }

    private func paintMic() {
        guard let mic = mic else { return }
        if !model.recording { recordingSince = nil } else if recordingSince == nil { recordingSince = Date() }
        let secs = recordingSince.map { Int(Date().timeIntervalSince($0)) }
        let state = secs.map { "rec\($0)" } ?? "idle"
        guard state != micState else { return }   // touch the button only when what it shows changes
        micState = state
        if let secs = secs {
            let time = String(format: "%d:%02d", secs / 60, secs % 60)
            mic.title = time
            mic.image = symbol("stop.fill", size: 12)
            mic.imagePosition = .imageLeading
            mic.bezelColor = Palette.recording
        } else {
            mic.title = ""
            mic.image = symbol("mic.fill")
            mic.imagePosition = .imageOnly
            mic.bezelColor = nil
        }
    }

    // MARK: toast

    /// A short confirmation over the whole bar ("Aprobado", "Abriendo…", or why something could not be done).
    func toast(_ text: String, color: NSColor = .white, seconds: TimeInterval = 1.1) {
        toastView?.removeFromSuperview()
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        let l = label(text, size: 14, weight: .medium, color: color)
        l.alignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(l)
        addSubview(v)
        NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: leadingAnchor), v.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     v.topAnchor.constraint(equalTo: topAnchor), v.bottomAnchor.constraint(equalTo: bottomAnchor),
                                     l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12), l.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12),
                                     l.centerYAnchor.constraint(equalTo: v.centerYAnchor)])
        toastView = v
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self, weak v] in
            guard let v = v, self?.toastView === v else { return }
            v.removeFromSuperview()
        }
    }
}
