import SwiftUI

/// The parts of HEAT that open in place.
enum HeatSection: Hashable { case sensors, episodes, receipt, comparison }

extension Set where Element == HeatSection {
    func showsComparison(for sessions: ThermalSessions) -> Bool {
        contains(.comparison) && sessions.current == nil && sessions.previous != nil
    }

    func sessionSection(for sessions: ThermalSessions) -> HeatSection? {
        if showsComparison(for: sessions) { return .comparison }
        return contains(.receipt) && sessions.current == nil && sessions.last != nil ? .receipt : nil
    }
}

/// The die temperature above a plume that rises from the busiest processes.
struct UpdraftHeatBoard: View {
    let monitor: Monitor
    @Binding var open: Set<HeatSection>
    /// Whether the popover is on screen, so nothing animates while it is closed.
    var visible = true
    var historyPage: Binding<SessionHistoryPage> = .constant(.list)
    var hour: Binding<Bool> = .constant(false)
    var notification = NotificationAccess.allowed
    var notificationFailed = false
    var requesting = false
    var requestCooldown: (HeatEpisode.ID) -> Void = { _ in }
    var inspectCPU: () -> Void = {}

    @Environment(\.temperatureUnit) private var unit
    @Environment(\.readingDate) private var now
    @Environment(\.sampleInterval) private var interval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stale: Bool { monitor.temperatureState.isStale(at: now, interval: interval) }
    private var batchCurrent: Bool { monitor.sensorBatchState.isCurrent(at: now, interval: interval) }
    private var load: Double? { monitor.cpuState.isCurrent(at: now, interval: interval) ? monitor.cpuLoad : nil }
    private var caption: String {
        Updraft.heatCaption(monitor.temperatureState, trend: TemperatureTrend(monitor.history, now: now), at: now, interval: interval,
                            source: monitor.selectedTemperature?.source)
    }
    /// Nil unless the last read gave one, so a missing reading never shows an old value.
    private var celsius: Double? { monitor.temperatureState.sampledAt == nil ? nil : monitor.cpuTemperature }
    private var level: HeatLevel? { celsius.map { HeatLevel(celsius: $0.rounded()) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            reading
            readings.padding(.top, 6).padding(.bottom, 10)
            UpdraftHistory(
                values: hour.wrappedValue ? monitor.temperatureHour.peaks(endingAt: stale ? now : nil) : monitor.history,
                state: monitor.temperatureState,
                name: "Temperature",
                ramp: Updraft.heat,
                position: { HeatLevel(celsius: $0).position },
                span: 22,
                range: { "\(Int(unit.value($0.lowerBound).rounded())) to \(Format.temperature($0.upperBound, unit: unit))" },
                sample: { Format.temperature($0, unit: unit) },
                notice: notice,
                retry: monitor.refresh,
                hour: hour
            )
            .padding(.top, 8)
            conditions.padding(.top, 10)
            running
            records.padding(.top, 10)
        }
    }

    // MARK: Reading

    private var reading: some View {
        UpdraftReading(value: celsius.map { "\(Int(unit.value($0).rounded()))" }, unit: unit.title,
                       unitColor: Updraft.heat.rgb(at: level?.position ?? 0), stale: stale,
                       name: caption, spoken: celsius.map { Format.temperature($0, unit: unit) })
    }

