import AppKit
import Carbon
import SwiftUI
import Testing
@testable import Thermals

@MainActor @Suite(.serialized)
struct GlobalShortcutTests {
    @Test func layoutsResolveTheLettersInsteadOfThePhysicalANSIKeys() throws {
        func layout(_ id: String) throws -> TISInputSource {
            let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
            let sources = TISCreateInputSourceList(filter, true).takeRetainedValue() as? [TISInputSource]
            return try #require(sources?.first)
        }
        let us = try layout("com.apple.keylayout.US")
        let dvorak = try layout("com.apple.keylayout.Dvorak")
        #expect(ShortcutLayout.code(for: .t, in: us) == UInt32(kVK_ANSI_T))
        #expect(ShortcutLayout.code(for: .h, in: us) == UInt32(kVK_ANSI_H))
        #expect(ShortcutLayout.code(for: .t, in: dvorak) == UInt32(kVK_ANSI_K))
        #expect(ShortcutLayout.code(for: .h, in: dvorak) == UInt32(kVK_ANSI_J))
    }

    @Test func layoutChangesReplaceTheNativeRegistration() throws {
        let suite = "Thermals.ShortcutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("off", forKey: GlobalShortcut.storageKey)
        var code: UInt32? = UInt32(kVK_ANSI_H)
        let notifications = NotificationCenter()
        let shortcut = GlobalShortcut(defaults: defaults, resolveCode: { _ in code }, notifications: notifications, action: {})
        defer { shortcut.stop() }
        shortcut.set(.h)
        #expect(shortcut.error == nil)
        code = UInt32(kVK_ANSI_J)
        notifications.post(name: ShortcutLayout.inputSourceChanged, object: nil)
        #expect(shortcut.error == nil)
        #expect(shortcut.selected == .h)
        #expect(defaults.string(forKey: GlobalShortcut.storageKey) == "h")
        func canRegister(_ keyCode: UInt32) -> Bool {
            var registration: EventHotKeyRef?
            let result = RegisterEventHotKey(keyCode, UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x54455354, id: 2),
                                             GetApplicationEventTarget(), 0, &registration)
            if let registration { UnregisterEventHotKey(registration) }
            return result == noErr
        }
        #expect(canRegister(UInt32(kVK_ANSI_H)))
        #expect(!canRegister(UInt32(kVK_ANSI_J)))
        code = nil
        notifications.post(name: ShortcutLayout.inputSourceChanged, object: nil)
        #expect(shortcut.error?.contains("has no H key") == true)
        #expect(canRegister(UInt32(kVK_ANSI_J)))
    }

    @Test func attachedHiddenAnchorCannotActivateThermals() {
        let controller = StatusItemController(monitor: PreviewMonitors.cool(), updater: Updater(previewing: "0.6.0"), registersShortcut: false)
        defer { controller.stop() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        window.contentView?.addSubview(anchor)
        anchor.isHidden = true
        #expect(anchor.window === window)
        var activated = false
        controller.showPopover(relativeTo: anchor, activate: { activated = true })
        #expect(!controller.popover.isShown)
        #expect(!activated)
    }

    @Test func registrationPersistsAndConflictsAreVisible() throws {
        let suite = "Thermals.ShortcutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("off", forKey: GlobalShortcut.storageKey)
        let shortcut = GlobalShortcut(defaults: defaults, resolveCode: { $0.ansiCode.map(UInt32.init) }, action: {})
        defer { shortcut.stop() }
        shortcut.set(.h)
        #expect(shortcut.error == nil)
        #expect(defaults.string(forKey: GlobalShortcut.storageKey) == "h")
        var duplicate: EventHotKeyRef?
        let conflict = RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey),
                                          EventHotKeyID(signature: 0x54455354, id: 2), GetApplicationEventTarget(), 0, &duplicate)
        if let duplicate { UnregisterEventHotKey(duplicate) }
        #expect(conflict != noErr)
        shortcut.set(.off)
        var blocker: EventHotKeyRef?
        #expect(RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey),
                                    EventHotKeyID(signature: 0x54455354, id: 2), GetApplicationEventTarget(), 0, &blocker) == noErr)
        defer { if let blocker { UnregisterEventHotKey(blocker) } }
        shortcut.set(.h)
        #expect(shortcut.error != nil)
        shortcut.set(.off)
        #expect(shortcut.error == nil)
    }

    @Test func hotkeyEventOpensAndClosesTheOwnedPopover() async throws {
        let suite = "Thermals.ShortcutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("h", forKey: GlobalShortcut.storageKey)
        let monitor = PreviewMonitors.recordedHeat()
        let controller = StatusItemController(monitor: monitor, updater: Updater(previewing: "0.4.4"), registersShortcut: false)
        defer { controller.stop() }
        for _ in 0..<100 where controller.item.button?.window == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        _ = try #require(controller.item.button?.window, "The system must attach the status item before it can anchor a popover")
        // AppKit connects the status-item scene asynchronously, after creating its local NSWindow.
        try await Task.sleep(for: .milliseconds(150))
        #expect(!monitor.samplesProcesses && !monitor.samplesAppMemory)
        var invocations = 0
        let shortcut = GlobalShortcut(defaults: defaults, resolveCode: { $0.ansiCode.map(UInt32.init) }) {
            invocations += 1
            controller.toggle()
        }
        defer { shortcut.stop() }
        #expect(shortcut.error == nil)
        var event: EventRef?
        #expect(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
        let keyEvent = try #require(event)
        defer { ReleaseEvent(keyEvent) }
        var identifier = EventHotKeyID(signature: 0x5448524D, id: 1)
        #expect(SetEventParameter(keyEvent, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                 MemoryLayout<EventHotKeyID>.size, &identifier) == noErr)
        #expect(SendEventToEventTarget(keyEvent, GetApplicationEventTarget()) == noErr)
        #expect(invocations == 1)
        try await Task.sleep(for: .milliseconds(150))
        try await expectSampling(monitor, while: controller)
        let view = try #require(controller.popover.contentViewController?.view)
        #expect(view.frame.width == 400)
        #expect(view.frame.height > 300 && view.frame.height < 736)
        #expect(controller.item.button?.image?.isTemplate == false)
        #expect(SendEventToEventTarget(keyEvent, GetApplicationEventTarget()) == noErr)
        #expect(!controller.popover.isShown)
        #expect(!monitor.samplesProcesses && !monitor.samplesAppMemory)
        controller.toggle()
        #expect(controller.popover.isShown)
        try await expectSampling(monitor, while: controller)
        controller.close()
        #expect(!controller.popover.isShown)
    }

    /// Sampling starts when SwiftUI next updates the open popover, which can be late while the main thread is busy (#79).
    /// Waits for it, then requires both, and says what state the app was in when either is missing.
    private func expectSampling(_ monitor: Monitor, while controller: StatusItemController) async throws {
        var sampling: Bool { monitor.samplesProcesses || monitor.samplesAppMemory }
        let start = ContinuousClock.now
        while !sampling, controller.popover.isShown, ContinuousClock.now - start < .seconds(2) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let state = "after \(ContinuousClock.now - start), app active \(NSApp.isActive), another app in front \(NSWorkspace.shared.frontmostApplication != NSRunningApplication.current)"
        #expect(controller.popover.isShown, "The popover closed by itself \(state)")
        #expect(sampling, "The open popover never started sampling \(state)")
    }

    @Test func shortcutSettingsFitAndExposeTheSelectedKey() throws {
        let suite = "Thermals.ShortcutTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("off", forKey: GlobalShortcut.storageKey)
        let shortcut = GlobalShortcut(defaults: defaults, action: {})
        defer { shortcut.stop() }
        let renderer = ImageRenderer(content: PopoverView(monitor: PreviewMonitors.cool(), shortcut: shortcut,
                                                         pinnedBoard: .heat, pinnedUnit: .celsius, previewSettings: true).environment(\.snapshotRendering, true))
        let image = try #require(renderer.cgImage)
        #expect(image.width == 400)
        #expect(image.height < 520)
        if let directory = PopoverSnapshotTests.directory {
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("shortcut-settings.png"))
        }
    }
}
