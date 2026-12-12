import Foundation

struct HeatEpisode: Codable, Equatable, Identifiable {
    var id: Date { startedAt }
    let startedAt: Date
    var lastObservedAt: Date
    var endedAt: Date?
    var interrupted = false
    var peak: Double?
    var peakSource: TemperatureSource?
    var elapsedSeconds: TimeInterval?
    var pressureSeconds: TimeInterval = 0
    var systemWatts: Double?
    var gpuWatts: Double?
    var topCPU: String?
    var duration: TimeInterval { elapsedSeconds ?? max(0, lastObservedAt.timeIntervalSince(startedAt)) }
}

struct HeatEpisodeRecorder: Codable, Equatable {
    static let storageKey = "heatEpisodes"
    static let maximumGap: TimeInterval = 30
    static let recoveryCelsius = 75.0
    static let recoveryDuration: TimeInterval = 30
    private(set) var current: HeatEpisode?
    private(set) var recent: [HeatEpisode] = []
    private var previousPressure = false
    private var recoverySeconds: TimeInterval?

    static func isRecovering(celsius: Double?, pressure: ProcessInfo.ThermalState) -> Bool {
        guard let celsius else { return false }
        return celsius < recoveryCelsius && pressure != .serious && pressure != .critical
    }

    mutating func observe(at date: Date, celsius: Double?, pressure: ProcessInfo.ThermalState,
                          systemWatts: Double?, gpuWatts: Double?, activity: HeatActivity?,
                          source: TemperatureSource? = nil, elapsed: TimeInterval? = nil, interrupted: Bool = false,
                          observationSeconds: TimeInterval? = nil, recoveryIsFresh: Bool = true) {
        let pressured = pressure == .serious || pressure == .critical
        let activeProcess = activity.flatMap { $0.isFresh(at: date, elapsed: observationSeconds) ? $0.process?.name : nil }
        var gap: TimeInterval = 0
        if let current {
            gap = elapsed ?? date.timeIntervalSince(current.lastObservedAt)
            if interrupted || !(0...Self.maximumGap).contains(gap) || (celsius == nil && !pressured) {
                finish(interrupted: true)
                gap = 0
            }
        }
        if current == nil {
            guard (celsius ?? 0) >= 85 || pressured else { return }
            current = HeatEpisode(startedAt: date, lastObservedAt: date)
        }
        guard var episode = current else { return }
        episode.elapsedSeconds = episode.duration + gap
        if pressured && previousPressure { episode.pressureSeconds += gap }
        episode.lastObservedAt = date
        if let celsius, episode.peak.map({ celsius > $0 }) ?? true {
            episode.peak = celsius
            episode.peakSource = source
            episode.topCPU = activeProcess
        } else if episode.topCPU == nil {
            episode.topCPU = activeProcess
        }
        if let systemWatts { episode.systemWatts = max(episode.systemWatts ?? 0, systemWatts) }
        if let gpuWatts { episode.gpuWatts = max(episode.gpuWatts ?? 0, gpuWatts) }
        current = episode
        previousPressure = pressured
        if Self.isRecovering(celsius: celsius, pressure: pressure) {
            if !recoveryIsFresh { recoverySeconds = nil }
            recoverySeconds = recoverySeconds.map { $0 + gap } ?? 0
            if (recoverySeconds ?? 0) >= Self.recoveryDuration { finish(interrupted: false) }
        } else { recoverySeconds = nil }
    }

    mutating func finish(interrupted: Bool) {
        guard var episode = current else { return }
        episode.endedAt = episode.lastObservedAt
        episode.interrupted = interrupted
        recent.insert(episode, at: 0)
        recent = Array(recent.prefix(8))
        current = nil
        previousPressure = false
        recoverySeconds = nil
    }
}

extension HeatEpisode {
    static let help = "Inspect recent heat episodes. Starts at 85°C or serious pressure; ends after 30 seconds below 75°C without serious pressure. Up to eight completed episodes are kept on this Mac."
    static let summaryNote = "Pressure time counts intervals observed as serious or critical at both ends. Activity is not proof of heat causation."

    func summary(unit: TemperatureUnit) -> String {
        let power = systemWatts.map { " Peak system \(Format.watts($0))." } ?? ""
        let gpu = gpuWatts.map { " Peak GPU \(Format.watts($0))." } ?? ""
        let activity = topCPU.map { " Top CPU sampled: \($0)." } ?? ""
        let temperature = peak.map { "\(Format.degrees($0, unit: unit))\(peakSource.map { " (\($0.title))" } ?? "")" } ?? "unavailable"
        return "\(Format.clock(startedAt)) · \(Format.duration(duration)) observed · peak \(temperature). Serious/critical pressure: \(Format.duration(pressureSeconds)).\(power)\(gpu)\(activity)\(interrupted ? " Recording interrupted; unobserved time excluded." : "")"
    }
}
