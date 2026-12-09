import AppKit
import Carbon.HIToolbox

/// Global ⌥⌘S shortcut that shows or hides Clearway's main window (Carbon RegisterEventHotKey).
@MainActor
final class HotKey {
    static let shared = HotKey()

    /// Set by a SwiftUI view that has access to `openWindow`, used when no main window exists.
    var openMain: (() -> Void)?

    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func register(keyCode: UInt32 = UInt32(kVK_ANSI_S), modifiers: UInt32 = UInt32(optionKey | cmdKey)) {
        guard ref == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.shared.toggle() } }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x434C5257), id: 1)   // 'CLRW'
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil; handler = nil
    }

    static func mainWindows() -> [NSWindow] {
        NSApp.windows.filter { w in
            w.identifier?.rawValue.hasPrefix("main") == true || (w.canBecomeMain && w.styleMask.contains(.titled) && w.title == "Clearway")
        }
    }

    func toggle() {
        let windows = Self.mainWindows()
        if NSApp.isActive, let w = windows.first(where: { $0.isVisible && $0.isKeyWindow }) {
            _ = w
            NSApp.hide(nil)
            return
        }
        showMain()
    }

    func showMain() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = Self.mainWindows().first {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else {
            openMain?()
        }
    }
}
