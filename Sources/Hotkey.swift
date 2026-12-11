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

    /// For showing the shortcut next to a menu item; empty for keys a menu can't display.
    var keyEquivalent: String {
        keyName.count == 1 ? keyName.lowercased() : ""
    }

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

    /// The shortcut for a key press, or nil if it can't be a global shortcut
    /// (letters, digits and the like need ⌘, ⌥ or ⌃; function keys may stand alone).
    init?(event: NSEvent) {
        let mods = event.modifierFlags.intersection(Self.relevantModifiers)
        let code = Int(event.keyCode)
        let name = Self.specialKeyNames[code]
            ?? (event.charactersIgnoringModifiers ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let isFunctionKey = Self.functionKeys.contains(code)
        guard isFunctionKey || !mods.intersection([.command, .option, .control]).isEmpty else { return nil }
        self.init(keyCode: UInt32(code), modifiers: mods, keyName: name)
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

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 130),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Snipt Shortcut"
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.delegate = self

        let prompt = NSTextField(labelWithString: "Press the new shortcut")
        prompt.font = .systemFont(ofSize: 13, weight: .semibold)
        prompt.alignment = .center
        prompt.frame = NSRect(x: 10, y: 92, width: 320, height: 18)

        label = NSTextField(labelWithString: Shortcut.current.title)
        label.font = .monospacedSystemFont(ofSize: 22, weight: .medium)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.frame = NSRect(x: 10, y: 52, width: 320, height: 30)

        let hint = NSTextField(labelWithString: "Use ⌘, ⌥ or ⌃ with a key, or a function key. Esc cancels.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.frame = NSRect(x: 10, y: 18, width: 320, height: 16)

        [prompt, label, hint].forEach { w.contentView?.addSubview($0) }
        w.center()
        window = w

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.keyCode == UInt16(kVK_Escape) && event.modifierFlags.intersection(Shortcut.relevantModifiers).isEmpty {
                self.finish(nil)
            } else if let s = Shortcut(event: event) {
                self.finish(s)
            } else {
                self.label.stringValue = "Add ⌘, ⌥ or ⌃"
                NSSound.beep()
            }
            return nil
        }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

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
