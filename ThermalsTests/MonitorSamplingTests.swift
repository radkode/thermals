import Foundation
import Testing
@testable import Thermals

@MainActor @Suite(.serialized)
struct MonitorSamplingTests {
    @Test func refreshSuspendsAndConcurrentRequestsShareOneSample() async {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let source = ControlledSensors(sample: SensorSample(date: date, sensors: [SensorReading(id: 1, name: "PMU tdie1", celsius: 42)], fans: []))
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], collect: { await source.read() })
        var entered = 0
        let requests = (0..<20).map { _ in
            Task { @MainActor in
                entered += 1
                await monitor.refresh()
            }
        }
        while entered < 20 { await Task.yield() }
        await source.waitUntilStarted()
        #expect(monitor.cpuTemperature == nil)
        #expect(await source.calls == 1)
        await source.release()
        for request in requests { await request.value }
        #expect(await source.calls == 1)
        #expect(monitor.cpuTemperature == 42)
        #expect(monitor.history == [TimedValue(date: date, value: 42, source: .die)])
        #expect(monitor.temperatureState == .available(date))
        #expect(monitor.fanState == .available(date))
    }

    @Test func completedSamplesKeepSourceTimestampsAndClearFailures() async {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let memory = MemoryReading(total: 100, app: 40, wired: 10, compressed: 5, cached: 25, free: 20, swapUsed: 0, pressure: .normal)
        let source = ControlledSensors(sample: SensorSample(date: date, sensors: [SensorReading(id: 1, name: "PMU tdie1", celsius: 42)],
                                                           memory: memory, fans: [], ticks: [.zero]))
        await source.release()
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], collect: { await source.read() })
        await monitor.refresh()
        #expect(monitor.cpuState == .loading)
        #expect(monitor.memoryState == .available(date))
        var next = await source.sample
        next = SensorSample(date: date.addingTimeInterval(6), sensors: next.sensors, memory: memory, fans: [],
                            ticks: [CPUTicks(user: 25, system: 0, idle: 75, nice: 0)])
        await source.set(next)
        await monitor.refresh()
        #expect(monitor.cpuLoad == 0.25)
        #expect(monitor.loadHistory.last?.date == next.date)
        await source.set(SensorSample(date: date.addingTimeInterval(12)))
        await monitor.refresh()
        #expect(monitor.temperatureState == .unavailable)
        #expect(monitor.memoryState == .failed)
        #expect(monitor.fanState == .unavailable)
        #expect(monitor.cpuState == .failed)
        #expect(monitor.cpuTemperature == nil && monitor.memory == nil && monitor.cpuLoad == nil)
        #expect(monitor.history.count == 2 && monitor.memoryHistory.count == 2 && monitor.loadHistory.count == 1)
        await source.set(SensorSample(date: date.addingTimeInterval(18), ticks: [CPUTicks(user: 30, system: 0, idle: 90, nice: 0)]))
        await monitor.refresh()
        #expect(monitor.cpuState == .loading)
    }

    @Test func missingTemperatureCancelsPendingAuthorizationEvenIfTheEpisodeSurvives() async throws {
        let name = "Thermals.SamplingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date.now
        let sensors = [SensorReading(id: 1, name: "PMU tdie1", celsius: 90)]
        let source = ControlledSensors(sample: SensorSample(date: now.addingTimeInterval(-12), sensors: sensors))
        await source.release()
        let monitor = Monitor(defaults: defaults, collect: { await source.read() })
        await monitor.refresh()
        let episode = try #require(monitor.episodes.current)
        await monitor.requestCooldown(for: episode.id) {
            await source.set(SensorSample(date: now.addingTimeInterval(-6), thermalState: .serious))
            await monitor.refresh()
            await source.set(SensorSample(date: now, sensors: sensors))
            await monitor.refresh()
            return true
        }
        #expect(monitor.episodes.current?.id == episode.id)
        #expect(monitor.cooldown.episodeID == nil)
        await monitor.requestCooldown(for: episode.id) { true }
        #expect(monitor.cooldown.episodeID == episode.id)
        monitor.prepareForSleep()
        #expect(monitor.cooldown.episodeID == nil)
    }

    @Test func oneMissingReadingSplitsBothHeatRanges() async {
        let date = Date(timeIntervalSinceReferenceDate: 0)
        let sensors = [SensorReading(id: 1, name: "PMU tdie1", celsius: 61)]
        let source = ControlledSensors(sample: SensorSample(date: date, sensors: sensors))
        await source.release()
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], collect: { await source.read() })
        await monitor.refresh()
        await source.set(SensorSample(date: date.addingTimeInterval(6)))
        await monitor.refresh()
        await source.set(SensorSample(date: date.addingTimeInterval(12), sensors: sensors))
        await monitor.refresh()
        #expect(monitor.history.map(\.segment) == [0, 1])
        #expect(monitor.temperatureHour.peaks() == monitor.history)
    }

    @Test func sessionsAwaitTheirFreshBoundarySamples() async throws {
        let name = "Thermals.SamplingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let source = SessionSensors()
        let monitor = Monitor(defaults: defaults, collect: { await source.read() })
        await monitor.startSession()
        let first = try #require(monitor.sessions.current)
        #expect(first.peak != nil)
        await monitor.stopSession()
        let last = try #require(monitor.sessions.last)
        #expect(monitor.sessions.current == nil)
        let temperature = await source.lastTemperature
        let date = await source.lastDate
        #expect(last.peak == temperature)
        #expect(last.endedAt == date)
        monitor.labelSession(id: last.id, "8 jobs")
        let restarted = Monitor(defaults: defaults, collect: { await source.read() })
        #expect(restarted.sessions.last?.workload == "8 jobs")
        let data = try #require(defaults.data(forKey: ThermalSessions.storageKey))
        let saved = try JSONDecoder().decode(ThermalSessions.self, from: data)
        #expect(saved == monitor.sessions)
    }

    @Test func relaunchRecoversOnceAndPersistsHistoryEdits() throws {
        let name = "Thermals.SamplingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let fields = """
        "startedAt":0,"lastObservedAt":10,"interrupted":false,"hasGaps":false,"observedSeconds":10,
        "pressureSeconds":0,"energyWh":0,"powerSeconds":0,"previousPressure":false,"hasSample":true
        """
        let legacy = """
        {"current":{\(fields)},"last":{\(fields),"endedAt":10},"previous":{\(fields),"endedAt":10}}
        """
        defaults.set(Data(legacy.utf8), forKey: ThermalSessions.storageKey)
        let source = SessionSensors()
        func launch() -> Monitor { Monitor(defaults: defaults, collect: { await source.read() }) }
        let monitor = launch()
        let runs = monitor.sessions.history
        try #require(runs.count == 3)
        #expect(runs.map(\.interrupted) == [true, false, false])
        #expect(Set(runs.map(\.id)).count == 3)
        #expect(launch().sessions == monitor.sessions)
        monitor.labelSession(id: runs[2].id, "Private build")
        let edited = launch()
        let oldest = try #require(edited.sessions.history.last)
        #expect(oldest.id == runs[2].id && oldest.workload == "Private build")
        #expect(!oldest.receipt(unit: .celsius).contains("Private build"))
        edited.removeSession(id: runs[1].id)
        #expect(launch().sessions.history == [runs[0], oldest])
    }

    @Test func sleepRejectsTheInFlightCollectionAndWakeRefreshes() async {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let old = SensorSample(date: date, sensors: [SensorReading(id: 1, name: "PMU tdie1", celsius: 90)], elapsed: 42)
        let source = ControlledSensors(sample: old)
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], collect: { await source.read() })
        let inFlight = Task { await monitor.refresh() }
        await source.waitUntilStarted()
        monitor.prepareForSleep()
        await source.release()
        await inFlight.value
        #expect(monitor.cpuTemperature == nil)
        await monitor.refresh()
        #expect(await source.calls == 1)
        let wake = date.addingTimeInterval(6)
        await source.set(SensorSample(date: wake, sensors: [SensorReading(id: 2, name: "PMU tdev1", celsius: 45)], elapsed: 48))
        await monitor.resumeAfterSleep()
        #expect(await source.calls == 2)
        #expect(monitor.history == [TimedValue(date: wake, value: 45, segment: 1, source: .pmuFallback)])
    }

    @Test func wallClockJumpsResetChartsWithoutLosingSourceState() async {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let sensor = SensorReading(id: 1, name: "PMU tdie1", celsius: 42)
        let source = ControlledSensors(sample: SensorSample(date: start, sensors: [sensor], elapsed: 0))
        await source.release()
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], collect: { await source.read() })
        await monitor.refresh()
        let back = start.addingTimeInterval(-600)
        let fans = [FanReading(id: 0, rpm: nil, minimum: nil, maximum: nil)]
        await source.set(SensorSample(date: back, sensors: [sensor], fans: fans, elapsed: 6))
        await monitor.refresh()
        #expect(monitor.history.map(\.date) == [back])
        #expect(monitor.temperatureHour.peaks().map(\.date) == [back])
        #expect(monitor.temperatureState == .available(back))
        #expect(monitor.sensorBatchState == .available(back))
        #expect(monitor.fanState == .failed)
        let forward = start.addingTimeInterval(600)
        await source.set(SensorSample(date: forward, sensors: [sensor], fans: [], elapsed: 12))
        await monitor.refresh()
        #expect(monitor.history.map(\.date) == [forward])
        #expect(monitor.temperatureHour.peaks().map(\.date) == [forward])
        #expect(monitor.fanState == .available(forward))
    }

    @Test func stalledBatchAgesOutUntilRetryPublishesFreshCompanions() async {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let fan = FanReading(id: 0, rpm: 0, minimum: 0, maximum: 4000)
        let source = ControlledSensors(sample: SensorSample(date: date, thermalState: .serious, fans: [fan],
                                                           systemPower: 20, gpuPower: 0, ticks: [.zero], elapsed: 0))
        await source.release()
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], collect: { await source.read() })
        await monitor.refresh()
        #expect(monitor.sensorBatchState.isCurrent(at: date, interval: 6))
        #expect(monitor.gpuPower == 0)
        #expect(monitor.fanState.isCurrent(at: date, interval: 6))

        await source.block()
        let request = Task { await monitor.refresh() }
        await source.waitUntilStarted(2)
        let now = date.addingTimeInterval(20)
        #expect(!monitor.sensorBatchState.isCurrent(at: now, interval: 6))
        #expect(!monitor.fanState.isCurrent(at: now, interval: 6))
        let ticks = CPUTicks(user: 20, system: 0, idle: 80, nice: 0)
        await source.set(SensorSample(date: now, thermalState: .nominal, fans: [fan], systemPower: 28, ticks: [ticks], elapsed: 20))
        await source.release()
        await request.value
        #expect(monitor.sensorBatchState.isCurrent(at: now, interval: 6))
        #expect(monitor.cpuState.isCurrent(at: now, interval: 6))
        #expect(monitor.fanState.isCurrent(at: now, interval: 6))
        #expect(monitor.thermalState == .nominal && monitor.systemPower == 28 && monitor.gpuPower == nil)
    }

    @Test func cpuCounterRegressionDropsTheAggregateAndResetsTheBaseline() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [])
        let before = [CPUTicks(user: 100, system: 50, idle: 850, nice: 0), .zero]
        let reset = [CPUTicks(user: 250, system: 50, idle: 800, nice: 0),
                     CPUTicks(user: 0, system: 0, idle: 80, nice: 0)]
        let next = [CPUTicks(user: 270, system: 50, idle: 820, nice: 0),
                    CPUTicks(user: 0, system: 0, idle: 120, nice: 0)]
        monitor.updateCPU(ticks: before, at: date)
        monitor.updateCPU(ticks: reset, at: date.addingTimeInterval(6))
        #expect(monitor.cpuState == .failed)
        #expect(monitor.cpuLoad == nil)
        #expect(monitor.coreLoads.isEmpty && monitor.loadHistory.isEmpty)
        monitor.updateCPU(ticks: next, at: date.addingTimeInterval(12))
        #expect(monitor.cpuLoad == 0.25)
        #expect(monitor.coreLoads.map(\.usage) == [0.5, 0])
        #expect(monitor.loadHistory.map(\.value) == [25])
    }

    @Test func reopeningProcessBoardWaitsForThePreviousScan() async throws {
        let source = ControlledProcesses()
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [],
                              collect: { SensorSample(date: .now) }, collectProcesses: { await source.read() })
        defer {
            monitor.samplesProcesses = false
            source.releaseAll()
        }
        monitor.samplesProcesses = true
        try await eventually { source.calls == 1 }

        monitor.samplesProcesses = false
        monitor.samplesProcesses = true
        await monitor.refresh()
        source.releaseNext()

        try await eventually { source.calls == 2 }
        #expect(monitor.processState == .loading)
        #expect(source.maximumInFlight == 1)
        source.releaseNext()
        try await eventually { monitor.processState == .failed }
    }

    @Test func launchSavesInterruptedHeatEpisodeBeforeSampling() throws {
        let name = "Thermals.SamplingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var active = HeatEpisodeRecorder()
        active.observe(at: date, celsius: 90, pressure: .serious, systemWatts: nil, gpuWatts: nil, activity: nil)
        active.observe(at: date.addingTimeInterval(6), celsius: 91, pressure: .serious,
                       systemWatts: nil, gpuWatts: nil, activity: nil)
        defaults.set(try JSONEncoder().encode(active), forKey: HeatEpisodeRecorder.storageKey)

        let monitor = Monitor(defaults: defaults, collect: { SensorSample(date: .now) })
        let data = try #require(defaults.data(forKey: HeatEpisodeRecorder.storageKey))
        let stored = try JSONDecoder().decode(HeatEpisodeRecorder.self, from: data)
        #expect(stored == monitor.episodes)
        #expect(stored.current == nil)
        #expect(stored.recent.count == 1)
        #expect(stored.recent.first?.endedAt == date.addingTimeInterval(6))
        #expect(stored.recent.first?.interrupted == true)
        let relaunched = Monitor(defaults: defaults, collect: { SensorSample(date: .now) })
        #expect(relaunched.episodes == stored)
    }

    private func eventually(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(condition())
    }
}

@MainActor
private final class ControlledProcesses {
    private(set) var calls = 0
    private(set) var maximumInFlight = 0
    private var pending: [CheckedContinuation<Void, Never>] = []

    func read() async -> ProcessSnapshot? {
        calls += 1
        await withCheckedContinuation {
            pending.append($0)
            maximumInFlight = max(maximumInFlight, pending.count)
        }
        return nil
    }

    func releaseNext() { pending.removeFirst().resume() }

    func releaseAll() {
        for request in pending { request.resume() }
        pending.removeAll()
    }
}

private actor ControlledSensors {
    var sample: SensorSample
    private(set) var calls = 0
    private var blocked = true
    private var pending: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?

    init(sample: SensorSample) { self.sample = sample }
    func read() async -> SensorSample {
        calls += 1
        started?.resume()
        started = nil
        if blocked { await withCheckedContinuation { pending = $0 } }
        return sample
    }
    func waitUntilStarted(_ count: Int = 1) async {
        if calls < count { await withCheckedContinuation { started = $0 } }
    }
    func block() { blocked = true }
    func release() { blocked = false; pending?.resume(); pending = nil }
    func set(_ sample: SensorSample) { self.sample = sample }
}

private actor SessionSensors {
    private(set) var lastTemperature = 20.0
    private(set) var lastDate = Date.now
    func read() -> SensorSample {
        lastTemperature += 1
        lastDate = .now
        return SensorSample(date: lastDate, sensors: [SensorReading(id: 1, name: "PMU tdie1", celsius: lastTemperature)])
    }
}
