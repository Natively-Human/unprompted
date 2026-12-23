import AppKit
import Carbon.HIToolbox

/// One system-wide hotkey through Carbon, which needs no Accessibility permission.
enum HotKey {
    private static var ref: EventHotKeyRef?
    private static var action: (() -> Void)?

    @discardableResult
    static func register(keyCode: UInt32, modifiers: UInt32, _ run: @escaping () -> Void) -> Bool {
        action = run
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4658_5754), id: 1) // "FXWT"
        return RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
