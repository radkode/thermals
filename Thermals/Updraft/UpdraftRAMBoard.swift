import SwiftUI

/// The memory in use, standing in a tank of everything installed.
struct UpdraftRAMBoard: View {
    let monitor: Monitor

    @Environment(\.readingDate) private var now
    @Environment(\.sampleInterval) private var interval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stale: Bool { monitor.memoryState.isStale(at: now, interval: interval) }
    /// Nil unless the last read gave one, so a missing reading never shows an old value.
    private var memory: MemoryReading? { monitor.memoryState.sampledAt == nil ? nil : monitor.memory }
    private var currentMemory: MemoryReading? { stale ? nil : memory }
    private var caption: String { Updraft.memoryCaption(monitor.memoryState, at: now, interval: interval) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UpdraftReading(value: memory.map { Format.gigabytes($0.used) }, unit: "GB",
                           unitColor: Updraft.waterReading, stale: stale, name: caption,
                           spoken: memory.map { "\(Format.gigabytes($0.used)) of \(Format.gigabytes($0.total)) gigabytes" },
                           // A stale reading drains of color, the water's tint included.
                           submerged: stale ? nil : memory.flatMap(Updraft.tank)?.shape(sources: [])?.level)
                .help("OS pressure indicates memory strain; usage alone does not.")
            readings.padding(.top, 6).padding(.bottom, 10)
            UpdraftHistory(
                values: monitor.memoryHistory,
                state: monitor.memoryState,
                name: "Memory used",
                source: "Memory",
                ramp: Updraft.water,
                position: { $0 / 100 },
                // The spec's 5 of 36 GB.
                span: 5 / 36 * 100,
                range: { Updraft.memoryRange($0, total: memory?.total) },
                sample: { Updraft.memoryAmount($0, total: memory?.total) },
                notice: notice,
                retry: monitor.refresh
            )
            .padding(.top, 8)
            breakdown
            apps
        }
    }

    private var readings: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                title(caption).accessibilityHidden(true)
                if let memory {
                    title(stale ? "\(Updraft.installed(memory.total)) GB installed" : "\(Int(memory.usedPercent.rounded()))% of \(Updraft.installed(memory.total)) GB")
                }
            }
            .calm(.leading)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                UpdraftStat(name: "Swap", value: currentMemory?.swapUsed.map { $0 == 0 ? "None" : "\(Format.gigabytes($0)) GB" })
                UpdraftStat(name: "Pressure", value: currentMemory?.pressure?.boardTitle.capitalized, ink: currentMemory?.pressure?.updraftInk ?? .primary)
                    .help("OS pressure indicates memory strain; usage alone does not.")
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
        switch monitor.memoryState {
        case .unavailable: "This Mac is not reporting its memory use."
        case .failed: "The memory reading failed."
        case .loading, .available: nil
        }
    }

    // MARK: Breakdown

    private var breakdown: some View {
        let memory = currentMemory
        let parts: [(name: String, bytes: UInt64?, used: Bool)] = [
            ("App", memory?.app, true), ("Wired", memory?.wired, true), ("Compressed", memory?.compressed, true),
            ("Cached", memory?.cached, false), ("Free", memory?.free, false),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            UpdraftHeading(title: "Memory breakdown")
            ForEach(parts, id: \.name) { part in
                UpdraftRow(name: part.name, value: part.bytes.map { "\(Format.gigabytes($0)) GB" } ?? "–",
                           nameInk: part.used ? .secondary : .tertiary, valueInk: part.used ? .primary : .tertiary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Updraft.memoryPartLabel(part.name, bytes: part.bytes, total: memory?.total))
            }
        }
        .help("Used is app, wired and compressed memory. Cached files can be reclaimed; free memory is unused.")
    }

    // MARK: Apps

    private var apps: some View {
        let apps = Updraft.RunningApps(monitor.appMemory, state: monitor.appMemoryState, at: now)
        return VStack(alignment: .leading, spacing: 0) {
            UpdraftHeading(title: "Apps") {
                if case .ranked = apps {
                    Text("By memory footprint").font(Updraft.font(.label)).ink(.secondary).calm(.values)
                }
            }
            VStack(spacing: 0) {
                switch apps {
                case let .ranked(apps):
                    ForEach(apps, content: row)
                case let .message(message):
                    UpdraftRow(name: message, value: "", nameInk: .tertiary)
                }
            }
            // Room for every row while the first scan runs, so the popover does not grow once it ends.
            .frame(minHeight: apps == .sampling ? UpdraftBarRow.height * CGFloat(Updraft.RunningApps.limit) : 0, alignment: .top)
            .animation(reduceMotion ? nil : Updraft.settle, value: apps)
        }
        .help("Up to ten apps, by physical footprint. Share is not a heat warning; app footprints do not add up to total memory used.")
    }

    private func row(_ app: AppMemory) -> some View {
        let share = memory.map { Updraft.share(of: app.bytes, in: $0.total) }
        let length = Updraft.appBar(share ?? 0)
        // Blue to white: utilization never reaches the warm half of the heat ramp.
        let color = Updraft.heat.rgb(at: 0.05 + 0.27 * length)
        let level = share.map { HeatLevel(appMemoryPercent: ($0 * 100).rounded()).band.usageTitle.lowercased() }
        return UpdraftBarRow(name: app.name, value: "\(Format.gigabytes(app.bytes)) GB", valueInk: Updraft.Ink(rgb: color),
                             length: length, bar: color, weight: 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(app.name), \(Format.gigabytes(app.bytes)) gigabytes\(level.map { ", \($0) share of installed RAM" } ?? "")")
            .help("\(app.name) holds \(Format.gigabytes(app.bytes)) GB\(share.map { ", \(Int(($0 * 100).rounded()))% of installed RAM" } ?? "").")
    }
}

