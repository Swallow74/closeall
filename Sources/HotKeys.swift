import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32   // Carbon mask

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Nil unless ⌘, ⌥ or ⌃ is held: a bare key as global hotkey would swallow normal typing.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        var mods = 0
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.shift) { mods |= shiftKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(mods))
    }

    init?(stored: String) {
        let parts = stored.split(separator: ":").compactMap { UInt32($0) }
        guard parts.count == 2 else { return nil }
        self.init(keyCode: parts[0], modifiers: parts[1])
    }

    var stored: String { "\(keyCode):\(modifiers)" }

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    private static let specialKeys: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "␣", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    /// Key label in the current keyboard layout.
    private static func keyName(_ code: UInt32) -> String {
        if let special = specialKeys[Int(code)] { return special }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw in
            UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "?" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

enum HotKeyAction: String, CaseIterable, Identifiable {
    case quitAll, minimizeAll, openPopover

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quitAll: return L.quitAll
        case .minimizeAll: return L.minimizeAll
        case .openPopover: return L.openCloseAll
        }
    }

    var defaultShortcut: Shortcut? {
        let mods = UInt32(controlKey | optionKey | cmdKey)
        switch self {
        case .quitAll: return Shortcut(keyCode: UInt32(kVK_ANSI_Q), modifiers: mods)
        case .minimizeAll: return Shortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: mods)
        case .openPopover: return nil
        }
    }

    fileprivate var defaultsKey: String { "CloseAllHotKey.\(rawValue)" }
}

/// User-configurable global shortcuts: persistence + registration.
final class HotKeyCenter: ObservableObject {
    static let shared = HotKeyCenter()

    @Published private(set) var shortcuts: [HotKeyAction: Shortcut] = [:]
    /// Shortcuts macOS refused (usually taken by another app).
    @Published private(set) var rejected: Set<HotKeyAction> = []

    var handler: (HotKeyAction) -> Void = { _ in }
    /// While recording, hotkeys are off: pressing the current one must not fire it.
    var isRecording = false { didSet { sync() } }

    private init() {
        for action in HotKeyAction.allCases {
            if let saved = UserDefaults.standard.string(forKey: action.defaultsKey) {
                shortcuts[action] = Shortcut(stored: saved)   // "" = cleared by the user
            } else {
                shortcuts[action] = action.defaultShortcut
            }
        }
    }

    func display(_ action: HotKeyAction) -> String? {
        AppSettings.shared.keyboardShortcutsEnabled ? shortcuts[action]?.display : nil
    }

    /// False if another action already uses it.
    func set(_ shortcut: Shortcut?, for action: HotKeyAction) -> Bool {
        if let shortcut, shortcuts.contains(where: { $0.key != action && $0.value == shortcut }) { return false }
        shortcuts[action] = shortcut
        UserDefaults.standard.set(shortcut?.stored ?? "", forKey: action.defaultsKey)
        sync()
        return true
    }

    func sync() {
        let manager = KeyboardShortcutManager.shared
        manager.unregisterAll()
        guard AppSettings.shared.keyboardShortcutsEnabled, !isRecording else { return }
        var failed: Set<HotKeyAction> = []
        for (action, shortcut) in shortcuts {
            let ok = manager.register(action.rawValue, keyCode: shortcut.keyCode, carbonModifiers: shortcut.modifiers) { [weak self] in
                self?.handler(action)
            }
            if !ok { failed.insert(action) }
        }
        rejected = failed
    }
}
