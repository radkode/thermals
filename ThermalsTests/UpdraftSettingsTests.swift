import AppKit
import SwiftUI
import Testing
@testable import Thermals

/// The Updraft Settings and update row.
extension UpdraftTests {
    /// Settings inside the shell, with every row, note and button that can show together.
    private func settings(shortcut: ShortcutKey = .t, error: String? = nil, alerts: HeatAlertsSetting = .on,
                          access: NotificationAccess = .allowed, requestFailed: Bool = false,
                          failures: Bool = false, updating: Bool = false) -> some View {
        let model = SettingsModel(
            version: "0.6.0", build: "13", menuBar: .constant(.both), unit: .constant(.fahrenheit),
            shortcut: (.constant(shortcut), error), rate: .constant(.ten), alerts: .constant(alerts),
            notification: access, notificationFailed: requestFailed || failures, requestNotifications: {},
            launch: .constant(.on), launchIsPending: failures, launchFailed: failures)
        return UpdraftShell(board: .constant(.heat), settingsOpen: true, toggleSettings: {}, freshness: "") {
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
        try auditContrast("settings-allowed", settings(), display: 0, atLeast: 25)
        try auditContrast("settings-ask", settings(access: .notRequested), display: 0, atLeast: 25)
        try auditContrast("settings-retry", settings(access: .notRequested, requestFailed: true), display: 0, atLeast: 25)
        try auditContrast("settings-denied", settings(access: .denied), display: 0, atLeast: 25)
        try auditContrast("settings-checking", settings(access: .checking), display: 0, atLeast: 25)
        try auditContrast("settings-off", settings(shortcut: .off, alerts: .off), display: 0, atLeast: 25)
        try auditContrast("settings-everything", settings(error: failed, access: .denied, failures: true, updating: true), display: 0, atLeast: 25)
        let popover = PopoverView(monitor: PreviewMonitors.cool(), updater: Updater(previewing: "0.6.0"), pinnedBoard: .heat,
                                  pinnedUnit: .celsius, previewSettings: true, previewLoginPending: true, previewNotification: .denied)
            .environment(\.snapshotRendering, true)
        try auditContrast("settings-popover", popover, display: 0, atLeast: 25)
    }

    @Test func declinedPermissionSupersedesAnEarlierRequestFailure() async throws {
        let waiting = try render(settings(access: .notRequested))
        let failed = try render(settings(access: .notRequested, requestFailed: true))
        #expect(failed.pixelsHigh > waiting.pixelsHigh)
        let declined = try await settled(settings(access: .denied))
        let declinedAfterFailure = try await settled(settings(access: .denied, requestFailed: true))
        #expect(try bytes(declinedAfterFailure) == bytes(declined))
    }

    @Test func settingsFitsALaptopWithEveryNoteShowing() throws {
        let failed = "Control + Option + T could not be registered (-9878). Choose another key or turn it off."
        for access in [NotificationAccess.notRequested, .denied] {
            let tallest = try render(settings(error: failed, access: access, failures: true, updating: true))
            #expect(tallest.pixelsHigh <= 736 * 2, "\(access): Settings needs \(tallest.pixelsHigh / 2) points")
        }
    }

    @Test func alertRuleUsesSelectedTemperatureUnit() {
        let celsius = Updraft.alertRule(unit: .celsius)
        let fahrenheit = Updraft.alertRule(unit: .fahrenheit)
        #expect(celsius == "After 30 s at 85°C or higher, or under serious or critical pressure. Once per episode, at least 10 min apart.")
        #expect(fahrenheit == "After 30 s at about 185°F or higher, or under serious or critical pressure. " +
                "Alerts use rounded Celsius, so 184°F can qualify. Once per episode, at least 10 min apart.")
    }

    @Test func settingsOptionsStayAlignedAcrossRows() throws {
        func centers(_ option: some PickerOption) throws -> [CGFloat] {
            let audit = InkAudit()
            let picker = UpdraftPicker(selection: .constant(option), noun: "")
            _ = try render(picker.fieldBackground(.none).environment(\.inkAudit, audit))
            return audit.samples.map { $0.frame.midX.rounded() }.sorted()
        }
        let three = try centers(MenuBarItem.temperature)
        let two = try centers(TemperatureUnit.fahrenheit)
        try #require(three.count == 3 && two.count == 2)
        #expect(abs((three[1] - three[0]) - (three[2] - three[1])) <= 1)
        #expect(abs((two[0] + two[1]) / 2 - three[1]) <= 1)
        #expect(try centers(SampleRate.six) == three)
        #expect(try centers(ShortcutKey.off) == three)
        #expect(try centers(HeatAlertsSetting.on) == two)
        #expect(try centers(LaunchAtLogin.off) == two)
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
