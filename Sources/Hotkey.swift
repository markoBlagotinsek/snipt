import AppKit
import Carbon.HIToolbox

/// A key plus modifiers, e.g. ⌘⇧S. Presets are offered in the menu; any other combo can be recorded.
struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags
    /// What the key itself shows as ("S", "2", "F5", "←"…).
    var keyName: String

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    static let presets: [Shortcut] = [
        Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: [.command, .shift], keyName: "S"),
        Shortcut(keyCode: UInt32(kVK_ANSI_2), modifiers: [.command, .shift], keyName: "2"),
        Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: [.option, .shift], keyName: "S"),
        Shortcut(keyCode: UInt32(kVK_ANSI_4), modifiers: [.control, .shift], keyName: "4"),
    ]

    static func == (a: Shortcut, b: Shortcut) -> Bool {
        a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }

    var title: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + keyName
    }

    var carbonModifiers: UInt32 {
        var m = 0
        if modifiers.contains(.command) { m |= cmdKey }
        if modifiers.contains(.shift) { m |= shiftKey }
        if modifiers.contains(.option) { m |= optionKey }
        if modifiers.contains(.control) { m |= controlKey }
        return UInt32(m)
    }

    /// For showing the shortcut next to a menu item (F-keys and arrows included).
    var keyEquivalent: String {
        if let special = Self.menuKeys[Int(keyCode)] { return String(Character(UnicodeScalar(special)!)) }
        return keyName.count == 1 ? keyName.lowercased() : ""
    }

    private static let menuKeys: [Int: Int] = {
        var m: [Int: Int] = [
            kVK_LeftArrow: NSLeftArrowFunctionKey, kVK_RightArrow: NSRightArrowFunctionKey,
            kVK_UpArrow: NSUpArrowFunctionKey, kVK_DownArrow: NSDownArrowFunctionKey,
            kVK_Home: NSHomeFunctionKey, kVK_End: NSEndFunctionKey,
            kVK_PageUp: NSPageUpFunctionKey, kVK_PageDown: NSPageDownFunctionKey,
            kVK_ForwardDelete: NSDeleteFunctionKey, kVK_Delete: 0x08, kVK_Return: 0x0D, kVK_Tab: 0x09, kVK_Space: 0x20,
        ]
        let fKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                     kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (i, code) in fKeys.enumerated() { m[code] = NSF1FunctionKey + i }
        return m
    }()

    // MARK: stored setting

    static var current: Shortcut {
        get {
            let d = UserDefaults.standard
            guard d.object(forKey: "hotkeyCode") != nil, let name = d.string(forKey: "hotkeyName") else { return presets[0] }
            return Shortcut(keyCode: UInt32(d.integer(forKey: "hotkeyCode")),
                            modifiers: NSEvent.ModifierFlags(rawValue: UInt(d.integer(forKey: "hotkeyModifiers"))),
                            keyName: name)
        }
        set {
            let d = UserDefaults.standard
            d.set(Int(newValue.keyCode), forKey: "hotkeyCode")
            d.set(Int(newValue.modifiers.rawValue), forKey: "hotkeyModifiers")
            d.set(newValue.keyName, forKey: "hotkeyName")
        }
    }

    // MARK: from a key event

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// The shortcut for a key press, or why it can't be one. Function keys may stand alone; other
    /// keys need ⌃, or two modifiers, so a shortcut never takes over ⌘C, ⌘V, ⌘Q… or ⌥-typed characters.
    static func from(_ event: NSEvent) -> (shortcut: Shortcut?, problem: String?) {
        let mods = event.modifierFlags.intersection(relevantModifiers)
        let code = Int(event.keyCode)
        // The key's own name, without Shift or Option applied (so ⌘⇧2 shows as 2, not @).
        let name = specialKeyNames[code]
            ?? (event.characters(byApplyingModifiers: []) ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return (nil, "That key can't be used") }
        if !functionKeys.contains(code) {
            if mods.intersection([.command, .option, .control]).isEmpty { return (nil, "Add ⌘, ⌥ or ⌃") }
            if mods == .command { return (nil, "Apps use ⌘\(name) — add ⇧, ⌥ or ⌃") }
            if mods == .option { return (nil, "⌥\(name) types a character — add ⇧, ⌘ or ⌃") }
        }
        return (Shortcut(keyCode: UInt32(code), modifiers: mods, keyName: name), nil)
    }

    private static let functionKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8,
                                                 kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15,
                                                 kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    private static let specialKeyNames: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
}

