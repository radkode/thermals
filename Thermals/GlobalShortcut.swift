import Carbon
import Foundation
import Observation

enum ShortcutKey: String, PickerOption {
    case off, t, h
    var title: String { rawValue.uppercased() }
    var ansiCode: UInt16? {
        switch self { case .off: nil; case .t: UInt16(kVK_ANSI_T); case .h: UInt16(kVK_ANSI_H) }
    }
}

enum ShortcutLayout {
    static let inputSourceChanged = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)

    static func currentCode(for key: ShortcutKey) -> UInt32? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return code(for: key, in: source)
    }

    static func code(for key: ShortcutKey, in source: TISInputSource) -> UInt32? {
        guard let preferred = key.ansiCode,
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        return withExtendedLifetime(source) {
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            let keyboardType = UInt32(LMGetKbdType())
            func matches(_ code: UInt16) -> Bool {
                var deadKey: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, keyboardType,
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKey, characters.count, &length, &characters)
                return status == noErr && String(decoding: characters.prefix(length), as: UTF16.self).lowercased() == key.rawValue
            }
            return matches(preferred) ? UInt32(preferred) : (0..<UInt16(128)).first(where: matches).map(UInt32.init)
        }
    }
}

@MainActor @Observable
final class GlobalShortcut: NSObject {
    static let storageKey = "globalShortcut"
    private(set) var selected: ShortcutKey = .off
    private(set) var error: String?
    @ObservationIgnored private var registration: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private let action: () -> Void
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let resolveCode: (ShortcutKey) -> UInt32?
    @ObservationIgnored private let notifications: NotificationCenter
    @ObservationIgnored private var layoutObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard, resolveCode: @escaping (ShortcutKey) -> UInt32? = ShortcutLayout.currentCode,
         notifications: NotificationCenter = DistributedNotificationCenter.default(), action: @escaping () -> Void) {
        self.defaults = defaults
        self.resolveCode = resolveCode
        self.notifications = notifications
        self.action = action
        super.init()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                  identifier.signature == 0x5448524D else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue().action() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status == noErr {
            set(ShortcutKey(rawValue: defaults.string(forKey: Self.storageKey) ?? "t") ?? .off)
            if let distributed = notifications as? DistributedNotificationCenter {
                distributed.addObserver(self, selector: #selector(layoutChanged(_:)), name: ShortcutLayout.inputSourceChanged,
                                        object: nil, suspensionBehavior: .deliverImmediately)
            } else {
                layoutObserver = notifications.addObserver(forName: ShortcutLayout.inputSourceChanged, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.registerSelection() }
                }
            }
        } else { error = "Global shortcuts are unavailable (\(status))." }
    }

    @objc private nonisolated func layoutChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.registerSelection() }
    }

    func set(_ key: ShortcutKey) {
        selected = key
        defaults.set(key.rawValue, forKey: Self.storageKey)
        registerSelection()
    }

    private func registerSelection() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        error = nil
        let key = selected
        guard key != .off else { return }
        guard handler != nil else { error = "Global shortcuts are unavailable. Restart Thermals to retry."; return }
        guard let code = resolveCode(key) else {
            error = "The current keyboard layout has no \(key.title) key. Choose another key or turn it off."
            return
        }
        let status = RegisterEventHotKey(code, UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x5448524D, id: 1),
                                        GetApplicationEventTarget(), 0, &registration)
        if status != noErr { error = "Control + Option + \(key.title) could not be registered (\(status)). Choose another key or turn it off." }
    }

    func stop() {
        notifications.removeObserver(self, name: ShortcutLayout.inputSourceChanged, object: nil)
        if let layoutObserver { notifications.removeObserver(layoutObserver) }
        layoutObserver = nil
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
        registration = nil
        handler = nil
    }
}
