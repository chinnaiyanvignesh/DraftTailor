import AppKit
import Carbon
import Foundation

/// Registers global keyboard shortcuts via Carbon (`RegisterEventHotKey`) without keylogging.
@MainActor
public final class HotkeyService: ObservableObject {
    public static let shared = HotkeyService()

    @Published public private(set) var registrationErrors: [String] = []

    private var eventHandler: EventHandlerRef?
    private var registeredRefs: [UInt32: EventHotKeyRef] = [:]
    private var actionsByHotKeyID: [UInt32: String] = [:] // "global_default" or PromptAction.id
    private var nextID: UInt32 = 1

    public var onTriggerAction: ((String?) -> Void)? // nil => default action

    private let signature: OSType = 0x4D534352 // 'MSCR'

    public init() {
        installHandlerIfNeeded()
    }

    public func reload(preferences: AppPreferences, prompts: [PromptAction]) {
        unregisterAll()
        registrationErrors.removeAll()

        if preferences.globalShortcutEnabled {
            register(shortcut: preferences.globalShortcut, actionID: nil, label: "Global Rewrite Shortcut")
        }

        for prompt in prompts where prompt.isEnabled {
            if let shortcut = prompt.shortcut {
                register(shortcut: shortcut, actionID: prompt.id, label: prompt.title)
            }
        }
    }

    public func unregisterAll() {
        for ref in registeredRefs.values {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
        actionsByHotKeyID.removeAll()
    }

    private func register(shortcut: KeyShortcut, actionID: String?, label: String) {
        guard shortcut.modifiers != 0 else {
            registrationErrors.append("\(label): Shortcut must include at least one modifier key.")
            return
        }

        let idNumber = nextID
        nextID += 1

        let hotKeyID = EventHotKeyID(signature: signature, id: idNumber)
        var hotKeyRef: EventHotKeyRef?
        let carbonModifiers = Self.carbonModifierFlags(from: shortcut.modifiers)
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if status == noErr, let hotKeyRef {
            registeredRefs[idNumber] = hotKeyRef
            actionsByHotKeyID[idNumber] = actionID ?? "__default__"
        } else {
            registrationErrors.append("\(label) (\(shortcut.displayString)): Shortcut unavailable or conflicts with another app.")
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                DispatchQueue.main.async {
                    service.handleHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &eventHandler
        )
    }

    private func handleHotKey(id: UInt32) {
        guard let mapped = actionsByHotKeyID[id] else { return }
        onTriggerAction?(mapped == "__default__" ? nil : mapped)
    }

    public static func carbonModifierFlags(from bits: UInt32) -> UInt32 {
        var result: UInt32 = 0
        if (bits & KeyShortcut.ModifierBits.command) != 0 { result |= UInt32(cmdKey) }
        if (bits & KeyShortcut.ModifierBits.option) != 0  { result |= UInt32(optionKey) }
        if (bits & KeyShortcut.ModifierBits.shift) != 0   { result |= UInt32(shiftKey) }
        if (bits & KeyShortcut.ModifierBits.control) != 0 { result |= UInt32(controlKey) }
        return result
    }

    public static func modifierBits(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var bits: UInt32 = 0
        if flags.contains(.command) { bits |= KeyShortcut.ModifierBits.command }
        if flags.contains(.option)  { bits |= KeyShortcut.ModifierBits.option }
        if flags.contains(.shift)   { bits |= KeyShortcut.ModifierBits.shift }
        if flags.contains(.control) { bits |= KeyShortcut.ModifierBits.control }
        return bits
    }

    public static func formatDisplayString(keyCode: UInt16, modifiers: UInt32, charactersIgnoringModifiers: String?) -> String {
        var out = ""
        if (modifiers & KeyShortcut.ModifierBits.control) != 0 { out += "⌃" }
        if (modifiers & KeyShortcut.ModifierBits.option) != 0  { out += "⌥" }
        if (modifiers & KeyShortcut.ModifierBits.shift) != 0   { out += "⇧" }
        if (modifiers & KeyShortcut.ModifierBits.command) != 0 { out += "⌘" }
        out += keyLabel(for: keyCode, fallback: charactersIgnoringModifiers)
        return out
    }

    private static func keyLabel(for keyCode: UInt16, fallback: String?) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            if let fallback, !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return fallback.uppercased()
            }
            return "Key\(keyCode)"
        }
    }
}
