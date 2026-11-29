import AppKit
import Carbon.HIToolbox

/// System-wide panic shortcut (⌃⌥⌘H) that works even when Hushbox is in the background.
///
/// Uses Carbon's `RegisterEventHotKey`, which — unlike a global NSEvent monitor —
/// needs no Accessibility permission and never sees any other keystrokes.
final class PanicHotKey {
    static let shared = PanicHotKey()

    static let keyCode = UInt32(kVK_ANSI_H)
    static let modifiers = UInt32(controlKey | optionKey | cmdKey)
    static let displayString = "⌃⌥⌘H"

    var action: (@MainActor () -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    private init() {}

    var isRegistered: Bool { hotKeyRef != nil }

    func register() {
        guard hotKeyRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return noErr }
            let me = Unmanaged<PanicHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { me.action?() }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard status == noErr else { return }

        let id = EventHotKeyID(signature: OSType(0x4853_4258) /* 'HSBX' */, id: 1)
        let result = RegisterEventHotKey(Self.keyCode, Self.modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if result != noErr { unregister() }
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
    }
}
