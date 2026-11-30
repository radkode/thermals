import ServiceManagement
import SwiftUI
import UserNotifications

// A content-sized departure board; only screen overflow scrolls, with navigation and actions outside.
struct PopoverView: View {
    let monitor: Monitor
    var updater: Updater?
    var shortcut: GlobalShortcut?
    var closePanel: (() -> Void)?
    var panelIsVisible = true
    var pinnedBoard: BoardKind?
    var pinnedUnit: TemperatureUnit?
    var previewLoginError = false
    var previewSettings = false
    var previewLoginPending = false
    var previewNotification: NotificationAccess = .allowed
    var previewAlerts = HeatAlertsSetting.on
    var previewUpdraft = false
    var previewOpen: Set<HeatSection> = []
    var previewHeight: CGFloat = 768
    var previewDate: Date = PreviewMonitors.referenceDate

    @AppStorage("board") private var storedBoard = BoardKind.heat
    @AppStorage("menuBarItem") private var menuBarItem = MenuBarItem.temperature
    @AppStorage("temperatureUnit") private var temperatureUnit = TemperatureUnit.system
    @AppStorage(HeatAlerts.settingKey) private var heatAlerts = HeatAlertsSetting.on
    @AppStorage(Updraft.defaultsKey) private var updraftEnabled = false
    @State private var launchStatus = SMAppService.Status.notRegistered
    @State private var loginError = false
    @State private var showsSettings = false
    /// Kept here because `ViewThatFits` swaps the board for a scrolling copy when an open section overflows.
    @State private var openSections: Set<HeatSection> = []
    @State private var notificationAccess = NotificationAccess.checking
    @State private var notificationError = false
    @State private var screenHeight: CGFloat = 800
    @Environment(\.snapshotRendering) private var snapshotRendering

    private var board: BoardKind { pinnedBoard ?? storedBoard }
    private var preview: Bool { pinnedBoard != nil }
    private var settingsOpen: Bool { preview ? previewSettings : showsSettings }
    private var alerts: HeatAlertsSetting { preview ? previewAlerts : heatAlerts }
    private var notification: NotificationAccess { preview ? previewNotification : notificationAccess }
    private var updraft: Bool { preview ? previewUpdraft : updraftEnabled }

