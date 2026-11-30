import SwiftUI

/// The parts of HEAT that open in place.
enum HeatSection: Hashable { case sensors, episodes, receipt }

/// The die temperature above a plume that rises from the busiest processes.
struct UpdraftHeatBoard: View {
    let monitor: Monitor
    @Binding var open: Set<HeatSection>
    /// Whether the popover is on screen, so nothing animates while it is closed.
    var visible = true
    var inspectCPU: () -> Void = {}

    @State private var copied = false
    @Environment(\.temperatureUnit) private var unit
    @Environment(\.readingDate) private var now
    @Environment(\.sampleInterval) private var interval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stale: Bool { monitor.temperatureState.isStale(at: now, interval: interval) }
    private var caption: String {
        Updraft.heatCaption(monitor.temperatureState, trend: TemperatureTrend(monitor.history, now: now), at: now, interval: interval)
    }
    /// Nil unless the last read gave one, so a missing reading never shows an old value.
    private var celsius: Double? { monitor.temperatureState.sampledAt == nil ? nil : monitor.cpuTemperature }
    private var level: HeatLevel? { celsius.map { HeatLevel(celsius: $0.rounded()) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            reading
            readings.padding(.top, 6).padding(.bottom, 10)
            UpdraftHistory(
                values: monitor.history,
                state: monitor.temperatureState,
                name: "CPU temperature",
                ramp: Updraft.heat,
                position: { HeatLevel(celsius: $0).position },
                span: 22,
                range: { "\(Int(unit.value($0.lowerBound).rounded())) to \(Format.degrees($0.upperBound, unit: unit))" },
                notice: notice,
                retry: monitor.refresh
            )
            .padding(.top, 8)
            conditions.padding(.top, 10)
            running
            records.padding(.top, 10)
        }
        .onChange(of: monitor.sessions.last) { _, _ in copied = false }
        .onChange(of: unit) { _, _ in copied = false }
    }

    // MARK: Reading

