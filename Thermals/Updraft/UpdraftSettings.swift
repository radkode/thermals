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
            .padding(.bottom, 12)

            row("Menu bar") { UpdraftPicker(selection: model.menuBar, noun: "in menu bar") }
            row("Temperature") { UpdraftPicker(selection: model.unit, noun: "temperature unit") }
            if let shortcut = model.shortcut {
                row("Shortcut", keys: "⌃⌥") { UpdraftPicker(selection: shortcut.key, noun: "global shortcut key") }
                if let error = shortcut.error {
                    note(error)
                } else if shortcut.key.wrappedValue != .off {
                    note("Control Option \(shortcut.key.wrappedValue.title) opens or closes Thermals from any app.")
                }
            }
            row("Update every") { UpdraftPicker(selection: model.rate, noun: "update interval") { $0.title.lowercased() } }
            row("Heat alerts") { UpdraftPicker(selection: model.alerts, noun: "heat alerts") }
                .help(Updraft.alertRule)
            if model.alerts.wrappedValue == .on { alertNotes }
            row("Launch at login") { UpdraftPicker(selection: model.launch, noun: "launch at login") }
            if model.launchIsPending {
                note("Thermals will not launch at login until you allow it in Login Items.", action: loginItems)
            }
            if model.launchFailed {
                note("The login item could not be changed. Check Login Items, then try again.", action: loginItems)
            }
            rule
            note("Temperature bands are reference ranges. CPU and app memory labels describe use, not overheating. OS pressure reports system strain.")
                .padding(.top, 16)
                .padding(.bottom, -10)
        }
    }

    @ViewBuilder private var alertNotes: some View {
        note(Updraft.alertRule)
        switch model.notification {
        case .checking:
            note("Checking notification permission.")
        case .notRequested:
            note("Thermals needs permission to notify you. Without it, macOS asks at the first alert.",
                 action: ("Allow", "Allow heat alert notifications", model.requestNotifications))
        case .allowed:
            note("Names the busiest process. Focus can still silence it.")
        case .denied:
            note("Notifications are turned off for Thermals.",
                 action: ("Open Settings", "Open macOS notification settings", { NotificationAccess.openSettings() }))
        }
        if model.notificationFailed {
            note("Permission could not be requested. Open System Settings, Notifications, Thermals.")
        }
    }

    private var loginItems: (title: String, name: String, run: () -> Void) {
        ("Open Login Items", "Open Login Items in System Settings", { LaunchAtLogin.openSettings() })
    }

    private var rule: some View { Rectangle().fill(Updraft.Ink.hairline.color).frame(height: 1) }

    private func row(_ name: String, keys: String? = nil, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(name).font(Updraft.font(.body, .medium)).ink(.primary)
            if let keys { Text(keys).font(Updraft.font(.body)).ink(.tertiary).accessibilityHidden(true) }
            Spacer(minLength: 0)
            control()
        }
        .frame(height: 40)
        .overlay(alignment: .top) { rule }
    }

    private func note(_ text: String, action: (title: String, name: String, run: () -> Void)? = nil) -> some View {
        HStack(spacing: 12) {
            Text(text)
                .font(Updraft.font(.caption))
                .ink(.tertiary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action { UpdraftPill(title: action.title, accessibilityName: action.name, action: action.run) }
        }
        .padding(.top, -4)
        .padding(.bottom, 10)
    }
}

/// A segmented control: every option shows, and the chosen one is filled.
struct UpdraftPicker<Option: FlapTabOption>: View {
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
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .frame(minWidth: 40)
                            .background(selected ? Updraft.Ink.primary.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.title.capitalized) \(noun)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(2)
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
    static let alertRule = "Alerts after 30 seconds at 85°C or serious thermal pressure, at most once per episode and ten minutes apart."
}
