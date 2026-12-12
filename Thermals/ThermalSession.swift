import AppKit

struct ThermalSession: Codable, Equatable, Identifiable {
    let id: UUID
    let startedAt: Date
    var lastObservedAt: Date
    var endedAt: Date?
    fileprivate(set) var workload: String?
    var interrupted = false
    var hasGaps = false
    var peak: Double?
    var peakSource: TemperatureSource?
    struct StartContext: Codable, Equatable {
        let temperature: Double?
        let source: TemperatureSource?
        let power: PowerSourceReading.State?
        var consistentTemperature: Bool
    }
    private(set) var startContext: StartContext?
    var elapsedSeconds: TimeInterval?
    var observedSeconds: TimeInterval = 0
    var pressureSeconds: TimeInterval = 0
    var energyWh = 0.0
    var powerSeconds: TimeInterval = 0
    private var previousWatts: Double?
    private var previousPressure = false
    private var hasSample = false

    init(at date: Date) { id = UUID(); startedAt = date; lastObservedAt = date }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        lastObservedAt = try values.decode(Date.self, forKey: .lastObservedAt)
        endedAt = try values.decodeIfPresent(Date.self, forKey: .endedAt)
        workload = try values.decodeIfPresent(String.self, forKey: .workload)
        interrupted = try values.decode(Bool.self, forKey: .interrupted)
        hasGaps = try values.decode(Bool.self, forKey: .hasGaps)
        peak = try values.decodeIfPresent(Double.self, forKey: .peak)
        peakSource = try values.decodeIfPresent(TemperatureSource.self, forKey: .peakSource)
        startContext = try values.decodeIfPresent(StartContext.self, forKey: .startContext)
        elapsedSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .elapsedSeconds)
        observedSeconds = try values.decode(TimeInterval.self, forKey: .observedSeconds)
        pressureSeconds = try values.decode(TimeInterval.self, forKey: .pressureSeconds)
        energyWh = try values.decode(Double.self, forKey: .energyWh)
        powerSeconds = try values.decode(TimeInterval.self, forKey: .powerSeconds)
        previousWatts = try values.decodeIfPresent(Double.self, forKey: .previousWatts)
        previousPressure = try values.decode(Bool.self, forKey: .previousPressure)
        hasSample = try values.decode(Bool.self, forKey: .hasSample)
    }

    var duration: TimeInterval { elapsedSeconds ?? max(0, (endedAt ?? lastObservedAt).timeIntervalSince(startedAt)) }

    mutating func observe(at date: Date, celsius: Double?, pressure: ProcessInfo.ThermalState, watts: Double?,
                          source: TemperatureSource? = nil, power: PowerSourceReading.State? = nil, elapsed: TimeInterval? = nil,
                          duration: TimeInterval? = nil, interrupted: Bool = false) {
        guard endedAt == nil else { return }
        let wallElapsed = date.timeIntervalSince(lastObservedAt)
        let elapsed = hasSample ? (elapsed ?? wallElapsed) : (duration ?? wallElapsed)
        guard elapsed >= 0 else { hasGaps = true; previousWatts = nil; previousPressure = false; hasSample = false; return }
        let temperature = celsius.flatMap { $0.isFinite ? $0 : nil }
        if startContext == nil {
            startContext = StartContext(temperature: temperature, source: source, power: power,
                                        consistentTemperature: temperature != nil && source != nil)
        } else if temperature == nil || source != startContext?.source {
            startContext?.consistentTemperature = false
        }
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
        if let temperature, peak.map({ temperature > $0 }) ?? true {
            peak = temperature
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
    static let limit = 10
    private(set) var current: ThermalSession?
    private(set) var last: ThermalSession?
    private(set) var previous: ThermalSession?
    private var older: [ThermalSession]?

    // Keep the original last and previous keys readable by earlier versions.
    private(set) var history: [ThermalSession] {
        get { [last, previous].compactMap { $0 } + (older ?? []) }
        set {
            last = newValue.first
            previous = newValue.dropFirst().first
            older = newValue.count > 2 ? Array(newValue.dropFirst(2).prefix(Self.limit - 2)) : nil
        }
    }

    mutating func start(at date: Date) {
        guard current == nil else { return }
        current = ThermalSession(at: date)
    }

    mutating func observe(at date: Date, celsius: Double?, pressure: ProcessInfo.ThermalState, watts: Double?,
                          source: TemperatureSource? = nil, power: PowerSourceReading.State? = nil, elapsed: TimeInterval? = nil,
                          duration: TimeInterval? = nil, interrupted: Bool = false) {
        current?.observe(at: date, celsius: celsius, pressure: pressure, watts: watts, source: source, power: power,
                         elapsed: elapsed, duration: duration, interrupted: interrupted)
    }

    mutating func labelLast(_ label: String) {
        if let last { self.label(id: last.id, label) }
    }

    mutating func label(id: UUID, _ label: String) {
        guard let index = history.firstIndex(where: { $0.id == id }) else { return }
        history[index].workload = label.isEmpty ? nil : String(label.prefix(60))
    }

    mutating func remove(id: UUID) {
        history.removeAll { $0.id == id }
    }

    mutating func finish(interrupted: Bool = false) {
        guard var session = current else { return }
        session.endedAt = session.lastObservedAt
        session.interrupted = interrupted
        history.insert(session, at: 0)
        current = nil
    }
}

extension ThermalSession {
    static let help = "Start before a build or render and stop afterward for a local receipt. Measures the whole Mac and keeps the last \(ThermalSessions.limit) receipts here. Missing intervals are not estimated."

    /// Whether the receipt reached the clipboard.
    func copyReceipt(unit: TemperatureUnit) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(receipt(unit: unit), forType: .string)
    }
}
