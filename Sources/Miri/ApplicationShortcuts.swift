import Carbon.HIToolbox
import MiriCore

/// Global shortcuts that Miri handles, rather than sending directly to the engine.
final class ApplicationShortcuts {
    private static let signature = OSType(0x4D_69_72_69)  // ASCII "Miri"
    private struct RegisteredHotKey {
        let registration: ApplicationShortcutRegistration
        let id: UInt32
        let hotKey: EventHotKeyRef
    }

    private var actions: [UInt32: () -> Void] = [:]
    private var nextID: UInt32 = 1
    private var registered: [RegisteredHotKey] = []
    private var handler: EventHandlerRef?

    isolated deinit {
        for entry in registered { UnregisterEventHotKey(entry.hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }

    /// Replaces the registered shortcuts only when the resolved Carbon hotkey bindings change.
    /// A chord with fn, or with a key the layout cannot place, is skipped, because Carbon hot keys have no fn modifier.
    func register(_ shortcuts: [(chord: Chord, action: () -> Void)], layout: KeyLayout) {
        let resolved: [(registration: ApplicationShortcutRegistration, action: () -> Void)] = shortcuts.compactMap {
            guard let registration = ApplicationShortcutRegistration(chord: $0.chord, layout: layout) else {
                return nil
            }
            return (registration, $0.action)
        }
        if resolved.count == registered.count
            && zip(resolved, registered).allSatisfy({ $0.registration == $1.registration })
        {
            for (desired, existing) in zip(resolved, registered) {
                actions[existing.id] = desired.action
            }
            return
        }
        for entry in registered { UnregisterEventHotKey(entry.hotKey) }
        registered = []
        actions = [:]
        guard !resolved.isEmpty, installHandler() else { return }
        for entry in resolved {
            let identifier = EventHotKeyID(signature: Self.signature, id: nextID)
            nextID &+= 1
            var hotKey: EventHotKeyRef?
            if RegisterEventHotKey(
                entry.registration.keyCode, Self.carbonModifiers(entry.registration.modifiers), identifier,
                GetEventDispatcherTarget(), 0, &hotKey) == noErr, let hotKey
            {
                registered.append(
                    RegisteredHotKey(registration: entry.registration, id: identifier.id, hotKey: hotKey))
                actions[identifier.id] = entry.action
            }
        }
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, context in
                guard let context, let event else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr else { return status }
                // The application event target dispatches on the main thread.
                return MainActor.assumeIsolated {
                    let shortcuts = Unmanaged<ApplicationShortcuts>.fromOpaque(context).takeUnretainedValue()
                    return shortcuts.handle(identifier)
                }
            }, 1, &type, context, &handler)
        if status != noErr { handler = nil }
        return status == noErr
    }

    private func handle(_ identifier: EventHotKeyID) -> OSStatus {
        guard identifier.signature == Self.signature, let action = actions[identifier.id] else {
            return OSStatus(eventNotHandledErr)
        }
        action()
        return noErr
    }

    private static func carbonModifiers(_ modifiers: Set<ChordModifier>) -> UInt32 {
        let masks: [(ChordModifier, Int)] = [
            (.control, controlKey), (.option, optionKey), (.command, cmdKey), (.shift, shiftKey),
        ]
        return UInt32(masks.filter { modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 })
    }
}