    var body: some View {
        clocked { date in
            let now = preview ? previewDate : date
            let height = preview ? previewHeight : Board.panelHeight(available: screenHeight)
            ViewThatFits(in: .vertical) {
                shell(at: now) { content }
                    .fixedSize(horizontal: false, vertical: true)
                shell(at: now) { viewport }
                    .frame(height: height)
            }
            .frame(width: Board.popoverWidth)
            .frame(maxHeight: height)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(Ground(field: updraft ? (figure, fieldMode(at: now), panelIsVisible) : nil))
            .environment(\.colorScheme, .dark)
            .environment(\.temperatureUnit, pinnedUnit ?? temperatureUnit)
            .environment(\.readingDate, now)
            .environment(\.sampleInterval, monitor.rate.seconds)
            .background {
                if !preview { PanelScreenReader { screenHeight = $0 }.frame(width: 0, height: 0) }
            }
        }
        .onAppear { updateSampling() }
        .onChange(of: board) { _, _ in updateSampling() }
        .onChange(of: showsSettings) { _, _ in updateSampling() }
        .onChange(of: panelIsVisible) { _, _ in updateSampling() }
        .onDisappear { sample(nil) }
        .task { await refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshPermissions() }
        }
        .onExitCommand {
            if showsSettings { showsSettings = false }
            else if let closePanel { closePanel() }
            else { NSApp.keyWindow?.orderOut(nil) }
        }
    }

    @ViewBuilder private func clocked(@ViewBuilder content: @escaping (Date) -> some View) -> some View {
        if updraft {
            SecondClock(running: panelIsVisible, content: content)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { content($0.date) }
        }
    }

    @ViewBuilder private func shell(at now: Date, @ViewBuilder content: () -> some View) -> some View {
        let selection = Binding(get: { board }, set: { storedBoard = $0; showsSettings = false })
        if updraft {
            UpdraftShell(board: selection, settingsOpen: settingsOpen, toggleSettings: { showsSettings.toggle() },
                         freshness: settingsOpen ? "⌘, Settings" : Updraft.freshness(readingState, board: board, at: now, interval: monitor.rate.seconds),
                         retry: fieldMode(at: now) == .held ? updraftSource.map { ("Retry \($0) reading", { Task { await monitor.refresh() } }) } : nil,
                         contentSpacing: updraftSource == nil ? 12 : 6) {
                content()
            } updateRow: {
                if let version = updater?.available { UpdraftUpdateRow(version: version) { updater?.install() } }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                FlapTabs(selection: selection, shortcuts: true, noun: "board")
                content()
                if let version = updater?.available { updateRow(version) }
                footer(at: now)
            }
            .padding(14)
        }
    }

    /// Settings stays on the bare ground.
    private var figure: FieldFigure {
        guard !settingsOpen, readingState.sampledAt != nil else { return .none }
        switch board {
        case .heat: return monitor.cpuTemperature.map { .heat(HeatLevel(celsius: $0.rounded())) } ?? .none
        case .cpu: return monitor.coreLoads.isEmpty ? .none : monitor.cpuLoad.map { .storm(load: $0) } ?? .none
        case .ram: return monitor.memory.flatMap(Updraft.tank) ?? .none
        }
    }

    /// What the open Updraft board reads; nil in Settings.
    private var updraftSource: String? {
        guard updraft, !settingsOpen else { return nil }
        return switch board {
        case .heat: "CPU temperature"
        case .cpu: "CPU load"
        case .ram: "Memory"
        }
    }

    private func fieldMode(at now: Date) -> FieldMode {
        guard readingState.sampledAt != nil else { return .off }
        return readingState.isStale(at: now, interval: monitor.rate.seconds) ? .held : .live
    }

    private var readingState: ReadingState {
        switch board {
        case .heat: monitor.temperatureState
        case .cpu: monitor.cpuState
        case .ram: monitor.memoryState
        }
    }

    private var viewport: some View {
        GeometryReader { geometry in
            if snapshotRendering {
                content
                    .frame(width: geometry.size.width, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: geometry.size.height, alignment: .top)
                    .clipped()
            } else {
                ScrollView(.vertical) {
                    content.frame(maxWidth: .infinity, alignment: .leading)
                }
                .id("\(board.rawValue)-\(settingsOpen)")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if settingsOpen, updraft { UpdraftSettings(model: settingsModel) }
        else if settingsOpen { settings }
        else {
            switch board {
            case .heat where updraft:
                UpdraftHeatBoard(monitor: monitor, open: Binding(get: { preview ? previewOpen : openSections }, set: { openSections = $0 }),
                                 visible: panelIsVisible) { storedBoard = .cpu }
            case .heat: HeatBoard(monitor: monitor) { storedBoard = .cpu }
            case .cpu where updraft: UpdraftCPUBoard(monitor: monitor)
            case .cpu: CPUBoard(monitor: monitor)
            case .ram where updraft: UpdraftRAMBoard(monitor: monitor)
            case .ram: RAMBoard(monitor: monitor)
            }
        }
    }

    private var settingsModel: SettingsModel {
        SettingsModel(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown",
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown",
            menuBar: Binding(get: { preview ? .temperature : menuBarItem }, set: { menuBarItem = $0 }),
            unit: Binding(get: { pinnedUnit ?? temperatureUnit }, set: { temperatureUnit = $0 }),
            shortcut: shortcut.map { shortcut in
                (Binding(get: { shortcut.selected }, set: { shortcut.set($0) }), shortcut.error)
            },
            rate: Binding(get: { preview ? .six : monitor.rate }, set: { monitor.rate = $0 }),
            alerts: Binding(get: { alerts }, set: { heatAlerts = $0 }),
            notification: notification,
            notificationFailed: notificationError,
            requestNotifications: {
                Task {
                    do { _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }
                    catch { notificationError = true }
                    await refreshPermissions()
                }
            },
            launch: Binding(get: { preview ? .off : LaunchAtLogin(status: launchStatus) }, set: {
                let change = LaunchAtLogin.set($0)
                launchStatus = SMAppService.mainApp.status
                loginError = change.failed
            }),
            launchIsPending: launchStatus == .requiresApproval || previewLoginPending,
            launchFailed: loginError || previewLoginError
        )
    }

    private var settings: some View {
        let model = settingsModel
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                ColumnLabel("SETTINGS")
                Spacer()
                ColumnLabel("v\(model.version) (\(model.build))")
                    .accessibilityLabel("Thermals version \(model.version), build \(model.build)")
                    .help("The version and build of Thermals currently running.")
            }
            HStack {
                ColumnLabel("MENU BAR")
                Spacer()
                FlapTabs(selection: model.menuBar, noun: "in menu bar")
            }
            HStack {
                ColumnLabel("TEMPERATURE")
                Spacer()
                FlapTabs(selection: model.unit, noun: "temperature unit")
            }
            if let shortcut = model.shortcut {
                HStack {
                    ColumnLabel("CTRL + OPTION")
                    Spacer()
                    FlapTabs(selection: shortcut.key, noun: "global shortcut key")
                }
                BoardNote(shortcut.error ?? "The global shortcut opens or closes Thermals from any app.")
            }
            HStack {
                ColumnLabel("UPDATE EVERY")
                Spacer()
                FlapTabs(selection: model.rate, noun: "update interval")
            }
            HStack {
                ColumnLabel("HEAT ALERTS")
                Spacer()
                FlapTabs(selection: model.alerts, noun: "heat alerts")
            }
            BoardNote(Updraft.alertRule)
            if model.alerts.wrappedValue == .on {
                BoardNote(model.notification.message)
                if model.notification == .notRequested {
                    FlapButton(title: "ALLOW", accessibilityName: "Allow heat alert notifications", action: model.requestNotifications)
                } else if model.notification == .denied {
                    FlapButton(title: "SETTINGS", accessibilityName: "Open macOS notification settings") { NotificationAccess.openSettings() }
                }
                if model.notificationFailed { BoardNote("Notification permission could not be requested. Open System Settings, Notifications, Thermals.") }
            }
            HStack {
                ColumnLabel("LAUNCH AT LOGIN")
                Spacer()
                FlapTabs(selection: model.launch, noun: "launch at login")
            }
            if model.launchIsPending {
                BoardNote("Approval pending. Thermals will not launch at login until you allow it in System Settings.")
                loginSettingsButton
            }
            if model.launchFailed {
                BoardNote("Login item change failed. Check Login Items in System Settings, then try again.")
                loginSettingsButton
            }
            BoardNote("Temperature bands are reference ranges. CPU and app memory labels describe utilization, not overheating. OS pressure reports system strain.")
        }
    }

    private var loginSettingsButton: some View {
        FlapButton(title: "SETTINGS", accessibilityName: "Open Login Items in System Settings") { LaunchAtLogin.openSettings() }
    }

    private func updateRow(_ version: String) -> some View {
        HStack {
            ColumnLabel("NEW VERSION")
            Spacer()
            FlapText(text: version, cells: min(10, version.count))
            FlapButton(title: "INSTALL", accessibilityName: "Install Thermals \(version)") { updater?.install() }
        }
    }

    private func footer(at now: Date) -> some View {
        HStack(spacing: 10) {
            Text(freshness(at: now))
                .font(Board.labelFont(12))
                .foregroundStyle(Board.steelLight)
                .help("Age of the last successful reading on this board. Each source reports its own failures.")
            Spacer(minLength: 0)
            FlapButton(title: settingsOpen ? "BACK" : "SETTINGS", accessibilityName: settingsOpen ? "Back to readings" : "Open Thermals settings") {
                showsSettings.toggle()
            }
            .keyboardShortcut(",", modifiers: .command)
            QuitButton()
        }
    }

    private func freshness(at now: Date) -> String {
        if settingsOpen { return "⌘, SETTINGS" }
        let state = readingState
        guard let date = state.sampledAt else { return state == .loading ? "WAITING" : "UNAVAILABLE" }
        let age = max(0, Int(now.timeIntervalSince(date)))
        return state.isStale(at: now, interval: monitor.rate.seconds) ? "STALE \(age)S" : "READ \(age)S AGO"
    }

    private func refreshPermissions() async {
        guard !preview else { return }
        launchStatus = SMAppService.mainApp.status
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationAccess = NotificationAccess(status: settings.authorizationStatus, alertsEnabled: settings.alertSetting == .enabled)
        if notificationAccess == .allowed { notificationError = false }
    }

    private func updateSampling() { sample(settingsOpen || !panelIsVisible ? nil : board) }
    private func sample(_ board: BoardKind?) {
        guard !preview else { return }
        let sampling = BoardSampling(board, updraft: updraft)
        monitor.samplesProcesses = sampling.processes
        monitor.samplesHeatActivity = sampling.heatActivity
        monitor.samplesAppMemory = sampling.appMemory
    }
}

