import Carbon

final class GlobalBrowsingShortcuts {
    private static let signature: UInt32 = 0x53757965
    private static let identifier: UInt32 = 1
    private let onPress: () -> Void
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?

    init(onPress: @escaping () -> Void) { self.onPress = onPress }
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
                  hotKey.signature == GlobalBrowsingShortcuts.signature,
                  hotKey.id == GlobalBrowsingShortcuts.identifier else { return OSStatus(eventNotHandledErr) }
            let shortcuts = Unmanaged<GlobalBrowsingShortcuts>.fromOpaque(context).takeUnretainedValue()
            shortcuts.onPress()
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return tr("无法注册全局快捷键") }
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey | cmdKey),
            EventHotKeyID(signature: Self.signature, id: Self.identifier), target, OptionBits(kEventHotKeyExclusive), &registration)
        guard status == noErr, registration != nil else {
            unregister()
            return tr("全局快捷键已被其他应用占用")
        }
        return nil
    }

    private func unregister() {
        if let registration { UnregisterEventHotKey(registration); self.registration = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
