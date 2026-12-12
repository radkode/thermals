import Foundation
import Observation

struct TimedValue: Equatable {
    let date: Date
    let value: Double
    var segment = 0
    var source: TemperatureSource?
}

enum ReadingState: Equatable {
    case loading, available(Date), unavailable, failed

    var sampledAt: Date? {
        if case let .available(date) = self { date } else { nil }
    }

    func isStale(at now: Date, interval: TimeInterval) -> Bool {
        sampledAt.map { !(-2...max(15, interval * 2)).contains(now.timeIntervalSince($0)) } ?? false
    }

    func isCurrent(at now: Date, interval: TimeInterval) -> Bool { sampledAt != nil && !isStale(at: now, interval: interval) }
}

@MainActor
@Observable
final class Monitor {
    /// How far back the LAST 3 MIN meters reach, whatever the sampling rate.
    nonisolated static let historyWindow: TimeInterval = 180

    private(set) var selectedTemperature: CPUTemperature?
    var cpuTemperature: Double? { selectedTemperature?.celsius }
    private(set) var cpuLoad: Double?
    private(set) var sensors: [SensorReading] = []
    private(set) var thermalState = ProcessInfo.processInfo.thermalState
    /// CPU temperature readings, oldest first, covering `historyWindow`.
    private(set) var history: [TimedValue] = []
    private(set) var temperatureHour = TemperatureHour()
    private(set) var cooldown = CooldownReminder()
    private(set) var coreLoads: [CoreLoad] = []
    /// Total CPU load in percent, oldest first, covering `historyWindow`.
    private(set) var loadHistory: [TimedValue] = []
    private(set) var processes: [ProcessLoad] = []
    /// Load the sampled processes don't account for (`kernel_task` and processes that came and went), in percent of one core. Derived, not measured.
    private(set) var hiddenLoad: Double?
    private(set) var memory: MemoryReading?
    /// Memory in use in percent of physical memory, oldest first, covering `historyWindow`.
    private(set) var memoryHistory: [TimedValue] = []
    private(set) var appMemory: [AppMemory] = []
    /// Empty on fanless Macs and when the SMC can't be opened.
    private(set) var fans: [FanReading] = []
    /// Whole-system power in watts, from the SMC.
    private(set) var systemPower: Double?
    /// GPU power in watts, from IOReport; nil until its energy counter has moved.
    private(set) var gpuPower: Double?
    private(set) var dailyPeak: DailyPeak?
    private(set) var heatActivity: HeatActivity?
    private(set) var episodes = HeatEpisodeRecorder()
    private(set) var powerSource: PowerSourceReading?
    private(set) var sessions = ThermalSessions()
    private(set) var temperatureState = ReadingState.loading
    private(set) var cpuState = ReadingState.loading
    private(set) var memoryState = ReadingState.loading
    private(set) var fanState = ReadingState.loading
    private(set) var sensorBatchState = ReadingState.loading
    private(set) var processState = ReadingState.loading
    private(set) var appMemoryState = ReadingState.loading

    var rate = SampleRate.six {
        didSet {
            guard rate != oldValue else { return }
            defaults.set(rate.rawValue, forKey: Self.rateKey)
            if timer != nil { schedule() }
        }
    }
    static let rateKey = "sampleRate"

    /// Process sampling costs a pass over every pid, so it runs only while a view asks for it.
    var samplesProcesses = false {
        didSet {
            guard samplesProcesses != oldValue, collectProcesses != nil else { return }
            processEpoch += 1
            processTask?.cancel()
            processSampler.reset()
            processes = []
            hiddenLoad = nil
            processState = .loading
            if samplesProcesses { sampleProcesses() }
        }
    }

    /// Footprints cost a pass over every pid, so they are read only while a view asks for them.
    var samplesAppMemory = false {
        didSet {
            guard samplesAppMemory != oldValue, collectAppMemory != nil else { return }
            appMemoryEpoch += 1
            appMemory = []
            appMemoryState = .loading
            if samplesAppMemory { sampleAppMemory() }
        }
    }

