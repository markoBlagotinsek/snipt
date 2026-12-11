import AppKit
import Carbon.HIToolbox

/// The shortcuts offered in the menu.
enum Shortcut: String, CaseIterable {
    case cmdShiftS, cmdShift2, optShiftS, ctrlShift4

    var title: String {
        switch self {
        case .cmdShiftS: return "⌘⇧S"
        case .cmdShift2: return "⌘⇧2"
        case .optShiftS: return "⌥⇧S"
        case .ctrlShift4: return "⌃⇧4"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .cmdShiftS, .optShiftS: return UInt32(kVK_ANSI_S)
        case .cmdShift2: return UInt32(kVK_ANSI_2)
        case .ctrlShift4: return UInt32(kVK_ANSI_4)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .cmdShiftS, .cmdShift2: return UInt32(cmdKey | shiftKey)
        case .optShiftS: return UInt32(optionKey | shiftKey)
        case .ctrlShift4: return UInt32(controlKey | shiftKey)
        }
    }

    /// For showing the shortcut next to the menu item.
    var keyEquivalent: String {
        switch self {
        case .cmdShiftS, .optShiftS: return "s"
        case .cmdShift2: return "2"
        case .ctrlShift4: return "4"
        }
    }

    var menuModifiers: NSEvent.ModifierFlags {
        switch self {
        case .cmdShiftS, .cmdShift2: return [.command, .shift]
        case .optShiftS: return [.option, .shift]
        case .ctrlShift4: return [.control, .shift]
        }
    }

    static var current: Shortcut {
        Shortcut(rawValue: UserDefaults.standard.string(forKey: "shortcut") ?? "") ?? .cmdShiftS
    }
}

/// System-wide hotkey through Carbon's RegisterEventHotKey: needs no Accessibility permission.
@MainActor
final class Hotkey {
    static let shared = Hotkey()
    var onPress: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    func register(_ shortcut: Shortcut) {
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { Hotkey.shared.onPress?() } }
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalled = true
        }
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        let id = EventHotKeyID(signature: OSType(0x534E_5054) /* SNPT */, id: 1)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("Snipt: couldn't register hotkey \(shortcut.title) (\(status))") }
    }
}
