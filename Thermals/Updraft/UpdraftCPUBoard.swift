import SwiftUI

/// The whole-system load, struck by a bolt from every core.
struct UpdraftCPUBoard: View {
    let monitor: Monitor

    @Environment(\.temperatureUnit) private var unit
    @Environment(\.readingDate) private var now
    @Environment(\.sampleInterval) private var interval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stale: Bool { monitor.cpuState.isStale(at: now, interval: interval) }
    /// Nil unless the last read gave one, so a missing reading never shows an old value.
    private var load: Double? { monitor.cpuState.sampledAt == nil ? nil : monitor.cpuLoad }
    private var celsius: Double? { monitor.temperatureState.isCurrent(at: now, interval: interval) ? monitor.cpuTemperature : nil }
    private var batchCurrent: Bool { monitor.sensorBatchState.isCurrent(at: now, interval: interval) }
    private var caption: String { Updraft.loadCaption(monitor.cpuState, at: now, interval: interval) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UpdraftReading(value: load.map { "\(Int(($0 * 100).rounded()))" }, unit: "%",
                           unitColor: Updraft.volt.rgb(at: load ?? 0), stale: stale,
                           name: caption, spoken: load.map(Format.percent))
                .overlay(alignment: .bottom) {
                    // The bolt ends on the number's baseline.
                    Color.clear.frame(height: 1).fieldStrike().padding(.bottom, 23)
                }
                .help("Whole-system load: 100% means all cores are fully occupied. Load is utilization, not heat.")
            readings.padding(.top, 6).padding(.bottom, 10)
            if !monitor.coreLoads.isEmpty { UpdraftCores(cores: monitor.coreLoads, stale: stale) }
            UpdraftHistory(
                values: monitor.loadHistory,
                state: monitor.cpuState,
                name: "Whole-system CPU load",
                source: "CPU load",
                ramp: Updraft.volt,
                position: { $0 / 100 },
                span: 30,
                range: { "\(Int($0.lowerBound.rounded())) to \(Int($0.upperBound.rounded()))%" },
                sample: { "\(Int($0.rounded()))%" },
                notice: notice,
                retry: monitor.refresh
            )
            .padding(.top, 10)
            running
        }
    }

    private var readings: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                title(caption).accessibilityHidden(true)
                UpdraftStat(name: monitor.selectedTemperature?.source.title ?? "CPU die", value: celsius.map { Format.temperature($0, unit: unit) },
                            ink: celsius.map { Updraft.Ink(rgb: Updraft.heat.rgb(at: HeatLevel(celsius: $0.rounded()).position)) } ?? .primary)
            }
            .calm(.leading)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                title(monitor.coreLoads.isEmpty ? "All cores" : "Across \(monitor.coreLoads.count) cores")
                UpdraftStat(name: "Pressure", value: batchCurrent ? monitor.thermalState.boardTitle.capitalized : nil,
                            ink: batchCurrent ? monitor.thermalState.updraftInk : .primary)
                    .help("Thermal pressure is macOS's assessment, not a temperature limit.")
            }
            .calm(.trailing)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(Updraft.font(.caption, .medium))
            .ink(.secondary)
            .fixedSize()
            .frame(height: UpdraftStat.height)
    }

    private var notice: String? {
        switch monitor.cpuState {
        case .unavailable: "This Mac is not reporting its CPU load."
        case .failed: "The CPU load reading failed."
        case .loading, .available: nil
        }
    }

    private var running: some View {
        let running = Updraft.RunningProcesses(monitor.processes, state: monitor.processState, activity: monitor.heatActivity, at: now)
        let hidden = stale || load == nil ? nil : Updraft.unmeasured(monitor.hiddenLoad, state: monitor.processState, at: now)
        return VStack(alignment: .leading, spacing: 0) {
            UpdraftHeading(title: "Running now") {
                if case .ranked = running { UpdraftCoreScale() }
            }
            // Room for every row, so the popover keeps its height while the first sample is taken.
            VStack(spacing: 0) {
                switch running {
                case let .ranked(processes):
                    ForEach(processes) { row($0) }
                case let .message(message):
                    UpdraftRow(name: message, value: "", nameInk: .tertiary)
                }
            }
            .frame(height: UpdraftBarRow.height * CGFloat(Updraft.RunningProcesses.limit), alignment: .top)
            .animation(reduceMotion ? nil : Updraft.settle, value: running)
            UpdraftRow(name: "Unmeasured, est.", value: hidden.map { "\($0)%" } ?? "–", nameInk: .tertiary, valueInk: .tertiary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Estimated unmeasured CPU work, percent of one core, derived from total load, \(hidden.map { "\($0) percent CPU" } ?? "unavailable")")
        }
        .help("100% is one core, so a busy app can pass it. The top five are smoothed. Unmeasured work is estimated from all sampled processes, so these rows do not add up to the headline.")
    }

    private func row(_ process: ProcessLoad) -> some View {
        let percent = Int(process.percent.rounded())
        // A quarter of the whole machine is full charge.
        let share = process.percent / Double(max(1, monitor.coreLoads.count) * 25)
        let color = Updraft.volt.rgb(at: share)
        return UpdraftBarRow(name: process.name, value: "\(percent)%", valueInk: Updraft.Ink(rgb: color),
                             length: Updraft.processBar(process.percent), bar: color, weight: 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(process.name), \(percent) percent of one CPU core")
            .help("\(process.name) uses \(percent)% of one CPU core.")
    }
}

struct UpdraftCoreScale: View {
    var body: some View {
        Text("100% = one core")
            .font(Updraft.font(.label))
            .ink(.secondary)
            .calm(.values)
            .accessibilityLabel("100 percent represents one CPU core")
    }
}

/// Every core in a row, each the foot of its own bolt. The bolts rise through the space above.
private struct UpdraftCores: View {
    let cores: [CoreLoad]
    let stale: Bool

    var body: some View {
        let groups = Updraft.coreGroups(cores)
        let labels = Updraft.CoreLabels(count: cores.count)
        VStack(alignment: .leading, spacing: 0) {
            UpdraftHeading(title: stale ? "Cores · stale" : "Cores", zone: nil)
            Color.clear.frame(height: Updraft.Field.fan)
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Color.clear.frame(width: 12, height: 1) }
                    ForEach(group.cores) { core($0, labels) }
                }
            }
            if labels == .summaries {
                HStack {
                    ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                        if index > 0 { Spacer(minLength: 8) }
                        Text(group.summary).ink(.secondary)
                    }
                }
                .font(Updraft.font(.caption))
                .frame(height: 15)
                .padding(.top, 8)
            }
        }
    }

    private func core(_ core: CoreLoad, _ labels: Updraft.CoreLabels) -> some View {
        let percent = Int((core.usage * 100).rounded())
        let color = Updraft.volt.rgb(at: core.usage)
        return VStack(spacing: 5) {
            Capsule()
                .fill(color.color)
                .frame(width: labels == .summaries ? 4 : 6, height: 5)
                // Never zero: an idle core keeps its place, so the other bolts keep theirs.
                .fieldSource(weight: max(0.001, core.usage))
            if labels != .summaries {
                let tight = labels == .tight
                Text("\(percent)")
                    .font(Updraft.font(tight ? .micro : .label, .semibold))
                    .tracking(tight ? -0.3 : 0)
                    .ink(Updraft.Ink(rgb: color))
                    .fixedSize()
                    .frame(width: 0, height: 11)
                Text(core.name)
                    .font(Updraft.font(tight ? .tiny : .micro))
                    .tracking(tight ? -0.3 : 0)
                    .ink(.tertiary)
                    .fixedSize()
                    .frame(width: 0, height: 10)
            }
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Core \(core.name), \(percent) percent, \(HeatLevel(loadPercent: Double(percent)).band.usageTitle.lowercased())")
    }
}

