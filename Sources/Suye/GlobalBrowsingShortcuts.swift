import Carbon

final class GlobalBrowsingShortcuts {
    private static let signature: UInt32 = 0x53757965
    private let onPress: (UInt32) -> Void
    private var handler: EventHandlerRef?
    private var registrations: [EventHotKeyRef] = []

    init(onPress: @escaping (UInt32) -> Void) { self.onPress = onPress }
    deinit { unregister() }

    func configure(enabled: Bool) -> String? {
        unregister()
        guard enabled else { return nil }
        let target = GetApplicationEventTarget()
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey) == noErr,
                  hotKey.signature == GlobalBrowsingShortcuts.signature else { return OSStatus(eventNotHandledErr) }
            let shortcuts = Unmanaged<GlobalBrowsingShortcuts>.fromOpaque(context).takeUnretainedValue()
            shortcuts.onPress(hotKey.id)
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return tr("无法注册全局快捷键") }
        for (id, key) in [(UInt32(1), kVK_ANSI_N), (UInt32(2), kVK_ANSI_K)] {
            var registration: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey),
                EventHotKeyID(signature: Self.signature, id: id), target, OptionBits(kEventHotKeyExclusive), &registration)
            guard status == noErr, let registration else {
                unregister()
                return tr("全局快捷键已被其他应用占用")
            }
            registrations.append(registration)
        }
        return nil
    }

    private func unregister() {
        for registration in registrations { UnregisterEventHotKey(registration) }
        registrations.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
