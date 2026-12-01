import Foundation

struct HeatActivity: Equatable {
    let process: ProcessLoad?
    let date: Date
    var elapsed: TimeInterval?

    func age(at now: Date, elapsed nowElapsed: TimeInterval?) -> TimeInterval {
        if let elapsed, let nowElapsed { return nowElapsed - elapsed }
        return now.timeIntervalSince(date)
    }

    func isFresh(at now: Date, elapsed: TimeInterval? = nil) -> Bool {
        (0...45).contains(age(at: now, elapsed: elapsed))
    }

    static func isFresh(_ date: Date, at now: Date) -> Bool { (0...45).contains(now.timeIntervalSince(date)) }

    static func shouldSample(celsius: Double?, pressure: ProcessInfo.ThermalState, trend: TemperatureTrend?) -> Bool {
        (celsius ?? 0) >= 75 || pressure == .serious || pressure == .critical || trend == .rising
    }
}

@MainActor
final class ActivitySampler {
    private var pending: Task<HeatActivity, Never>?
    private var latest: HeatActivity?
    private let read: @Sendable () async -> ProcessLoad?

    init(read: @escaping @Sendable () async -> ProcessLoad? = { await ProcessSampler.busiest() }) { self.read = read }

    func sample() async -> HeatActivity {
        if let latest, (0...5).contains(latest.age(at: .now, elapsed: SensorSample.elapsedNow)) { return latest }
        if let pending { return await pending.value }
        let read = read
        let task = Task { HeatActivity(process: await read(), date: .now, elapsed: SensorSample.elapsedNow) }
        pending = task
        let result = await task.value
        latest = result
        pending = nil
        return result
    }

    @discardableResult
    func record(_ process: ProcessLoad?, at date: Date, elapsed: TimeInterval? = nil) -> HeatActivity {
        let activity = HeatActivity(process: process, date: date, elapsed: elapsed)
        latest = activity
        return activity
    }
}
