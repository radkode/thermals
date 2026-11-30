import AppKit
import SwiftUI
import Testing
@testable import Thermals

/// The Updraft Settings and update row.
extension UpdraftTests {
    /// Settings inside the shell, with every row, note and button that can show together.
    private func settings(shortcut: ShortcutKey = .t, error: String? = nil, alerts: HeatAlertsSetting = .on,
                          access: NotificationAccess = .allowed, failures: Bool = false, updating: Bool = false) -> some View {
        let model = SettingsModel(
            version: "0.6.0", build: "13", menuBar: .constant(.both), unit: .constant(.fahrenheit),
            shortcut: (.constant(shortcut), error), rate: .constant(.ten), alerts: .constant(alerts),
            notification: access, notificationFailed: failures, requestNotifications: {},
            launch: .constant(.on), launchIsPending: failures, launchFailed: failures)
        return UpdraftShell(board: .constant(.heat), settingsOpen: true, toggleSettings: {}, freshness: "⌘, Settings") {
            UpdraftSettings(model: model)
        } updateRow: {
            if updating { UpdraftUpdateRow(version: "0.6.0") {} }
        }
        .frame(width: Updraft.width)
        .fixedSize(horizontal: false, vertical: true)
        .fieldBackground(.none)
        .environment(\.colorScheme, .dark)
        .environment(\.snapshotRendering, true)
    }

    @Test func settingsTextKeepsContrastInEveryState() throws {
        let failed = "Control + Option + T could not be registered (-9878). Choose another key or turn it off."
        // The shell has seven texts; Settings adds its title, version, rows, options and notes.
        try auditContrast("settings-allowed", settings(), display: 0, atLeast: 25)
        try auditContrast("settings-ask", settings(access: .notRequested), display: 0, atLeast: 25)
        try auditContrast("settings-denied", settings(access: .denied), display: 0, atLeast: 25)
        try auditContrast("settings-checking", settings(access: .checking), display: 0, atLeast: 25)
        try auditContrast("settings-off", settings(shortcut: .off, alerts: .off), display: 0, atLeast: 25)
        try auditContrast("settings-everything", settings(error: failed, access: .denied, failures: true, updating: true), display: 0, atLeast: 25)
        let popover = PopoverView(monitor: PreviewMonitors.cool(), updater: Updater(previewing: "0.6.0"), pinnedBoard: .heat,
                                  pinnedUnit: .celsius, previewSettings: true, previewLoginPending: true, previewNotification: .denied)
            .environment(\.snapshotRendering, true)
        try auditContrast("settings-popover", popover, display: 0, atLeast: 25)
    }

    @Test func settingsFitsALaptopWithEveryNoteShowing() throws {
        let failed = "Control + Option + T could not be registered (-9878). Choose another key or turn it off."
        for access in [NotificationAccess.notRequested, .denied] {
            let tallest = try render(settings(error: failed, access: access, failures: true, updating: true))
            #expect(tallest.pixelsHigh <= 736 * 2, "\(access): Settings needs \(tallest.pixelsHigh / 2) points")
        }
    }

    @Test func eachOptionHasItsOwnWords() {
        func titles<Option: PickerOption>(_ type: Option.Type) -> [String] {
            let picker = UpdraftPicker<Option>(selection: .constant(Option.allCases.first!), noun: "")
            return Option.allCases.map(picker.title)
        }
        #expect(titles(MenuBarItem.self) == ["Temp", "Load", "Both"])
        #expect(titles(TemperatureUnit.self) == ["°C", "°F"])
        #expect(titles(ShortcutKey.self) == ["Off", "T", "H"])
        #expect(titles(HeatAlertsSetting.self) == ["On", "Off"])
        #expect(titles(LaunchAtLogin.self) == ["On", "Off"])
    }
}
