// When the app was installed by the Orca plugin (plugin/worker.mjs) it belongs to it: it runs while the plugin's
// worker does and goes away when the plugin is switched off or removed. The worker says it is there in
// plugin.json, next to config.json. Without that file the app was installed by hand (build.sh) and runs as
// it always did.
import AppKit

enum PluginOwner {
    static let url = Config.url.deletingLastPathComponent().appendingPathComponent("plugin.json")

    private static var record: [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// The app was installed by the plugin.
    static var managed: Bool { record != nil }

    /// The plugin's worker is running. It writes its process id when it starts and 0 when it is stopped.
    static var alive: Bool {
        guard let pid = (record?["workerPid"] as? NSNumber)?.int32Value, pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// The worker said it stopped, which is the plugin being switched off, or Orca quitting.
    static var stopped: Bool { (record?["workerPid"] as? NSNumber)?.int32Value == 0 }

    /// The plugin's folder is gone: it was removed from Orca.
    static var removed: Bool {
        guard let dir = record?["pluginDir"] as? String else { return false }
        return !FileManager.default.fileExists(atPath: dir)
    }
}
