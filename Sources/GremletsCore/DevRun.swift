/// A build run straight out of the build folder has no name of its own, so it would share the installed app's files.
public enum DevRun {
    public static func refuses(bundleID: String?, ownHome: Bool, installedIsRunning: Bool) -> Bool {
        bundleID == nil && !ownHome && installedIsRunning
    }
}
