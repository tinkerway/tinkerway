import AppKit
import Carbon.HIToolbox
import Foundation

/// A keyboard shortcut backed by Carbon virtual key code + Carbon modifier flags,
/// usable with `RegisterEventHotKey` (no Accessibility permission required).
public struct HotKeyShortcut: Equatable, Codable, Sendable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// Default quick-capture shortcut chosen by Rinas: ⌘⇧N.
    public static let defaultQuickCapture = HotKeyShortcut(
        keyCode: UInt32(kVK_ANSI_N),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    /// Convert a keyDown `NSEvent` into a shortcut if it includes at least one
    /// non-shift modifier (Command, Option, or Control) and a supported key.
    public init?(event: NSEvent) {
        let relevant: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        let flags = event.modifierFlags.intersection(relevant)
        guard !flags.intersection([.command, .option, .control]).isEmpty else {
            return nil
        }
        let code = UInt32(event.keyCode)
        guard Self.keyLabel(for: code) != nil else {
            return nil
        }
        self.keyCode = code
        self.carbonModifiers = Self.carbonModifiers(from: flags)
    }

    /// Human-readable macOS shortcut symbols, e.g. `"⌘⇧N"`.
    public var displayString: String {
        var parts = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
        parts += Self.keyLabel(for: keyCode) ?? "Key(\(keyCode))"
        return parts
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    public static func keyLabel(for keyCode: UInt32) -> String? {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Grave: return "`"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return nil
        }
    }
}

/// Persists the user's chosen global quick-capture shortcut in UserDefaults.
public final class ShortcutStore {
    public static let defaultKey = "tinkerway.quickCaptureShortcut"

    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = ShortcutStore.defaultKey) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    public func load() -> HotKeyShortcut {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(HotKeyShortcut.self, from: data) else {
            return .defaultQuickCapture
        }
        return decoded
    }

    public func save(_ shortcut: HotKeyShortcut) {
        if let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: storageKey)
        }
    }

    public func reset() -> HotKeyShortcut {
        defaults.removeObject(forKey: storageKey)
        return .defaultQuickCapture
    }
}
