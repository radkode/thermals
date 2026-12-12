import SwiftUI

/// What Settings shows and changes. `PopoverView` owns all of it, so both popovers act on the same values.
struct SettingsModel {
    let version: String
    let build: String
    let menuBar: Binding<MenuBarItem>
    let unit: Binding<TemperatureUnit>
    /// Nil where the global shortcut does not exist, such as in previews.
    let shortcut: (key: Binding<ShortcutKey>, error: String?)?
    let rate: Binding<SampleRate>
    let alerts: Binding<HeatAlertsSetting>
    let notification: NotificationAccess
    let notificationFailed: Bool
    let requestNotifications: () -> Void
    let launch: Binding<LaunchAtLogin>
    let launchIsPending: Bool
    let launchFailed: Bool
}

/// One row per setting, with its notes and their buttons underneath.
struct UpdraftSettings: View {
    let model: SettingsModel
    private var alertRule: String { Updraft.alertRule(unit: model.unit.wrappedValue) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Settings")
                    .font(Updraft.font(.title, .light))
                    .tracking(Updraft.TypeSize.title.rawValue * -0.02)
                    .ink(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("Thermals \(model.version) (\(model.build))")
                    .font(Updraft.font(.caption))
                    .ink(.tertiary)
                    .accessibilityLabel("Thermals version \(model.version), build \(model.build)")
                    .help("The version and build of Thermals currently running.")
            }
            .frame(height: 30)
            .padding(.bottom, 8)

            rule
            row("Menu bar") { UpdraftPicker(selection: model.menuBar, noun: "in menu bar") }
            row("Temperature") { UpdraftPicker(selection: model.unit, noun: "temperature unit") }
            row("Update every") { UpdraftPicker(selection: model.rate, noun: "update interval") { $0.title.lowercased() } }

            rule.padding(.vertical, 2)
            if let shortcut = model.shortcut {
                row("Shortcut", keys: "⌃⌥") { UpdraftPicker(selection: shortcut.key, noun: "global shortcut key") }
                if let error = shortcut.error {
                    note(error)
                } else if shortcut.key.wrappedValue != .off {
                    note("Control + Option + \(shortcut.key.wrappedValue.title) toggles Thermals from any app.")
                }
            }
            row("Launch at login") { UpdraftPicker(selection: model.launch, noun: "launch at login") }
            if model.launchIsPending || model.launchFailed {
                let failure = model.launchFailed ? "Couldn’t change launch at login. " : ""
                let recovery = model.launchIsPending ? "Allow Thermals in Login Items to start it at login." : "Check Login Items and try again."
                note(failure + recovery, action: loginItems)
            }

            rule.padding(.vertical, 2)
            row("Heat alerts") { UpdraftPicker(selection: model.alerts, noun: "heat alerts") }
                .help(alertRule)
            if model.alerts.wrappedValue == .on { alertNotes }

            rule.padding(.bottom, 10)
            note("Temperature bands are a guide. CPU and app memory show usage. macOS reports system strain as pressure.")
        }
    }

    @ViewBuilder private var alertNotes: some View {
        note(alertRule)
        switch model.notification {
        case .checking:
            note("Checking notification permission.")
        case .notRequested:
            note("Allow notifications now or macOS will ask at the first alert.",
                 action: ("Allow", "Allow heat alert notifications", model.requestNotifications))
            if model.notificationFailed {
                note("Couldn’t request permission. Try again or open System Settings > Notifications > Thermals.")
            }
        case .allowed:
            note("Alerts name the busiest process. Focus can silence them.")
        case .denied:
            note("Notifications are off for Thermals.",
                 action: ("Open Notifications", "Open macOS notification settings", { NotificationAccess.openSettings() }))
        }
    }

    private var loginItems: (title: String, name: String, run: () -> Void) {
        ("Open Login Items", "Open Login Items in System Settings", { LaunchAtLogin.openSettings() })
    }

    private var rule: some View { Rectangle().fill(Updraft.Ink.hairline.color).frame(height: 1) }

    private func row(_ name: String, keys: String? = nil, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(name).font(Updraft.font(.body, .medium)).ink(.primary)
            if let keys { Text(keys).font(Updraft.font(.body)).ink(.tertiary).accessibilityLabel("Control and Option") }
            Spacer(minLength: 0)
            control()
        }
        .frame(height: 40)
    }

    private func note(_ text: String, action: (title: String, name: String, run: () -> Void)? = nil) -> some View {
        HStack(spacing: 12) {
            Text(text)
                .font(Updraft.font(.caption))
                .ink(action == nil ? .tertiary : .secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action { UpdraftPill(title: action.title, accessibilityName: action.name, action: action.run) }
        }
        .padding(.bottom, 6)
    }
}

/// A segmented control: every option shows, and the chosen one is filled.
struct UpdraftPicker<Option: PickerOption>: View {
    @Binding var selection: Option
    let noun: String
    var title: (Option) -> String = { $0.title.capitalized }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(Option.allCases), id: \.self) { option in
                let selected = option == selection
                Hover { hovering in
                    Button { selection = option } label: {
                        Text(title(option))
                            .font(Updraft.font(.caption, .semibold))
                            .ink(selected ? .onFill : hovering ? .primary : .secondary)
                            .fixedSize()
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                            .background(selected ? Updraft.Ink.primary.color : hovering ? Updraft.Ink.pressed.color : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title(option)) \(noun)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(2)
        .frame(width: 170)
        .background(Updraft.Ink.track.color, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A new version, ready to install.
struct UpdraftUpdateRow: View {
    let version: String
    let install: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("Thermals \(version) is ready").font(Updraft.font(.body, .medium)).ink(.primary).lineLimit(1)
            Spacer(minLength: 0)
            UpdraftPill(title: "Install", accessibilityName: "Install Thermals \(version)", action: install)
        }
    }
}

extension Updraft {
    static func alertRule(unit: TemperatureUnit) -> String {
        let cutoff = HeatAlertTrigger.thresholdCelsius
        let threshold = Format.temperature(cutoff, unit: unit)
        let seconds = Int(HeatAlertTrigger.sustain)
        let minutes = Int(HeatAlertTrigger.cooldown / 60)
        let temperature = unit == .fahrenheit ? "about \(threshold)" : threshold
        var rule = "After \(seconds) s at \(temperature) or higher, or under serious or critical pressure."
        if unit == .fahrenheit {
            let boundary = Format.temperature(cutoff - 0.5, unit: unit)
            rule += " Alerts use rounded Celsius, so \(boundary) can qualify."
        }
        return rule + " Once per episode, at least \(minutes) min apart."
    }
}