    /// The four readings that explain the heat stand either side of the column, under the caption.
    private var readings: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                UpdraftStat(name: "Power", value: batchCurrent ? monitor.systemPower.map(Updraft.watts) : nil)
                UpdraftStat(name: "GPU", value: batchCurrent ? monitor.gpuPower.map(Updraft.watts) : nil)
            }
            .calm(.leading)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                UpdraftStat(name: "Total CPU", value: load.map(Format.percent))
                UpdraftStat(name: "Pressure", value: batchCurrent ? monitor.thermalState.boardTitle.capitalized : nil,
                            ink: batchCurrent ? monitor.thermalState.updraftInk : .primary)
                    .help("Thermal pressure is macOS's assessment, not a temperature limit.")
            }
            .calm(.trailing)
        }
        .overlay(alignment: .top) {
            ViewThatFits(in: .horizontal) {
                Text(caption).fixedSize()
                Text(caption.replacingOccurrences(of: ", ", with: "\n")).multilineTextAlignment(.center)
            }
            .font(Updraft.font(.caption, .medium))
            .ink(.secondary)
            .calm(.caption)
            .padding(.horizontal, 110)
            .accessibilityHidden(true)
        }
    }

    private var notice: String? {
        switch monitor.temperatureState {
        case .unavailable:
            "This Mac is not reporting a CPU temperature." + (load != nil && batchCurrent ? " Load and pressure are still live." : "")
        case .failed: "The temperature reading failed."
        case .loading, .available: nil
        }
    }

    // MARK: Conditions

    private var conditions: some View {
        VStack(spacing: 0) {
            if monitor.fanState == .unavailable || monitor.fanState == .failed {
                UpdraftRow(name: "Fans", value: "Unavailable") {
                    UpdraftPill(title: "Retry", accessibilityName: "Retry fan readings") { Task { await monitor.refresh() } }
                }
                .help("Fan readings are unavailable. Support varies by Mac and macOS version. Restart Thermals if this worked before.")
            } else if monitor.fanState == .loading {
                row("Fans", nil)
            } else if !monitor.fans.isEmpty, !monitor.fanState.isCurrent(at: now, interval: interval) {
                row("Fans", "Stale")
            } else if let fans = Updraft.fans(monitor.fans) {
                UpdraftRow(name: "Fans", value: fans)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(monitor.fans.map(\.spoken).joined(separator: ". "))
                    .help(monitor.fans.map(\.spoken).joined(separator: "\n"))
            }
            row("Power source", batchCurrent ? monitor.powerSource.map(Updraft.powerSource) : nil)
                .help("Power source reported by macOS. Adapter watts describe the attached adapter, not current charging or system power. Charging can contribute heat.")
            peak
        }
    }

    private func row(_ name: String, _ value: String?) -> some View {
        UpdraftRow(name: name, value: value ?? "–", valueInk: value == nil ? .tertiary : .primary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(value ?? "unavailable")")
    }

    private var peak: some View {
        let peak = monitor.dailyPeak.flatMap { $0.isToday(at: now) ? $0 : nil }
        let value = peak.map { ([Format.temperature($0.celsius, unit: unit), Format.clock($0.date)] + [$0.culprit].compactMap { $0 }).joined(separator: " · ") }
        return row("Peak today", value)
            .help("Highest \(peak?.source?.title ?? "temperature") reading since midnight\(peak?.culprit.map { ", with \($0) using the most CPU around then" } ?? "").")
    }

    // MARK: Running now

    private var running: some View {
        let running = Updraft.RunningProcesses(monitor.processes, state: monitor.processState, activity: monitor.heatActivity, at: now)
        let compact = open.sessionSection(for: monitor.sessions) != nil
        let rows = compact ? 1 : Updraft.RunningProcesses.limit
        return VStack(alignment: .leading, spacing: 0) {
            UpdraftHeading(title: compact ? "Top process" : "Running now") {
                if case .ranked = running { UpdraftCoreScale() }
                Hover { hovering in
                    Button(action: inspectCPU) {
                        HStack(spacing: 5) {
                            Text("CPU").ink(hovering ? .primary : .secondary)
                            Image(systemName: "chevron.right").font(Updraft.font(.micro, .semibold)).ink(.tertiary)
                        }
                        .padding(.vertical, 4)
                        .padding(.leading, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .calm(.values)
                    .accessibilityLabel("Inspect current CPU activity")
                }
            }
            // Keep the open session still while the process list updates.
            VStack(spacing: 0) {
                switch running {
                case let .ranked(processes):
                    ForEach(processes.prefix(rows)) { processRow($0) }
                case let .message(message):
                    HStack(spacing: 0) {
                        Text(message).ink(.tertiary).calm(.names)
                        Spacer(minLength: 0)
                    }
                    .frame(height: UpdraftBarRow.height)
                    // The temperature is known before its causes are, so the plume still shows.
                    .background { Color.clear.frame(width: 44, height: UpdraftBarRow.barHeight).fieldSource(weight: 0.5) }
                }
            }
            .font(Updraft.font(.body))
            .frame(height: UpdraftBarRow.height * CGFloat(rows), alignment: .top)
            .animation(reduceMotion ? nil : Updraft.settle, value: running)
        }
        .help("Percent of one CPU core, so a busy app can pass 100%. Rows are smoothed. Activity does not prove the source of all heat.")
    }

    private func processRow(_ process: ProcessLoad) -> some View {
        let share = Updraft.processBar(process.percent)
        let percent = Int(process.percent.rounded())
        let bar = level.map { Updraft.heat.rgb(at: $0.position * (0.55 + 0.45 * min(1, process.percent / 150))) } ?? Updraft.unlit
        return UpdraftBarRow(name: process.name, value: "\(percent)%",
                             valueInk: Updraft.Ink(rgb: Updraft.heat.rgb(at: 0.08 + HeatLevel(position: share).utilization.position * 0.85)),
                             length: share, bar: bar, weight: 0.16 + 0.84 * share.squareRoot())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(process.name), \(percent) percent of one CPU core")
        .help("\(process.name) uses \(percent)% of one CPU core. Activity does not prove the source of all heat.")
    }

    // MARK: Records

    private var records: some View {
        VStack(alignment: .leading, spacing: 0) {
            sensors
            episodes
            session
        }
    }

    private func isOpen(_ section: HeatSection) -> Binding<Bool> {
        Binding(get: { open.contains(section) }, set: { expanded in
            if section == .receipt || section == .comparison {
                historyPage.wrappedValue = .list
                open.subtract([.receipt, .comparison])
            }
            if expanded { open.insert(section) } else { open.remove(section) }
        })
    }

    private var sensors: some View {
        let currentSensors = batchCurrent ? monitor.sensors : []
        let count = currentSensors.isEmpty ? (monitor.sensorBatchState == .loading ? "Reading" : "Unavailable") : "\(currentSensors.count)"
        return UpdraftDisclosure(name: "All sensors", value: count, isOpen: isOpen(.sensors)) {
            ForEach(currentSensors, id: \.name) { sensor in
                let level = HeatLevel(celsius: sensor.celsius.rounded())
                let degrees = Format.temperature(sensor.celsius, unit: unit)
                UpdraftRow(name: sensor.title, value: sensor.isCPUDie ? "\(level.band.title.capitalized) · \(degrees)" : degrees,
                           valueInk: sensor.isCPUDie ? Updraft.Ink(rgb: Updraft.heat.rgb(at: level.position)) : .primary, detail: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(sensor.title), \(degrees), \(sensor.isCPUDie ? level.band.title.lowercased() + " CPU reference band" : "unbanded reading")")
            }
            if currentSensors.isEmpty { UpdraftNote(batchCurrent ? "No temperature sensors available." : "No current sensor readings.") }
            UpdraftNote("CPU bands are reference ranges.")
                .help("Bands apply only to CPU die sensors, not hardware safety limits.")
        }
    }

    @ViewBuilder private var episodes: some View {
        let recorder = monitor.episodes
        if let episode = recorder.current ?? recorder.recent.first {
            let peak = "peak \(episode.peak.map { Format.temperature($0, unit: unit) } ?? "unavailable")"
            let start = Format.clock(episode.startedAt)
            let active = monitor.cooldown.episodeID == episode.id ? "Heat now · Alert on" : "Heat now"
            UpdraftDisclosure(
                name: recorder.current == nil ? "Last heat" : active,
                value: recorder.current == nil ? "\(start) · \(Updraft.duration(episode.duration)) · \(peak)" : "since \(start) · \(peak)",
                isOpen: isOpen(.episodes)
            ) {
                if let current = recorder.current { cooldown(for: current) }
                ForEach([recorder.current].compactMap { $0 } + recorder.recent) { UpdraftNote($0.summary(unit: unit)) }
                UpdraftNote(HeatEpisode.summaryNote)
            }
            .help(recorder.current == nil ? HeatEpisode.help : "Open for a one-time cooldown notification. " + HeatEpisode.help)
        }
    }

    @ViewBuilder private func cooldown(for episode: HeatEpisode) -> some View {
        let threshold = Format.temperature(HeatEpisodeRecorder.recoveryCelsius, unit: unit)
        let duration = Int(HeatEpisodeRecorder.recoveryDuration)
        let condition = "Below \(threshold) for \(duration) seconds without serious or critical pressure."
        if monitor.cooldown.episodeID == episode.id {
            UpdraftPill(title: "Cancel notification", accessibilityName: "Cancel cooldown notification", action: monitor.cancelCooldown)
                .padding(.leading, 14)
            UpdraftNote("Notification on for this episode. " + condition)
        } else if !monitor.temperatureState.isCurrent(at: now, interval: interval) {
            UpdraftNote("A cooldown notification needs a fresh temperature reading.")
        } else if notification == .denied {
            UpdraftPill(title: "Open Notifications", accessibilityName: "Open macOS notification settings", action: NotificationAccess.openSettings)
                .padding(.leading, 14)
            UpdraftNote("Allow notifications for Thermals, then return here to request a cooldown alert.")
        } else if requesting || notification == .checking {
            UpdraftNote("Checking notification access…")
        } else {
            UpdraftPill(title: "Notify when cooled down", accessibilityName: "Notify when cooled down for this episode") {
                requestCooldown(episode.id)
            }
            .padding(.leading, 14)
            UpdraftNote(notificationFailed ? "Couldn’t request notification access. Try again." : condition)
        }
    }

    private var session: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let session = monitor.sessions.current {
                HStack(spacing: 8) {
                    recordingDot
                    UpdraftRow(name: "Recording", value: Updraft.elapsed(session.duration)) {
                        UpdraftPill(title: "Stop", accessibilityName: "Stop recording this session") { Task { await monitor.stopSession() } }
                    }
                }
            } else {
                UpdraftRow(name: "Work session") {
                    UpdraftPill(title: "Start", accessibilityName: "Start a thermal session for a build or render") { Task { await monitor.startSession() } }
                }
                if let last = monitor.sessions.last {
                    let multiple = monitor.sessions.previous != nil
                    UpdraftDisclosure(
                        name: multiple ? "Session history" : "Last session",
                        value: multiple ? "\(monitor.sessions.history.count) saved" :
                            "\(Format.duration(last.duration)) · peak \(last.peak.map { Format.temperature($0, unit: unit) } ?? "unavailable")",
                        isOpen: isOpen(.receipt)
                    ) {
                        UpdraftSessionHistory(monitor: monitor, page: historyPage)
                            .id(visible)
                    }
                    .id(HeatSection.receipt)
                    if let previous = monitor.sessions.previous {
                        UpdraftDisclosure(name: "Compare sessions", value: "Last two", isOpen: isOpen(.comparison)) {
                            UpdraftSessionComparison(comparison: SessionComparison(previous: previous, latest: last))
                        }
                        .id(HeatSection.comparison)
                    }
                }
            }
        }
        .help(ThermalSession.help)
    }

    /// Breathes once a second with the popover's own clock, and only while it is open.
    private var recordingDot: some View {
        let still = reduceMotion || !visible
        let bright = still || Int(now.timeIntervalSinceReferenceDate) % 2 == 0
        return Circle()
            .fill(Updraft.Ink.primary.color)
            .frame(width: 7, height: 7)
            .opacity(bright ? 1 : 0.25)
            .animation(still ? nil : .easeInOut(duration: 0.8), value: bright)
            .accessibilityHidden(true)
    }
}

extension Updraft {
    static func processBar(_ percent: Double) -> Double { min(1, max(0, percent / 300)) }

    /// Whether a sample is recent enough to show as current. The popover's clock ticks once a second, so a new one can be a moment ahead of it.
    static func isCurrent(_ date: Date, at now: Date) -> Bool {
        HeatActivity.isFresh(date, at: max(now, min(date, now.addingTimeInterval(2))))
    }

    /// The process rows HEAT and CPU show, or why there are none.
    enum RunningProcesses: Equatable {
        case ranked([ProcessLoad])
        case message(String)

        static let limit = 5

        /// Until the list is sampled, the last process known to be busy stands in for it.
        init(_ processes: [ProcessLoad], state: ReadingState, activity: HeatActivity?, at now: Date) {
            switch state {
            case let .available(date):
                self = !isCurrent(date, at: now) ? .message("Waiting for a fresh sample")
                    : processes.isEmpty ? .message("No active processes in this sample")
                    : .ranked(Array(processes.prefix(Self.limit)))
            case .loading:
                self = activity.flatMap { isCurrent($0.date, at: now) ? $0.process : nil }.map { .ranked([$0]) } ?? .message("Sampling")
            case .unavailable, .failed:
                self = .message("Process activity unavailable")
            }
        }
    }

    /// What the large number is, and what it is doing.
    static func heatCaption(_ state: ReadingState, trend: TemperatureTrend?, at now: Date, interval: TimeInterval,
                            source: TemperatureSource? = nil) -> String {
        let name = source?.title ?? "CPU die"
        switch state {
        case .loading: return "Reading the sensors"
        case .unavailable, .failed: return "CPU die unavailable"
        case let .available(date):
            if state.isStale(at: now, interval: interval) { return heldCaption(name, readAt: date, now: now) }
            return switch trend {
            case .rising: "\(name), rising"
            case .falling: "\(name), cooling"
            case .steady: "\(name), steady"
            case nil: name
            }
        }
    }

    /// Nil on a Mac without fans.
    static func fans(_ fans: [FanReading]) -> String? {
        guard !fans.isEmpty else { return nil }
        if fans.allSatisfy({ $0.rpm == 0 }) { return "Off" }
        let speeds = fans.map { fan in fan.rpm.map { Int($0.rounded()).formatted(.number.locale(Locale(identifier: "en_US"))) } ?? "--" }
        return speeds.joined(separator: " · ") + " rpm"
    }

    static func powerSource(_ source: PowerSourceReading) -> String {
        let state = switch source.state {
        case .battery: "On battery"
        case .charging: "Charging"
        case .pluggedIn: "Plugged in"
        case .external: "On AC power"
        case .unavailable: "Unknown"
        }
        return state + (source.adapterWatts.map { " · \(watts($0))" } ?? "")
    }

    static func watts(_ watts: Double) -> String { "\(Int(watts.rounded())) W" }

    static func duration(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "\(max(0, Int(seconds))) s" : "\(Int(seconds / 60)) min"
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

extension ProcessInfo.ThermalState {
    var updraftInk: Updraft.Ink {
        switch self {
        case .serious: Updraft.Ink(rgb: Updraft.pressureWarn)
        case .critical: Updraft.Ink(rgb: Updraft.pressureCritical)
        default: .primary
        }
    }
}
