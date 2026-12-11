import AppKit

/// User settings, stored in UserDefaults.
enum Settings {
    static let namePatterns: [(title: String, format: String)] = [
        ("Snipt 2026-12-11 at 14.05.09", "'Snipt' yyyy-MM-dd 'at' HH.mm.ss"),
        ("2026-12-11_14-05-09", "yyyy-MM-dd_HH-mm-ss"),
        ("Screenshot 20261211-140509", "'Screenshot' yyyyMMdd-HHmmss"),
    ]

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            "copyToClipboard": true,
            "showToast": true,
            "namePattern": namePatterns[0].format,
        ])
    }

    /// The folder macOS's own screenshots go to (⌘⇧5 → Options → Save to), read live.
    static var systemFolder: URL? {
        guard let p = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !p.isEmpty
        else { return nil }
        return URL(fileURLWithPath: (p as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Used when no folder was chosen: the macOS screenshot folder, else ~/Pictures/Screenshots.
    static var defaultFolder: URL {
        systemFolder ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Screenshots", isDirectory: true)
    }

    /// True while Snipt follows the default (no folder chosen in the menu).
    static var usesDefaultFolder: Bool { UserDefaults.standard.string(forKey: "saveFolder") == nil }

    static var saveFolder: URL {
        get {
            if let p = UserDefaults.standard.string(forKey: "saveFolder") { return URL(fileURLWithPath: p, isDirectory: true) }
            return defaultFolder
        }
        set { UserDefaults.standard.set(newValue.path, forKey: "saveFolder") }
    }

    /// Asks for a folder to save screenshots in; nil if cancelled.
    @MainActor static func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.directoryURL = saveFolder
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

    static var namePattern: String {
        get { UserDefaults.standard.string(forKey: "namePattern") ?? namePatterns[0].format }
        set { UserDefaults.standard.set(newValue, forKey: "namePattern") }
    }

    static var copyToClipboard: Bool {
        get { UserDefaults.standard.bool(forKey: "copyToClipboard") }
        set { UserDefaults.standard.set(newValue, forKey: "copyToClipboard") }
    }

    static var showToast: Bool {
        get { UserDefaults.standard.bool(forKey: "showToast") }
        set { UserDefaults.standard.set(newValue, forKey: "showToast") }
    }

    /// File name (without extension) for `date` using a DateFormatter pattern.
    static func fileName(_ pattern: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        let name = f.string(from: date)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: ".")
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Snipt" : name
    }

    /// A PNG path in the save folder (created if missing) that doesn't exist yet.
    static func nextFileURL() throws -> URL {
        let dir = saveFolder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = fileName(namePattern)
        var url = dir.appendingPathComponent(base).appendingPathExtension("png")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) (\(n))").appendingPathExtension("png")
            n += 1
        }
        return url
    }
}

enum Permission {
    /// Whether Screen Recording is granted, checked live and without ever prompting.
    /// `CGPreflightScreenCaptureAccess()` keeps its first answer for the whole process, so after the
    /// user grants access we also look at other apps' window titles, which macOS only reveals then.
    /// Once granted, the answer is kept: macOS asks the user to restart the app if access is removed.
    static var hasScreenAccess: Bool {
        if granted { return true }
        granted = checkScreenAccess()
        return granted
    }
    nonisolated(unsafe) private static var granted = false

    private static func checkScreenAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        let me = getpid()
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                       as? [[String: Any]]) ?? []
        return windows.contains { w in
            (w[kCGWindowOwnerPID as String] as? pid_t) != me
                && (w[kCGWindowLayer as String] as? Int) == 0
                && !((w[kCGWindowName as String] as? String) ?? "").isEmpty
        }
    }

    /// Opens Privacy & Security → Screen Recording and, next to it, a Finder window with this app
    /// selected, so it can be dragged into the list (macOS won't always list a self-signed app).
    static func openScreenRecordingSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }
}
