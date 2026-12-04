import Foundation

/// Manages the user-level macOS LaunchAgent (`~/Library/LaunchAgents/com.netsayac.app.plist`)
/// so NetSayaç starts automatically in the background when the Mac boots/logs in.
/// Requires no root privileges and no paid Apple Developer certificate.
public enum LaunchAgentManager {
    public static let label = "com.netsayac.app"

    public static func defaultPlistURL() -> URL {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    public static func isEnabled(plistURL: URL = defaultPlistURL()) -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    /// Generates the property list dictionary for the LaunchAgent.
    public static func plistDictionary(executablePath: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executablePath, "--background"],
            "RunAtLoad": true,
            "KeepAlive": [
                "SuccessfulExit": false
            ],
            "ProcessType": "Background",
            "LimitLoadToSessionType": "Aqua"
        ]
    }

    /// Installs the LaunchAgent plist pointing to `executablePath` (defaults to current running binary).
    public static func enable(
        executablePath: String? = nil,
        plistURL: URL = defaultPlistURL()
    ) throws {
        let resolvedExec = executablePath ?? currentExecutablePath()
        let dir = plistURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let dict = plistDictionary(executablePath: resolvedExec)
        let data = try PropertyListSerialization.data(
            fromPropertyList: dict,
            format: .xml,
            options: 0
        )
        try data.write(to: plistURL, options: .atomic)
    }

    /// Removes the LaunchAgent plist so the app no longer launches automatically on login.
    public static func disable(plistURL: URL = defaultPlistURL()) throws {
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    public static func currentExecutablePath() -> String {
        if let bundleExec = Bundle.main.executablePath, !bundleExec.isEmpty {
            return bundleExec
        }
        return CommandLine.arguments.first ?? "/Applications/NetSayac.app/Contents/MacOS/NetSayac"
    }
}