extension Updraft {
    /// How cores are labelled: each one, each one in smaller type, or a summary per group.
    enum CoreLabels {
        case each, tight, summaries

        init(count: Int) { self = count > 18 ? .summaries : count > 14 ? .tight : .each }
    }

    struct CoreGroup {
        let name: String
        let cores: [CoreLoad]

        var summary: String {
            let percents = cores.map { Int(($0.usage * 100).rounded()) }
            let (low, high) = (percents.min() ?? 0, percents.max() ?? 0)
            return "\(cores.count) \(name), \(low == high ? "" : "\(low) to ")\(high)%"
        }
    }

    /// Performance cores, then efficiency cores. One group when the Mac does not say which is which.
    static func coreGroups(_ cores: [CoreLoad]) -> [CoreGroup] {
        guard cores.allSatisfy({ $0.cluster != nil }) else { return [CoreGroup(name: "cores", cores: cores)] }
        return [
            CoreGroup(name: "performance", cores: cores.filter { $0.cluster == .performance }),
            CoreGroup(name: "efficiency", cores: cores.filter { $0.cluster == .efficiency }),
        ].filter { !$0.cores.isEmpty }
    }

    /// The estimate, for as long as the process sample it came from is current.
    static func unmeasured(_ hidden: Double?, state: ReadingState, at now: Date) -> Int? {
        guard let sampled = state.sampledAt, isCurrent(sampled, at: now) else { return nil }
        return hidden.map { Int($0.rounded()) }
    }

    static func loadCaption(_ state: ReadingState, at now: Date, interval: TimeInterval) -> String {
        switch state {
        case .loading: return "Measuring CPU load"
        case .unavailable, .failed: return "CPU load unavailable"
        case let .available(date):
            return state.isStale(at: now, interval: interval) ? heldCaption("CPU load", readAt: date, now: now) : "CPU load"
        }
    }
}