    private var reading: some View {
        let height = Updraft.TypeSize.hero.rawValue * 0.92
        return Group {
            if let celsius, let level {
                let number = "\(Int(unit.value(celsius).rounded()))"
                glyphs(number,
                       digits: InkModifier(ink: stale ? .tertiary : .primary, edged: true),
                       mark: InkModifier(ink: stale ? .tertiary : Updraft.Ink(rgb: Updraft.heat.rgb(at: level.position)), edged: true))
                    .compositingGroup()
                    .shadow(color: Updraft.ground.color.opacity(0.85), radius: 11)
                    .shadow(color: Updraft.ground.color.opacity(0.6), radius: 17, y: 2)
                    .background { glyphs(number, digits: EmptyModifier(), mark: EmptyModifier()).glyphEdge() }
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Updraft.Ink.tertiary.color)
                    .frame(width: 88, height: 3)
                    .frame(height: height)
            }
        }
        .calm(.reading)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption), \(celsius.map { Format.degrees($0, unit: unit) } ?? "no reading")")
    }

    private func glyphs(_ number: String, digits: some ViewModifier, mark: some ViewModifier) -> some View {
        let size = Updraft.TypeSize.hero.rawValue
        let markSize = size * 0.42
        return HStack(alignment: .top, spacing: 0) {
            Text(number)
                .font(Updraft.font(.hero, .thin))
                .tracking(size * -0.035)
                .modifier(digits)
                .fixedSize()
                .frame(height: size * 0.92)
                .padding(.leading, size * 0.2)
            Text("°")
                .font(.system(size: markSize, weight: .light))
                .modifier(mark)
                .fixedSize()
                .frame(height: markSize * 0.92)
                .padding(.top, markSize * 0.12)
                .padding(.leading, markSize * 0.04)
        }
    }

    /// The four readings that explain the heat stand either side of the column, under the caption.
    private var readings: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                stat("Power", monitor.systemPower.map(Updraft.watts))
                stat("GPU", monitor.gpuPower.map(Updraft.watts))
            }
            .calm(.leading)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                stat("Load", monitor.cpuLoad.map(Format.percent))
                stat("Pressure", monitor.thermalState.boardTitle.capitalized, ink: monitor.thermalState.updraftInk)
                    .help("Thermal pressure is macOS's assessment, not a temperature limit.")
            }
            .calm(.trailing)
        }
        .overlay(alignment: .top) {
            Text(caption)
                .font(Updraft.font(.caption, .medium))
                .ink(.secondary)
                .fixedSize()
                .calm(.caption)
                .frame(height: 16)
                .accessibilityHidden(true)
        }
    }

    private func stat(_ name: String, _ value: String?, ink: Updraft.Ink = .primary) -> some View {
        HStack(spacing: 6) {
            Text(name).ink(.tertiary)
            Text(value ?? "--").fontWeight(.semibold).ink(ink)
        }
        .font(Updraft.font(.body))
        .fixedSize()
        .frame(height: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(value ?? "unavailable")")
    }

    private var notice: String? {
        switch monitor.temperatureState {
        case .unavailable:
            "This Mac is not reporting a CPU die temperature." + (monitor.cpuLoad == nil ? "" : " Load and pressure are still live.")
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
            } else if let fans = Updraft.fans(monitor.fans) {
                UpdraftRow(name: "Fans", value: fans)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(monitor.fans.map(\.spoken).joined(separator: ". "))
                    .help(monitor.fans.map(\.spoken).joined(separator: "\n"))
            }
            row("Power source", monitor.powerSource.map(Updraft.powerSource))
                .help("Power source reported by macOS. Adapter watts describe the attached adapter, not current charging or system power. Charging can contribute heat.")
            peak
        }
    }

    private func row(_ name: String, _ value: String?) -> some View {
        UpdraftRow(name: name, value: value ?? "--")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(value ?? "unavailable")")
    }

    private var peak: some View {
        let peak = monitor.dailyPeak.flatMap { $0.isToday(at: now) ? $0 : nil }
        let value = peak.map { ([Format.degrees($0.celsius, unit: unit), Format.clock($0.date)] + [$0.culprit].compactMap { $0 }).joined(separator: " · ") }
        return row("Peak today", value)
            .help("Hottest CPU die reading since midnight\(peak?.culprit.map { ", with \($0) using the most CPU around then" } ?? "").")
    }

    // MARK: Running now

    private var running: some View {
        let running = Updraft.HeatProcesses(monitor.processes, state: monitor.processState, activity: monitor.heatActivity, at: now)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Running now").ink(.secondary).calm(.names).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Hover { hovering in
                    Button(action: inspectCPU) {
                        HStack(spacing: 5) {
                            Text("CPU").ink(hovering ? .primary : .secondary)
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).ink(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .calm(.values)
                    .accessibilityLabel("Inspect current CPU activity")
                }
            }
            .font(Updraft.font(.label, .semibold))
            .frame(height: 13)
            .padding(.top, 22)
            .padding(.bottom, 6)
            // Room for every row, so the popover keeps its height while the first sample is taken.
            VStack(spacing: 0) {
                switch running {
                case let .ranked(processes):
                    ForEach(processes) { processRow($0) }
                case let .message(message):
                    HStack(spacing: 0) {
                        Text(message).ink(.tertiary).calm(.names)
                        Spacer(minLength: 0)
                    }
                    .frame(height: Self.processHeight)
                    // The temperature is known before its causes are, so the plume still shows.
                    .background { Color.clear.frame(width: 44, height: Self.barHeight).fieldSource(weight: 0.5) }
                }
            }
            .font(Updraft.font(.body))
            .frame(height: Self.processHeight * CGFloat(Updraft.HeatProcesses.limit), alignment: .top)
            .animation(reduceMotion ? nil : Updraft.settle, value: running)
        }
        .help("Percent of one CPU core, so a busy app can pass 100%. Rows are smoothed. Activity does not prove the source of all heat.")
    }

    private static let processHeight: CGFloat = 25
    private static let barHeight: CGFloat = 5
    private static let longestBar = 176.0

    private func processRow(_ process: ProcessLoad) -> some View {
        let share = min(1, max(0, process.percent / 300))
        let percent = Int(process.percent.rounded())
        let bar = level.map { Updraft.heat.rgb(at: $0.position * (0.55 + 0.45 * min(1, process.percent / 150))) } ?? Updraft.unlit
        return HStack(spacing: 0) {
            Text(process.name)
                .fontWeight(.medium)
                .ink(.secondary)
                .textEdge()
                .truncationMode(.middle)
                .calm(.names)
                .padding(.trailing, 8)
                .frame(width: 124, alignment: .leading)
            Capsule()
                .fill(bar.color)
                .frame(minWidth: 4, maxWidth: max(4, share * Self.longestBar))
                .frame(height: Self.barHeight)
                .fieldSource(weight: 0.16 + 0.84 * share.squareRoot())
                .frame(maxWidth: .infinity)
            Text("\(percent)%")
                .fontWeight(.semibold)
                .ink(Updraft.Ink(rgb: Updraft.heat.rgb(at: 0.08 + HeatLevel(position: share).utilization.position * 0.85)))
                .textEdge()
                .calm(.values)
                .frame(width: 60, alignment: .trailing)
        }
        .lineLimit(1)
        // Rows slide and bars stretch, but a number never fades through another.
        .contentTransition(.identity)
        .frame(height: Self.processHeight)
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
        Binding(get: { open.contains(section) }, set: { if $0 { open.insert(section) } else { open.remove(section) } })
    }

    private var sensors: some View {
        UpdraftDisclosure(name: "All sensors", value: monitor.sensors.isEmpty ? "--" : "\(monitor.sensors.count)", isOpen: isOpen(.sensors)) {
            ForEach(monitor.sensors, id: \.name) { sensor in
                let level = HeatLevel(celsius: sensor.celsius.rounded())
                let degrees = Format.degrees(sensor.celsius, unit: unit)
                UpdraftRow(name: sensor.title, value: sensor.isCPUDie ? "\(level.band.title.capitalized) · \(degrees)" : degrees,
                           valueInk: sensor.isCPUDie ? Updraft.Ink(rgb: Updraft.heat.rgb(at: level.position)) : .primary, detail: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(sensor.title), \(degrees), \(sensor.isCPUDie ? level.band.title.lowercased() + " CPU reference band" : "unbanded reading")")
            }
            if monitor.sensors.isEmpty { UpdraftNote("No temperature sensors available.") }
            UpdraftNote("CPU bands are reference ranges.")
                .help("Bands apply only to CPU die sensors, not hardware safety limits.")
        }
    }

    @ViewBuilder private var episodes: some View {
        let recorder = monitor.episodes
        if let episode = recorder.current ?? recorder.recent.first {
            let peak = "peak \(episode.peak.map { Format.degrees($0, unit: unit) } ?? "unavailable")"
            let start = Format.clock(episode.startedAt)
            UpdraftDisclosure(
                name: recorder.current == nil ? "Last heat" : "Heat now",
                value: recorder.current == nil ? "\(start) · \(Updraft.duration(episode.duration)) · \(peak)" : "since \(start) · \(peak)",
                isOpen: isOpen(.episodes)
            ) {
                ForEach([recorder.current].compactMap { $0 } + recorder.recent) { UpdraftNote($0.summary(unit: unit)) }
                UpdraftNote(HeatEpisode.summaryNote)
            }
            .help(HeatEpisode.help)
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
                    UpdraftDisclosure(
                        name: "Last session",
                        value: "\(Updraft.duration(last.duration)) · peak \(last.peak.map { Format.degrees($0, unit: unit) } ?? "unavailable")",
                        isOpen: isOpen(.receipt)
                    ) { receipt(last) }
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

    private func receipt(_ session: ThermalSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.receipt(unit: unit))
                .font(.system(size: Updraft.TypeSize.label.rawValue, design: .monospaced))
                .ink(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Text("Copies measurements only, without process names.")
                    .font(Updraft.font(.label))
                    .ink(.tertiary)
                Spacer(minLength: 0)
                UpdraftPill(title: copied ? "Copied" : "Copy", accessibilityName: "Copy the session receipt") {
                    copied = session.copyReceipt(unit: unit)
                }
            }
        }
        .padding(.leading, 14)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

extension Updraft {
    /// The process rows HEAT shows, or why there are none.
    enum HeatProcesses: Equatable {
        case ranked([ProcessLoad])
        case message(String)

        static let limit = 5

        /// Until the list is sampled, the last process known to be busy stands in for it.
        init(_ processes: [ProcessLoad], state: ReadingState, activity: HeatActivity?, at now: Date) {
            // The popover's clock ticks once a second, so a new sample can be a moment ahead of it.
            func isFresh(_ date: Date) -> Bool { HeatActivity.isFresh(date, at: max(now, min(date, now.addingTimeInterval(2)))) }
            switch state {
            case let .available(date):
                self = !isFresh(date) ? .message("Waiting for a fresh sample")
                    : processes.isEmpty ? .message("No active processes in this sample")
                    : .ranked(Array(processes.prefix(Self.limit)))
            case .loading:
                self = activity.flatMap { isFresh($0.date) ? $0.process : nil }.map { .ranked([$0]) } ?? .message("Sampling")
            case .unavailable, .failed:
                self = .message("Process activity unavailable")
            }
        }
    }

    /// What the large number is, and what it is doing.
    static func heatCaption(_ state: ReadingState, trend: TemperatureTrend?, at now: Date, interval: TimeInterval) -> String {
        switch state {
        case .loading: return "Reading the sensors"
        case .unavailable, .failed: return "CPU die unavailable"
        case let .available(date):
            if state.isStale(at: now, interval: interval) { return "CPU die, read \(Int(now.timeIntervalSince(date))) s ago" }
            return switch trend {
            case .rising: "CPU die, rising"
            case .falling: "CPU die, cooling"
            case .steady: "CPU die, steady"
            case nil: "CPU die"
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
