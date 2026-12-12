import ServiceManagement
import SwiftUI
import UserNotifications

// The Updraft popover (DESIGN.md), sized to its content. Only screen overflow scrolls, with navigation and actions outside.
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
    var previewOpen: Set<HeatSection> = []
    var previewHeight: CGFloat = 768
    var previewDate: Date = PreviewMonitors.referenceDate

    @AppStorage("board") private var storedBoard = BoardKind.heat
    @AppStorage("menuBarItem") private var menuBarItem = MenuBarItem.temperature
    @AppStorage("temperatureUnit") private var temperatureUnit = TemperatureUnit.system
    @AppStorage(HeatAlerts.settingKey) private var heatAlerts = HeatAlertsSetting.on
    @State private var launchStatus = SMAppService.Status.notRegistered
    @State private var loginError = false
    @State private var showsSettings = false
    /// Kept here because `ViewThatFits` swaps the board for a scrolling copy when an open section overflows.
    @State private var openSections: Set<HeatSection> = []
    @State private var historyPage = SessionHistoryPage.list
    @State var showsHour = false
    @State private var requestingNotifications = false
    @State private var notificationAccess = NotificationAccess.checking
    @State private var notificationError = false
    @State private var screenHeight: CGFloat = 800
    @Environment(\.snapshotRendering) private var snapshotRendering

    private var board: BoardKind { pinnedBoard ?? storedBoard }
    private var preview: Bool { pinnedBoard != nil }
    private var settingsOpen: Bool { preview ? previewSettings : showsSettings }
    private var alerts: HeatAlertsSetting { preview ? previewAlerts : heatAlerts }
    private var notification: NotificationAccess { preview ? previewNotification : notificationAccess }

    private var heatSections: Binding<Set<HeatSection>> {
        preview ? .constant(previewOpen) : $openSections
    }

    private var sessionSection: HeatSection? {
        guard board == .heat, !settingsOpen else { return nil }
        return heatSections.wrappedValue.sessionSection(for: monitor.sessions)
    }

    var body: some View {
        SecondClock(running: panelIsVisible) { date in
            let now = preview ? previewDate : date
            let height = preview ? previewHeight : Updraft.height(available: screenHeight)
            ViewThatFits(in: .vertical) {
                shell(at: now) { content }
                    .fixedSize(horizontal: false, vertical: true)
                shell(at: now) { viewport }
                    .frame(height: height)
            }
            .frame(width: Updraft.width)
            .frame(maxHeight: height)
            .fixedSize(horizontal: false, vertical: true)
            .fieldBackground(figure, mode: fieldMode(at: now), visible: panelIsVisible)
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
        .onChange(of: monitor.sessions.last?.id) { _, id in
            historyPage = .list
            if id == nil { openSections.remove(.receipt) }
            if monitor.sessions.previous == nil { openSections.remove(.comparison) }
        }
        .onChange(of: showsSettings) { _, _ in updateSampling() }
        .onChange(of: panelIsVisible) { _, visible in
            updateSampling()
            if visible { Task { await refreshPermissions() } }
        }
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

    private func shell(at now: Date, @ViewBuilder content: () -> some View) -> some View {
        let interval = monitor.rate.seconds
        let held = fieldMode(at: now) == .held
        let companions: [ReadingState] = switch board {
        case .heat: [monitor.sensorBatchState, monitor.cpuState, monitor.fanState]
        case .cpu: [monitor.sensorBatchState, monitor.temperatureState]
        case .ram: []
        }
        let companionsStale = companions.contains { $0.isStale(at: now, interval: interval) }
        let freshness = companionsStale && !held ? "Some readings are stale" : Updraft.freshness(readingState, board: board, at: now, interval: interval)
        let retryName = held ? "Retry \(board.source) reading" : "Retry readings"
        return UpdraftShell(
            board: Binding(get: { board }, set: { storedBoard = $0; showsSettings = false }),
            settingsOpen: settingsOpen,
            toggleSettings: { showsSettings.toggle() },
            freshness: freshness,
            retry: !settingsOpen && (held || companionsStale) ? (retryName, { Task { await monitor.refresh() } }) : nil,
            contentSpacing: settingsOpen ? 12 : 6,
            content: content
        ) {
            if let version = updater?.available { UpdraftUpdateRow(version: version) { updater?.install() } }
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
        // Scrolling clips at the viewport's edge, so it reaches past the content to keep the chart's dot whole.
        let bleed: CGFloat = 8
        return GeometryReader { geometry in
            if snapshotRendering {
                content
                    .padding(.horizontal, bleed)
                    .frame(width: geometry.size.width, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: geometry.size.height, alignment: .top)
                    .clipped()
            } else {
                ScrollViewReader { reader in
                    ScrollView(.vertical) {
                        content.padding(.horizontal, bleed).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: sessionSection, initial: true) { _, section in
                        if let section { reader.scrollTo(section, anchor: .top) }
                    }
                    .onChange(of: historyPage) { _, _ in
                        if sessionSection == .receipt { reader.scrollTo(HeatSection.receipt, anchor: .top) }
                    }
                }
                .id("\(board.rawValue)-\(settingsOpen)")
            }
        }
        .padding(.horizontal, -bleed)
    }

    @ViewBuilder private var content: some View {
        if settingsOpen {
            UpdraftSettings(model: settingsModel)
        } else {
            switch board {
            case .heat:
                UpdraftHeatBoard(monitor: monitor, open: heatSections, visible: panelIsVisible,
                                 historyPage: $historyPage, hour: $showsHour, notification: notification,
                                 notificationFailed: notificationError, requesting: requestingNotifications,
                                 requestCooldown: { id in Task { await requestNotifications(for: id) } },
                                 inspectCPU: { storedBoard = .cpu })
            case .cpu: UpdraftCPUBoard(monitor: monitor)
            case .ram: UpdraftRAMBoard(monitor: monitor)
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
            requestNotifications: { Task { await requestNotifications() } },
            launch: Binding(get: { preview ? .off : LaunchAtLogin(status: launchStatus) }, set: {
                let change = LaunchAtLogin.set($0)
                launchStatus = SMAppService.mainApp.status
                loginError = change.failed
            }),
            launchIsPending: launchStatus == .requiresApproval || previewLoginPending,
            launchFailed: loginError || previewLoginError
        )
    }

    private func requestNotifications(for episode: HeatEpisode.ID? = nil) async {
        guard !preview, !requestingNotifications else { return }
        requestingNotifications = true
        defer { requestingNotifications = false }
        notificationError = false
        if notificationAccess == .notRequested {
            do { _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }
            catch { notificationError = true }
        }
        await refreshPermissions()
        if let episode, notificationAccess == .allowed { monitor.requestCooldown(for: episode) }
    }

    private func refreshPermissions() async {
        guard !preview else { return }
        launchStatus = SMAppService.mainApp.status
        notificationAccess = await NotificationAccess.current()
        if notificationAccess == .denied, monitor.cooldown.episodeID != nil { monitor.cancelCooldown() }
        if notificationAccess == .allowed || notificationAccess == .denied { notificationError = false }
    }

    private func updateSampling() {
        if panelIsVisible && !preview {
            switch settingsOpen ? nil : board {
            case .heat: PerformanceTrace.signpost.emitEvent("Show HEAT")
            case .cpu: PerformanceTrace.signpost.emitEvent("Show CPU")
            case .ram: PerformanceTrace.signpost.emitEvent("Show RAM")
            case nil: PerformanceTrace.signpost.emitEvent("Show Settings")
            }
        }
        sample(settingsOpen || !panelIsVisible ? nil : board)
    }
    private func sample(_ board: BoardKind?) {
        guard !preview else { return }
        let sampling = BoardSampling(board)
        monitor.samplesProcesses = sampling.processes
        monitor.samplesAppMemory = sampling.appMemory
    }
}

/// What the open board needs sampled; nil when none is open.
struct BoardSampling: Equatable {
    let processes: Bool
    let appMemory: Bool

    init(_ board: BoardKind?) {
        processes = board == .heat || board == .cpu
        appMemory = board == .ram
    }
}

private extension BoardKind {
    /// What the board reads.
    var source: String {
        switch self {
        case .heat: "CPU temperature"
        case .cpu: "CPU load"
        case .ram: "Memory"
        }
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