extension Updraft {
    static func share(of bytes: UInt64, in total: UInt64) -> Double { total > 0 ? Double(bytes) / Double(total) : 0 }

    static func memoryPartLabel(_ name: String, bytes: UInt64?, total: UInt64?) -> String {
        guard let bytes else { return "\(name), unavailable" }
        let amount = "\(name), \(Format.gigabytes(bytes)) gigabytes"
        guard let total, total > 0 else { return amount }
        return "\(amount), \(Int((share(of: bytes, in: total) * 100).rounded())) percent of memory"
    }

    /// The tank that shows this reading; nil without an installed total to fill.
    static func tank(_ memory: MemoryReading) -> FieldFigure? {
        guard memory.total > 0 else { return nil }
        let used = min(1, share(of: memory.used, in: memory.total))
        let boil = switch memory.pressure {
        case .normal, nil: 0.0
        case .warn: 0.5
        case .critical: 1.0
        }
        return .tank(used: used, cached: min(1, used + share(of: memory.cached, in: memory.total)), boil: boil)
    }

    /// How long an app's bar is, 0 to 1. The spec's full bar is 8 GB of 36, kept as a share so it means the same on any Mac.
    static func appBar(_ share: Double) -> Double { min(1, max(0, share / (8.0 / 36))) }

    /// Installed memory is a whole number of gigabytes.
    static func installed(_ bytes: UInt64) -> String { "\(Int((Double(bytes) / 1_073_741_824).rounded()))" }

    /// History is kept as a percentage of installed memory and shown in gigabytes.
    static func memoryAmount(_ percent: Double, total: UInt64?, withUnit: Bool = true) -> String {
        guard let total else { return "\(Int(percent.rounded()))" + (withUnit ? "%" : "") }
        return Format.gigabytes(UInt64(max(0, percent) / 100 * Double(total))) + (withUnit ? " GB" : "")
    }

    static func memoryRange(_ percent: ClosedRange<Double>, total: UInt64?) -> String {
        "\(memoryAmount(percent.lowerBound, total: total, withUnit: false)) to \(memoryAmount(percent.upperBound, total: total))"
    }

    static func memoryCaption(_ state: ReadingState, at now: Date, interval: TimeInterval) -> String {
        switch state {
        case .loading: return "Reading memory"
        case .unavailable, .failed: return "Memory unavailable"
        case let .available(date):
            return state.isStale(at: now, interval: interval) ? heldCaption("Memory", readAt: date, now: now) : "Memory used"
        }
    }

    /// The app rows RAM shows, or why there are none.
    enum RunningApps: Equatable {
        case ranked([AppMemory])
        case message(String)

        static let limit = 10
        static let sampling = RunningApps.message("Sampling")

        init(_ apps: [AppMemory], state: ReadingState, at now: Date) {
            switch state {
            case let .available(date):
                self = !Updraft.isCurrent(date, at: now) ? .message("Waiting for a fresh sample")
                    : apps.isEmpty ? .message("No active apps in this sample")
                    : .ranked(Array(apps.prefix(Self.limit)))
            case .loading: self = .sampling
            case .unavailable, .failed: self = .message("App memory unavailable")
            }
        }
    }
}

extension MemoryPressure {
    var updraftInk: Updraft.Ink {
        switch self {
        case .normal: .primary
        case .warn: Updraft.Ink(rgb: Updraft.pressureWarn)
        case .critical: Updraft.Ink(rgb: Updraft.pressureCritical)
        }
    }
}
