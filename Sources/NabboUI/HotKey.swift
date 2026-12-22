import AppKit
import Carbon.HIToolbox

public struct Shortcut: Equatable {
    public var keyCode: Int
    public var modifiers: NSEvent.ModifierFlags
    public var label: String
    public static let standard = Shortcut(keyCode: kVK_ANSI_V, modifiers: [.control, .command], label: "V")

    public var display: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + label
    }

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags, label: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.label = label
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        guard !flags.isDisjoint(with: [.control, .option, .command]) else { return nil }
        let code = Int(event.keyCode)
        let label = code == kVK_Space ? "Space" : (event.charactersIgnoringModifiers ?? "").uppercased()
        guard !label.isEmpty else { return nil }
        self.init(keyCode: code, modifiers: flags, label: label)
    }

    static func load() -> Shortcut {
        let d = UserDefaults.standard
        guard let label = d.string(forKey: "shortcutLabel") else { return .standard }
        return Shortcut(keyCode: d.integer(forKey: "shortcutKey"),
                        modifiers: .init(rawValue: UInt(d.integer(forKey: "shortcutModifiers"))), label: label)
    }

    func save() {
        let d = UserDefaults.standard
        d.set(keyCode, forKey: "shortcutKey")
        d.set(Int(modifiers.rawValue), forKey: "shortcutModifiers")
        d.set(label, forKey: "shortcutLabel")
    }
}

/// One system-wide shortcut. It needs no permission.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: () -> Void = {}

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let address = UInt(bitPattern: context)
            MainActor.assumeIsolated {
                Unmanaged<HotKey>.fromOpaque(UnsafeRawPointer(bitPattern: address)!).takeUnretainedValue().action()
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Returns false if another app holds the shortcut.
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        var mods = 0
        if shortcut.modifiers.contains(.command) { mods |= cmdKey }
        if shortcut.modifiers.contains(.option) { mods |= optionKey }
        if shortcut.modifiers.contains(.control) { mods |= controlKey }
        if shortcut.modifiers.contains(.shift) { mods |= shiftKey }
        return RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(mods), EventHotKeyID(signature: 0x4E41_4242, id: 1),
                                   GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
