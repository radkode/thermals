import AppKit
import SwiftUI
import Testing
@testable import Thermals

/// The Updraft Settings and update row, and what the new popover must no longer contain.
extension UpdraftTests {
    private final class Found { var splitFlap = false }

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
        .frame(width: Board.popoverWidth)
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
                                  pinnedUnit: .celsius, previewSettings: true, previewLoginPending: true, previewNotification: .denied, previewUpdraft: true)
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
        func titles<Option: FlapTabOption>(_ type: Option.Type) -> [String] {
            let picker = UpdraftPicker<Option>(selection: .constant(Option.allCases.first!), noun: "")
            return Option.allCases.map(picker.title)
        }
        #expect(titles(MenuBarItem.self) == ["Temp", "Load", "Both"])
        #expect(titles(TemperatureUnit.self) == ["°C", "°F"])
        #expect(titles(ShortcutKey.self) == ["Off", "T", "H"])
        #expect(titles(HeatAlertsSetting.self) == ["On", "Off"])
        #expect(titles(LaunchAtLogin.self) == ["On", "Off"])
    }

    @Test func newPopoverHasNoSplitFlapText() throws {
        func finds(_ board: BoardKind, settings: Bool, updraft: Bool, _ monitor: Monitor) throws -> Bool {
            let found = Found()
            let view = PopoverView(monitor: monitor, updater: Updater(previewing: "0.6.0"), pinnedBoard: board, pinnedUnit: .celsius,
                                   previewLoginError: true, previewSettings: settings, previewLoginPending: true, previewNotification: .denied,
                                   previewUpdraft: updraft, previewOpen: [.sensors, .episodes, .receipt], previewHeight: 2000)
                .environment(\.snapshotRendering, true)
                .overlayPreferenceValue(SplitFlapKey.self) { value in
                    let _ = found.splitFlap = found.splitFlap || value
                    Color.clear
                }
            _ = try render(view)
            return found.splitFlap
        }
        for monitor in [PreviewMonitors.burning(), PreviewMonitors.building(), PreviewMonitors.tank(), PreviewMonitors.noSensors(),
                        PreviewMonitors.firstReading(), PreviewMonitors.stale()] {
            for board in BoardKind.allCases {
                #expect(try !finds(board, settings: false, updraft: true, monitor), "\(board) still draws split-flap text")
            }
        }
        #expect(try !finds(.heat, settings: true, updraft: true, PreviewMonitors.cool()), "Settings still draws split-flap text")
        for board in BoardKind.allCases {
            #expect(try finds(board, settings: false, updraft: false, PreviewMonitors.hot()), "The check must see the old \(board)")
        }
        #expect(try finds(.heat, settings: true, updraft: false, PreviewMonitors.cool()), "The check must see the old Settings")
    }
}