    @ObservationIgnored private var defaults = UserDefaults.standard
    @ObservationIgnored private var collect: (@Sendable () async -> SensorSample)?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var collectAppMemory: (@Sendable () async -> [AppMemory]?)?
    @ObservationIgnored private var collectProcesses: (@Sendable () async -> ProcessSnapshot?)?
    @ObservationIgnored private var appMemoryTask: Task<Void, Never>?
    @ObservationIgnored private var appMemoryEpoch = 0
    @ObservationIgnored private var stoppingSession = false
    /// Live monitors only; previews keep a fixed peak and never sample or persist.
    @ObservationIgnored private var tracksPeak = false
    @ObservationIgnored private var peakSampledAt: TimeInterval?
    @ObservationIgnored private var peakTask: Task<Void, Never>?
    @ObservationIgnored private let activitySampler = ActivitySampler()
    @ObservationIgnored private var activityTask: Task<Void, Never>?
    @ObservationIgnored private var activityRequestedAt: TimeInterval?
    @ObservationIgnored private var previousObservation: (date: Date, seconds: TimeInterval)?
    @ObservationIgnored private var sessionStartedAt: TimeInterval?
    @ObservationIgnored private var sleepGeneration = 0
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var coreNames: [(logicalID: Int, name: String, cluster: CoreCluster?)] = []
    @ObservationIgnored private let processSampler = ProcessSampler()
    @ObservationIgnored private var previousTicks: [CPUTicks]?
    /// Live monitors only; previews and snapshots never notify.
    @ObservationIgnored private var heatAlerts: HeatAlerts?
    @ObservationIgnored private var cooldownGeneration = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var processTask: Task<Void, Never>?
    /// Bumped whenever sampling starts or stops, so a snapshot from before the change is dropped.
    @ObservationIgnored private var processEpoch = 0

    var menuBarLevel: HeatLevel? { HeatLevel.menuBar(celsius: cpuTemperature?.rounded(), thermalState: thermalState) }

    /// Fixed readings with no sampling, for previews and snapshots.
    init(
        sensors: [SensorReading],
        cpuLoad: Double?,
        thermalState: ProcessInfo.ThermalState,
        history: [TimedValue],
        temperatureHour: TemperatureHour = TemperatureHour(),
        coreLoads: [CoreLoad] = [],
        loadHistory: [TimedValue] = [],
        processes: [ProcessLoad] = [],
        hiddenLoad: Double? = nil,
        memory: MemoryReading? = nil,
        memoryHistory: [TimedValue] = [],
        appMemory: [AppMemory] = [],
        fans: [FanReading] = [],
        systemPower: Double? = nil,
        gpuPower: Double? = nil,
        dailyPeak: DailyPeak? = nil,
        heatActivity: HeatActivity? = nil,
        episodes: HeatEpisodeRecorder = HeatEpisodeRecorder(),
        cooldown: CooldownReminder = CooldownReminder(),
        powerSource: PowerSourceReading? = nil,
        sessions: ThermalSessions = ThermalSessions(),
        sampledAt: Date? = nil,
        temperatureState: ReadingState? = nil,
        memoryState: ReadingState? = nil,
        processState: ReadingState? = nil,
        appMemoryState: ReadingState? = nil,
        fanState: ReadingState? = nil,
        collect: (@Sendable () async -> SensorSample)? = nil,
        collectAppMemory: (@Sendable () async -> [AppMemory]?)? = nil,
        collectProcesses: (@Sendable () async -> ProcessSnapshot?)? = nil
    ) {
        self.sensors = TemperatureSensors.byName(sensors)
        selectedTemperature = TemperatureSensors.cpuTemperature(from: self.sensors)
        self.cpuLoad = cpuLoad
        self.thermalState = thermalState
        self.history = history
        self.temperatureHour = temperatureHour
        self.coreLoads = coreLoads
        self.loadHistory = loadHistory
        self.processes = processes
        self.hiddenLoad = hiddenLoad
        self.memory = memory
        self.memoryHistory = memoryHistory
        self.appMemory = appMemory
        self.fans = fans
        self.systemPower = systemPower
        self.gpuPower = gpuPower
        self.dailyPeak = dailyPeak
        self.heatActivity = heatActivity
        self.episodes = episodes
        self.cooldown = cooldown
        self.powerSource = powerSource
        self.sessions = sessions
        let now = sampledAt ?? history.last?.date ?? loadHistory.last?.date ?? memoryHistory.last?.date ?? Date.now
        self.temperatureState = temperatureState ?? (cpuTemperature == nil ? .unavailable : .available(now))
        cpuState = cpuLoad == nil ? .unavailable : .available(now)
        self.memoryState = memoryState ?? (memory == nil ? .unavailable : .available(now))
        self.fanState = fanState ?? .available(now)
        sensorBatchState = .available(now)
        self.processState = processState ?? .available(now)
        self.appMemoryState = appMemoryState ?? .available(now)
        self.collect = collect
        self.collectAppMemory = collectAppMemory
        self.collectProcesses = collectProcesses
    }

