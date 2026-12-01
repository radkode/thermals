import AppKit

struct ThermalSession: Codable, Equatable {
    let startedAt: Date
    var lastObservedAt: Date
    var endedAt: Date?
    var interrupted = false
    var hasGaps = false
    var peak: Double?
    var peakSource: TemperatureSource?
    var elapsedSeconds: TimeInterval?
    var observedSeconds: TimeInterval = 0
    var pressureSeconds: TimeInterval = 0
    var energyWh = 0.0
    var powerSeconds: TimeInterval = 0
    private var previousWatts: Double?
    private var previousPressure = false
    private var hasSample = false

    init(at date: Date) { startedAt = date; lastObservedAt = date }
    var duration: TimeInterval { elapsedSeconds ?? max(0, (endedAt ?? lastObservedAt).timeIntervalSince(startedAt)) }

    mutating func observe(at date: Date, celsius: Double?, pressure: ProcessInfo.ThermalState, watts: Double?,
                          source: TemperatureSource? = nil, elapsed: TimeInterval? = nil,
                          duration: TimeInterval? = nil, interrupted: Bool = false) {
        guard endedAt == nil else { return }
        let wallElapsed = date.timeIntervalSince(lastObservedAt)
        let elapsed = hasSample ? (elapsed ?? wallElapsed) : (duration ?? wallElapsed)
        guard elapsed >= 0 else { hasGaps = true; previousWatts = nil; previousPressure = false; hasSample = false; return }
        let pressured = pressure == .serious || pressure == .critical
        let watts = watts.flatMap { $0.isFinite && $0 > 0 && $0 < 500 ? $0 : nil }
        if hasSample && !interrupted && elapsed <= 30 {
            observedSeconds += elapsed
            if pressured && previousPressure { pressureSeconds += elapsed }
            if let previousWatts, let watts {
                energyWh += (previousWatts + watts) / 2 * elapsed / 3600
                powerSeconds += elapsed
            }
        } else if interrupted || elapsed > 30 { hasGaps = true }
        if let celsius, celsius.isFinite, peak.map({ celsius > $0 }) ?? true {
            peak = celsius
            peakSource = source
        }
        elapsedSeconds = duration
        lastObservedAt = date
        previousWatts = watts
        previousPressure = pressured
        hasSample = true
    }

    func receipt(unit: TemperatureUnit) -> String {
        let energy = powerSeconds > 0 ? String(format: "%.2f Wh", energyWh) : "unavailable"
        return """
        THERMALS · SESSION RECEIPT
        \(startedAt.formatted(date: .abbreviated, time: .standard))
        Duration: \(Format.duration(duration))
        Observed: \(Format.duration(observedSeconds))
        Peak \(peakSource?.title ?? "temperature"): \(peak.map { "\(Int(unit.value($0).rounded()))\(unit.title)" } ?? "unavailable")
        Serious/critical pressure: \(Format.duration(pressureSeconds)) observed
        Whole-system energy: \(energy) over \(Format.duration(powerSeconds)) of measured power
        \(interrupted ? "Recording interrupted at the last observation." : "Recording stopped by you.")\(hasGaps ? " Gaps excluded." : "")
        Energy includes all work on this Mac, not just your build or render. Pressure time counts intervals serious/critical at both ends. No process names included.
        """
    }
}

struct ThermalSessions: Codable, Equatable {
    static let storageKey = "thermalSessions"
    private(set) var current: ThermalSession?
    private(set) var last: ThermalSession?

    mutating func start(at date: Date) {
        guard current == nil else { return }
        current = ThermalSession(at: date)
    }

    mutating func observe(at date: Date, celsius: Double?, pressure: ProcessInfo.ThermalState, watts: Double?,
                          source: TemperatureSource? = nil, elapsed: TimeInterval? = nil,
                          duration: TimeInterval? = nil, interrupted: Bool = false) {
        current?.observe(at: date, celsius: celsius, pressure: pressure, watts: watts, source: source,
                         elapsed: elapsed, duration: duration, interrupted: interrupted)
    }

    mutating func finish(interrupted: Bool = false) {
        guard var session = current else { return }
        session.endedAt = session.lastObservedAt
        session.interrupted = interrupted
        last = session
        current = nil
    }
}

extension ThermalSession {
    static let help = "Start before a build or render and stop afterward for a local receipt. Measures the whole Mac and retains the latest completed session. Missing intervals are not estimated."

    /// Whether the receipt reached the clipboard.
    func copyReceipt(unit: TemperatureUnit) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(receipt(unit: unit), forType: .string)
    }
}
