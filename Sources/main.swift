import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ note: Notification) {
        guard AppMover.ensureInApplications() else { return }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = AppIcon.menuBarImage()
        statusItem.button?.setAccessibilityLabel("Snipt")
        statusItem.button?.toolTip = "Snipt"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        Hotkey.shared.onPress = { Capturer.shared.start() }
        Hotkey.shared.register(Shortcut.current)

        // Ask for Screen Recording once per launch; the menu offers a way to grant it later.
        if !Permission.hasScreenAccess { CGRequestScreenCaptureAccess() }
        // With permission, fetch the display list now so the first capture starts instantly.
        Capturer.shared.prewarm()

        // Launch at login is on by default: register once on first run; the menu toggle can turn it off.
        if !UserDefaults.standard.bool(forKey: "didSetupLoginItem.Snipt") {
            do {
                try? SMAppService.mainApp.unregister()
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: "didSetupLoginItem.Snipt")
            } catch {
                NSLog("Snipt: couldn't register login item: \(error.localizedDescription)")
            }
        }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        let header = NSMenuItem(title: "Snipt \(version)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        let shortcut = Shortcut.current
        let capture = item("Capture Region", #selector(capture), on: false, key: shortcut.keyEquivalent)
        capture.keyEquivalentModifierMask = shortcut.modifiers
        menu.addItem(capture)
        menu.addItem(.separator())

        let keys = NSMenu()
        for (n, s) in Shortcut.presets.enumerated() {
            let i = item(s.title, #selector(setShortcut(_:)), on: s == shortcut)
            i.tag = n
            keys.addItem(i)
        }
        if !Shortcut.presets.contains(shortcut) {
            keys.addItem(item("\(shortcut.title) (custom)", #selector(keepCurrent), on: true))
        }
        keys.addItem(.separator())
        keys.addItem(item("Record Custom Shortcut…", #selector(recordShortcut), on: false))
        let keysItem = NSMenuItem(title: "Shortcut: \(shortcut.title)", action: nil, keyEquivalent: "")
        keysItem.submenu = keys
        menu.addItem(keysItem)

        let folder = NSMenu()
        let path = NSMenuItem(title: (Settings.saveFolder.path as NSString).abbreviatingWithTildeInPath, action: nil, keyEquivalent: "")
        path.isEnabled = false
        folder.addItem(path)
        folder.addItem(.separator())
        folder.addItem(item("Open in Finder", #selector(openFolder), on: false))
        folder.addItem(.separator())
        folder.addItem(item(Settings.systemFolder != nil ? "Same as macOS Screenshots" : "Pictures/Screenshots (default)",
                            #selector(resetFolder), on: Settings.usesDefaultFolder))
        if !Settings.usesDefaultFolder {
            folder.addItem(item(Settings.saveFolder.lastPathComponent, #selector(keepCurrent), on: true))
        }
        folder.addItem(.separator())
        folder.addItem(item("Choose Folder…", #selector(chooseFolder), on: false))
        let folderItem = NSMenuItem(title: "Save to: \(Settings.saveFolder.lastPathComponent)", action: nil, keyEquivalent: "")
        folderItem.submenu = folder
        menu.addItem(folderItem)

        let names = NSMenu()
        let current = Settings.namePattern
        var isPreset = false
        for format in Settings.namePatterns {
            let i = item(Settings.fileName(format) + ".png", #selector(setPattern(_:)), on: format == current)
            i.representedObject = format
            names.addItem(i)
            if format == current { isPreset = true }
        }
        if !isPreset {
            names.addItem(item("\(Settings.fileName(current)).png (custom)", #selector(keepCurrent), on: true))
        }
        names.addItem(.separator())
        names.addItem(item("Custom Pattern…", #selector(customPattern), on: false))
        let namesItem = NSMenuItem(title: "File Name", action: nil, keyEquivalent: "")
        namesItem.submenu = names
        menu.addItem(namesItem)

        menu.addItem(.separator())
        menu.addItem(item("Copy to Clipboard", #selector(toggleClipboard), on: Settings.copyToClipboard))
        menu.addItem(item("Show Confirmation", #selector(toggleToast), on: Settings.showToast))
        let login = item("Launch at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        if SMAppService.mainApp.status == .requiresApproval {
            login.title = "Launch at Login (needs approval in System Settings…)"
            login.state = .mixed
        }
        menu.addItem(login)
        menu.addItem(.separator())

        if !Permission.hasScreenAccess {
            menu.addItem(item("Grant Screen Recording…", #selector(openScreen), on: false))
            let hint = NSMenuItem(title: "Drag Snipt from the Finder window into the list, then switch it on", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
            menu.addItem(item("Restart Snipt (after granting permission)", #selector(restart), on: false))
            menu.addItem(.separator())
        }
        menu.addItem(item("Quit Snipt", #selector(quit), on: false, key: "q"))
    }

    private func item(_ title: String, _ sel: Selector, on: Bool, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    @objc private func capture() {
        // Let the menu close before the screen is frozen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { Capturer.shared.start() }
    }

    /// The ticked "custom" items: already in use, so choosing them changes nothing.
    @objc private func keepCurrent() {}

    @objc private func setShortcut(_ sender: NSMenuItem) {
        apply(Shortcut.presets[sender.tag])
    }

    @objc private func recordShortcut() {
        ShortcutRecorder.shared.record { [weak self] s in
            guard let s else { Hotkey.shared.register(Shortcut.current); return }   // cancelled: keep the old one
            self?.apply(s)
        }
    }

    /// Switches to `s`, or keeps the old shortcut and explains if macOS won't take it.
    private func apply(_ s: Shortcut) {
        if Hotkey.shared.register(s) {
            Shortcut.current = s
        } else {
            Hotkey.shared.register(Shortcut.current)
            let a = NSAlert()
            a.messageText = "\(s.title) can't be used"
            a.informativeText = "macOS won't let Snipt use it. Snipt keeps \(Shortcut.current.title)."
            NSApp.activate()
            a.runModal()
        }
    }

    @objc private func openFolder() {
        try? FileManager.default.createDirectory(at: Settings.saveFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Settings.saveFolder)
    }

    @objc private func chooseFolder() {
        if let url = Settings.pickFolder() { Settings.saveFolder = url }
    }

    @objc private func resetFolder() { UserDefaults.standard.removeObject(forKey: "saveFolder") }

    @objc private func setPattern(_ sender: NSMenuItem) {
        if let f = sender.representedObject as? String { Settings.namePattern = f }
    }

    @objc private func customPattern() {
        let a = NSAlert()
        a.messageText = "File name pattern"
        a.informativeText = "Date and time codes: yyyy year, MM month, dd day, HH hour, mm minute, ss second. Put plain words in single quotes, e.g. 'Shot' yyyy-MM-dd HH.mm.ss"
        let field = NSTextField(string: Settings.namePattern)
        let preview = NSTextField(labelWithString: "")
        preview.textColor = .secondaryLabelColor
        preview.lineBreakMode = .byTruncatingMiddle
        let previewer = PatternPreview(label: preview)
        field.delegate = previewer
        previewer.update(field.stringValue)
        let stack = NSStackView(views: [field, preview])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 300, height: 48)
        field.widthAnchor.constraint(equalToConstant: 300).isActive = true
        preview.widthAnchor.constraint(equalToConstant: 300).isActive = true
        a.accessoryView = stack
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        NSApp.activate()
        a.window.initialFirstResponder = field
        if a.runModal() == .alertFirstButtonReturn {
            let v = field.stringValue.trimmingCharacters(in: .whitespaces)
            if !v.isEmpty { Settings.namePattern = v }
        }
        _ = previewer   // the field's delegate is weak: keep it alive until the alert closes
    }

    @objc private func toggleClipboard() { Settings.copyToClipboard.toggle() }
    @objc private func toggleToast() { Settings.showToast.toggle() }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        // macOS can hold a registered login item until the user allows it in Login Items.
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems(); return }
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSApp.activate()   // accessory app: otherwise the alert can open behind other windows
            let a = NSAlert(); a.messageText = "Couldn't change Launch at Login"; a.informativeText = error.localizedDescription; a.runModal()
        }
    }

    @objc private func openScreen() { Permission.openScreenRecordingSettings() }

    @objc private func restart() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"\(path)\""]
        try? task.run()
        NSApp.terminate(nil)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// Shows the file name a pattern produces, live while it's typed.
@MainActor
final class PatternPreview: NSObject, NSTextFieldDelegate {
    let label: NSTextField
    init(label: NSTextField) { self.label = label }

    func update(_ pattern: String) {
        let p = pattern.trimmingCharacters(in: .whitespaces)
        label.stringValue = p.isEmpty ? "Example: —" : "Example: \(Settings.fileName(p)).png"
    }

    func controlTextDidChange(_ note: Notification) {
        if let field = note.object as? NSTextField { update(field.stringValue) }
    }
}

// Build-time helper: `Snipt --render-icon <dir>` writes the PNGs for AppIcon.iconset.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-icon" {
    let dir = URL(fileURLWithPath: CommandLine.arguments[2])
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            try? AppIcon.renderAppIcon(px: base * scale)?.write(to: dir.appendingPathComponent(name))
        }
    }
    exit(0)
}

// Maintenance helper: `Snipt --unregister-login-item` removes this app's login item and exits.
if CommandLine.arguments.contains("--unregister-login-item") {
    do { try SMAppService.mainApp.unregister(); print("login item removed") }
    catch { print("unregister failed: \(error.localizedDescription)") }
    exit(0)
}

// Only one copy runs at a time (e.g. login item firing while one is already open). A copy opened from
// elsewhere (a new version on a disk image) carries on, so AppMover can offer to replace the running one.
if MainActor.assumeIsolated({ AppMover.isInstalled }), let me = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: me)
       .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    exit(0)
}

Settings.registerDefaults()

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