    init(defaults: UserDefaults = .standard, collect: (@Sendable () async -> SensorSample)? = nil) {
        self.defaults = defaults
        let collector = SensorCollector()
        self.collect = collect ?? { await collector.sample() }
        collectAppMemory = {
            await Task.detached(priority: .utility) {
                let trace = PerformanceTrace.signpost.beginInterval("Collect app footprints")
                defer { PerformanceTrace.signpost.endInterval("Collect app footprints", trace) }
                return MemoryStats.appFootprints().map(MemoryStats.ranked)
            }.value
        }
        collectProcesses = { await Task.detached(priority: .utility) { ProcessSampler.snapshot() }.value }
        rate = defaults.string(forKey: Self.rateKey).flatMap(SampleRate.init(rawValue:)) ?? .six
        heatAlerts = HeatAlerts(activitySampler: activitySampler)
        tracksPeak = true
        if let data = defaults.data(forKey: ThermalSessions.storageKey),
           var saved = try? JSONDecoder().decode(ThermalSessions.self, from: data) {
            saved.finish(interrupted: true)
            sessions = saved
            saveSessions()
        }
        if let data = defaults.data(forKey: HeatEpisodeRecorder.storageKey),
           var saved = try? JSONDecoder().decode(HeatEpisodeRecorder.self, from: data) {
            let wasRecording = saved.current != nil
            saved.finish(interrupted: true)
            episodes = saved
            if wasRecording { saveEpisodes() }
        }
        dailyPeak = defaults.data(forKey: DailyPeak.storageKey).flatMap { try? JSONDecoder().decode(DailyPeak.self, from: $0) }
        schedule()
        Task { [weak self] in
            await self?.refresh()
            #if DEBUG
            if CommandLine.arguments.contains("-heatAlertTest"), let self {
                heatAlerts?.send(selectedTemperature, thermalState: thermalState)
            }
            #endif
            try? await Task.sleep(for: .seconds(1))
            await self?.refresh()
        }
    }

    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: rate.seconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() async {
        guard !sleeping else { return }
        if let refreshTask { await refreshTask.value; return }
        guard let collect else { return }
        let generation = sleepGeneration
        let task = Task { [weak self] in
            let sample = await collect()
            guard let self else { return }
            if generation == sleepGeneration { apply(sample) }
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    func requestCooldown(for id: HeatEpisode.ID, authorize: () async -> Bool) async {
        guard heatAlerts != nil, episodes.current?.id == id, temperatureState.isCurrent(at: .now, interval: rate.seconds) else { return }
        let generation = cooldownGeneration
        guard await authorize(), generation == cooldownGeneration,
              temperatureState.isCurrent(at: .now, interval: rate.seconds) else { return }
        cooldown.arm(for: id, in: episodes)
    }

    func cancelCooldown() {
        cooldownGeneration += 1
        if cooldown.episodeID != nil { cooldown.cancel() }
        heatAlerts?.cancelCooldownDelivery()
    }

    func prepareForSleep() {
        PerformanceTrace.signpost.emitEvent("Will sleep")
        cancelCooldown()
        sleeping = true
        sleepGeneration += 1
        interrupted = true
        previousTicks = nil
        if episodes.current != nil {
            episodes.finish(interrupted: true)
            saveEpisodes()
        }
    }

    func resumeAfterSleep() async {
        if !sleeping { return }
        PerformanceTrace.signpost.emitEvent("Did wake")
        sleeping = false
        await refreshTask?.value
        if interrupted { await refresh() }
    }

    private func apply(_ sample: SensorSample) {
        let trace = PerformanceTrace.signpost.beginInterval("Publish readings")
        defer { PerformanceTrace.signpost.endInterval("Publish readings", trace) }
        let now = sample.date
        let seconds = sample.observationSeconds
        let elapsed = previousObservation.map { seconds - $0.seconds }
        if let previousObservation, let elapsed, abs(now.timeIntervalSince(previousObservation.date) - elapsed) > 2 {
            history.removeAll()
            temperatureHour = TemperatureHour()
            cancelCooldown()
            loadHistory.removeAll()
            memoryHistory.removeAll()
            heatActivity = nil
        }
        previousObservation = (now, seconds)
        let resumed = interrupted
        interrupted = false
        sensorBatchState = .available(now)
        sensors = sample.sensors
        selectedTemperature = TemperatureSensors.cpuTemperature(from: sensors)
        temperatureState = cpuTemperature == nil ? .unavailable : .available(now)
        thermalState = sample.thermalState
        memory = sample.memory
        memoryState = memory == nil ? .failed : .available(now)
        heatAlerts?.observe(selectedTemperature, thermalState: thermalState, at: seconds, interrupted: resumed)
        let fanReadings = sample.fans
        fans = fanReadings ?? []
        if let fanReadings {
            fanState = fanReadings.isEmpty || fanReadings.contains { $0.rpm != nil } ? .available(now) : .failed
        } else { fanState = .unavailable }
        systemPower = sample.systemPower
        powerSource = sample.powerSource
        gpuPower = sample.gpuPower
        if tracksPeak {
            if sessions.current != nil {
                let duration = sessionStartedAt.flatMap { start in sample.elapsed.map { max(0, $0 - start) } }
                sessions.observe(at: now, celsius: cpuTemperature, pressure: thermalState, watts: systemPower,
                                 source: selectedTemperature?.source, power: powerSource?.state, elapsed: elapsed,
                                 duration: duration, interrupted: resumed)
                saveSessions()
            }
            let previous = episodes
            let continuous = elapsed.map { (0...max(15, rate.seconds * 2)).contains($0) } ?? false
            episodes.observe(at: now, celsius: cpuTemperature, pressure: thermalState,
                             systemWatts: systemPower, gpuWatts: gpuPower, activity: heatActivity,
                             source: selectedTemperature?.source, elapsed: elapsed, interrupted: resumed, observationSeconds: sample.elapsed,
                             recoveryIsFresh: continuous)
            let fresh = continuous && temperatureState.isCurrent(at: .now, interval: rate.seconds)
            if !fresh { cancelCooldown() }
            else if cooldown.episodeID != nil, cooldown.observe(episodes, fresh: fresh) { heatAlerts?.sendCooldown() }
            if episodes != previous { saveEpisodes() }
        }
        coreNames = CoreLayout.names(for: sample.cores)
        updateCPU(ticks: sample.ticks, at: now)
        if let reading = temperatureHour.observe(selectedTemperature, at: now, segment: sleepGeneration, interval: rate.seconds) {
            history.append(reading)
        }
        if tracksPeak, let selectedTemperature { trackPeak(selectedTemperature, at: now, seconds: seconds) }
        if let memory { memoryHistory.append(TimedValue(date: now, value: memory.usedPercent, segment: sleepGeneration)) }
        pruneHistory(at: now)
        if HeatActivity.shouldSample(celsius: cpuTemperature, pressure: thermalState,
                                     trend: TemperatureTrend(history, now: now)) {
            sampleHeatActivity(at: seconds)
        }
        if samplesAppMemory { sampleAppMemory() }
        if samplesProcesses { sampleProcesses() }
    }

    private func trackPeak(_ temperature: CPUTemperature, at now: Date, seconds: TimeInterval) {
        let peak = DailyPeak.updated(dailyPeak, celsius: temperature.celsius, source: temperature.source, at: now)
        if peak != dailyPeak { setPeak(peak) }
        guard peakTask == nil, peak.needsAttribution(at: now, lastSampled: nil),
              peakSampledAt.map({ seconds - $0 >= DailyPeak.attributionInterval }) ?? true else { return }
        peakSampledAt = seconds
        let date = peak.date
        peakTask = Task { [weak self] in
            guard let self else { return }
            let activity = await activitySampler.sample()
            let culprit = activity.process
            heatActivity = activity
            peakTask = nil
            if let current = dailyPeak { setPeak(current.attributed(culprit?.name, for: date)) }
        }
    }

    private func setPeak(_ peak: DailyPeak) {
        dailyPeak = peak
        if let data = try? JSONEncoder().encode(peak) { defaults.set(data, forKey: DailyPeak.storageKey) }
    }

    private func sampleHeatActivity(at now: TimeInterval) {
        guard tracksPeak, !samplesProcesses, activityTask == nil,
              activityRequestedAt.map({ now - $0 >= 30 }) ?? true else { return }
        activityRequestedAt = now
        activityTask = Task { [weak self] in
            guard let self else { return }
            heatActivity = await activitySampler.sample()
            activityTask = nil
        }
    }

    func startSession() async {
        await refreshTask?.value
        guard tracksPeak, sessions.current == nil else { return }
        sessions.start(at: .now)
        sessionStartedAt = SensorSample.elapsedNow
        await refresh()
    }

    func stopSession() async {
        guard tracksPeak, sessions.current != nil, !stoppingSession else { return }
        stoppingSession = true
        defer { stoppingSession = false }
        await refreshTask?.value
        await refresh()
        sessions.finish()
        sessionStartedAt = nil
        saveSessions()
    }

    func labelSession(id: UUID, _ label: String) {
        sessions.label(id: id, label)
        if tracksPeak { saveSessions() }
    }

    func removeSession(id: UUID) {
        sessions.remove(id: id)
        if tracksPeak { saveSessions() }
    }

    private func saveSessions() {
        if let data = try? JSONEncoder().encode(sessions) { defaults.set(data, forKey: ThermalSessions.storageKey) }
    }

    private func saveEpisodes() {
        if let data = try? JSONEncoder().encode(episodes) { defaults.set(data, forKey: HeatEpisodeRecorder.storageKey) }
    }

    func updateCPU(ticks: [CPUTicks]?, at now: Date) {
        cpuLoad = nil
        coreLoads = []
        defer { previousTicks = ticks }
        guard let ticks, !ticks.isEmpty else { cpuState = .failed; return }
        guard let previousTicks, previousTicks.count == ticks.count else { cpuState = .loading; return }
        guard let usage = CPULoad.usage(from: previousTicks, to: ticks)
        else { cpuState = .failed; return }
        cpuLoad = usage
        cpuState = .available(now)
        let names = coreNames.count == ticks.count ? coreNames : CoreLayout.names(for: ticks.indices.map { CoreInfo(logicalID: $0, cluster: nil) })
        coreLoads = names.compactMap { core in
            guard core.logicalID < ticks.count,
                  let usage = CPULoad.usage(from: previousTicks[core.logicalID], to: ticks[core.logicalID])
            else { return nil }
            return CoreLoad(name: core.name, cluster: core.cluster, usage: usage)
        }
        loadHistory.append(TimedValue(date: now, value: usage * 100, segment: sleepGeneration))
    }

    func pruneHistory(at now: Date) {
        history.removeAll { now.timeIntervalSince($0.date) > Self.historyWindow }
        loadHistory.removeAll { now.timeIntervalSince($0.date) > Self.historyWindow }
        memoryHistory.removeAll { now.timeIntervalSince($0.date) > Self.historyWindow }
    }

    private func sampleAppMemory() {
        guard appMemoryTask == nil, samplesAppMemory, let collectAppMemory else { return }
        let epoch = appMemoryEpoch
        appMemoryTask = Task { [weak self] in
            let date = Date.now
            let apps = await collectAppMemory()
            guard let self else { return }
            appMemoryTask = nil
            guard epoch == appMemoryEpoch, samplesAppMemory else {
                if samplesAppMemory { sampleAppMemory() }
                return
            }
            appMemory = apps ?? []
            appMemoryState = apps == nil ? .failed : .available(date)
        }
    }

    private func sampleProcesses() {
        guard processTask == nil, let collectProcesses else { return }
        let epoch = processEpoch
        processTask = Task { [weak self] in
            guard let self else { return }
            defer {
                processTask = nil
                if epoch != processEpoch, samplesProcesses { sampleProcesses() }
            }
            for attempt in 0..<2 {
                guard !Task.isCancelled else { return }
                let snapshot = await collectProcesses()
                guard !Task.isCancelled, epoch == processEpoch, samplesProcesses else { return }
                guard let snapshot else {
                    processSampler.reset()
                    processes = []
                    hiddenLoad = nil
                    processState = .failed
                    return
                }
                if let sample = processSampler.sample(snapshot) {
                    processes = sample.ranked
                    let date = Date.now
                    processState = .available(date)
                    heatActivity = activitySampler.record(sample.ranked.first, at: date, elapsed: SensorSample.elapsedNow)
                    hiddenLoad = cpuLoad.map { Self.hiddenLoad(totalFraction: $0, cores: coreLoads.count, visibleTotal: sample.visibleTotal) }
                    return
                }
                processState = .loading
                if attempt == 0 {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
        }
    }

    /// Whole-CPU load expressed in one-core percent, minus what visible processes used; never negative.
    nonisolated static func hiddenLoad(totalFraction: Double, cores: Int, visibleTotal: Double) -> Double {
        max(0, totalFraction * Double(cores) * 100 - visibleTotal)
    }

}