/// What the open board needs sampled; nil when none is open.
struct BoardSampling: Equatable {
    let processes: Bool
    let heatActivity: Bool
    let appMemory: Bool

    init(_ board: BoardKind?, updraft: Bool) {
        // Updraft's HEAT lists processes, and that sample already reports the busiest one.
        processes = board == .cpu || (updraft && board == .heat)
        heatActivity = board == .heat && !updraft
        appMemory = board == .ram
    }
}

/// The time to the second while `running`. A periodic `TimelineView` would do, but SwiftUI rechecks everything inside one
/// on every frame of an animation beneath it, which doubled the cost of the field.
private struct SecondClock<Content: View>: View {
    let running: Bool
    @ViewBuilder let content: (Date) -> Content
    @State private var now = Date.now

    var body: some View {
        content(now).task(id: running) {
            while running, !Task.isCancelled {
                now = .now
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct Ground: ViewModifier {
    let field: (figure: FieldFigure, mode: FieldMode, visible: Bool)?

    func body(content: Content) -> some View {
        if let field {
            content.fieldBackground(field.figure, mode: field.mode, visible: field.visible)
        } else {
            content.background(Board.steelFrame)
        }
    }
}

private struct PanelScreenReader: NSViewRepresentable {
    let onHeight: (CGFloat) -> Void
    func makeNSView(context: Context) -> Probe { Probe(onHeight: onHeight) }
    func updateNSView(_ view: Probe, context: Context) { view.report() }

    final class Probe: NSView {
        let onHeight: (CGFloat) -> Void
        private var lastHeight: CGFloat?
        init(onHeight: @escaping (CGFloat) -> Void) { self.onHeight = onHeight; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report() }
        func report() {
            guard let height = window?.screen?.visibleFrame.height, height != lastHeight else { return }
            lastHeight = height
            DispatchQueue.main.async { [weak self] in self?.onHeight(height) }
        }
    }
}