/// System-wide hotkey through Carbon's RegisterEventHotKey: needs no Accessibility permission.
@MainActor
final class Hotkey {
    static let shared = Hotkey()
    var onPress: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    /// Registers `shortcut` in place of the current one. Returns false if macOS refused it.
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { Hotkey.shared.onPress?() } }
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalled = true
        }
        unregister()
        let id = EventHotKeyID(signature: OSType(0x534E_5054) /* SNPT */, id: 1)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr {
            NSLog("Snipt: couldn't register hotkey \(shortcut.title) (\(status))")
            ref = nil
            return false
        }
        return true
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}

/// A small window that waits for the next key combination and offers it as the new shortcut.
@MainActor
final class ShortcutRecorder: NSObject, NSWindowDelegate {
    static let shared = ShortcutRecorder()
    private var window: NSWindow?
    private var monitor: Any?
    private var label: NSTextField!
    private var onDone: ((Shortcut?) -> Void)?

    func record(_ onDone: @escaping (Shortcut?) -> Void) {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        self.onDone = onDone
        Hotkey.shared.unregister()   // so pressing the current shortcut records it instead of capturing

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 196),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Snipt Shortcut"
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.delegate = self

        let prompt = NSTextField(labelWithString: "Press the new shortcut")
        prompt.font = .systemFont(ofSize: 13, weight: .semibold)
        prompt.alignment = .center

        label = NSTextField(labelWithString: Shortcut.current.title)
        label.font = .monospacedSystemFont(ofSize: 22, weight: .medium)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.setAccessibilityLabel("Current shortcut")

        let hint = NSTextField(wrappingLabelWithString:
            "Use ⌃, or two of ⌘ ⌥ ⇧ ⌃, with a key, or a function key on its own. Combinations macOS keeps for itself, like ⌘Space, can't be recorded.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center

        let reset = NSButton(title: "Use \(Shortcut.presets[0].title)", target: self, action: #selector(useDefault))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelRecording))

        let buttons = NSStackView(views: [reset, cancel])
        buttons.spacing = 12
        let stack = NSStackView(views: [prompt, label, hint, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        hint.preferredMaxLayoutWidth = 340
        w.contentView?.addSubview(stack)
        if let cv = w.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cv.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: cv.trailingAnchor),
                stack.topAnchor.constraint(equalTo: cv.topAnchor),
                stack.bottomAnchor.constraint(equalTo: cv.bottomAnchor),
            ])
        }
        w.center()
        window = w

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.keyCode == UInt16(kVK_Escape) && event.modifierFlags.intersection(Shortcut.relevantModifiers).isEmpty {
                self.finish(nil)
                return nil
            }
            // Tab moves between the buttons; Return/Space press the focused one (no modifier held).
            if [kVK_Return, kVK_Space, kVK_Tab].contains(Int(event.keyCode))
                && event.modifierFlags.intersection(Shortcut.relevantModifiers).isEmpty {
                return event
            }
            let result = Shortcut.from(event)
            if let s = result.shortcut {
                self.finish(s)
            } else if let problem = result.problem {
                self.label.stringValue = problem
                NSAccessibility.post(element: self.label as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: problem,
                                                .priority: NSAccessibilityPriorityLevel.high.rawValue])
                NSSound.beep()
            }
            return nil
        }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(nil)
    }

    @objc private func useDefault() { finish(Shortcut.presets[0]) }
    @objc private func cancelRecording() { finish(nil) }

    private func finish(_ result: Shortcut?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let done = onDone
        onDone = nil
        window?.delegate = nil
        window?.close()
        window = nil
        done?(result)
    }

    func windowWillClose(_ notification: Notification) { finish(nil) }
}
