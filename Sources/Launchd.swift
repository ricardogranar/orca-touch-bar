// Keeps the app running as a launchd agent of the user: started at login, started again if it dies, and with
// launchd's own environment. A copy opened any other way (Finder, `open`, a terminal) registers the agent and
// quits, so the copy that stays is always launchd's.
//
// The environment is the reason this is not a plain login item. `open` hands the caller's environment to the app,
// and tools that tag their processes through it take the app down with them: Orca stops every process that
// carries an agent session's ORCA_PROVIDER_TREE when that session closes, so a copy started from an agent's
// shell disappeared, minutes or hours later, with nothing to start it again.
import AppKit

enum Launchd {
    static let label = "local.orca-touch-bar.agent"
    static let plistURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    private static var domain: String { "gui/\(getuid())" }
    private static var target: String { "\(domain)/\(label)" }

    /// True in the copy launchd started.
    static var isJob: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    /// The agent is set up: launchd starts the app at login and keeps it running.
    static var installed: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    private static var loaded: Bool { launchctl(["print", target]) == 0 }

    /// Sets the agent up for this copy of the app and makes sure launchd is running it.
    /// False when launchd would not take it (background items switched off for the app in System Settings).
    static func start() -> Bool {
        guard let exe = Bundle.main.executablePath, let id = Bundle.main.bundleIdentifier else { return false }
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            // Quitting from the menu (exit 0) stays quit until the next login; anything else is started again.
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": [id],   // listed under the app's name in System Settings → Login Items
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0) else { return false }
        let same = (try? Data(contentsOf: plistURL)) == data
        if !same {
            try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? data.write(to: plistURL, options: .atomic)) != nil else { return false }
        }
        if isJob { return true }   // already the copy launchd runs: the file is all there is to do
        if loaded, same {
            launchctl(["kickstart", target])   // does nothing when it is already running
            return true
        }
        if loaded {
            // Registered for another path (the app was moved): launchd reads the file only when it loads it.
            launchctl(["bootout", target])
            for _ in 0..<30 where loaded { usleep(100_000) }
        }
        return launchctl(["bootstrap", domain, plistURL.path]) == 0
    }

    /// Stops starting the app at login. From launchd's own copy the agent stays loaded until logout, since
    /// unloading it would stop the copy that is asking.
    static func remove() {
        try? FileManager.default.removeItem(at: plistURL)
        if !isJob { launchctl(["bootout", target]) }
    }
}
