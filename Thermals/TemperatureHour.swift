import Foundation

/// Peak readings in wall-clock half minutes, split wherever sampling was interrupted.
struct TemperatureHour {
    static let window: TimeInterval = 3_600
    private static let bucket: TimeInterval = 30
    static let gap = 2 * bucket

    private var candidates: [TimedValue] = []
    private var sleepSegment: Int?
    private var run = 0

    func peaks(endingAt end: Date? = nil) -> [TimedValue] {
        var result: [TimedValue] = []
        for reading in candidates {
            if let end, !(0...Self.window).contains(end.timeIntervalSince(reading.date)) { continue }
            if let previous = result.last, sameBucket(previous, reading) { continue }
            result.append(reading)
        }
        return result
    }

    /// The raw chart uses the same breaks as the hour chart.
    @discardableResult
    mutating func observe(_ temperature: CPUTemperature?, at date: Date, segment: Int, interval: TimeInterval) -> TimedValue? {
        if let last = candidates.last, date < last.date { self = Self() }
        let expired = candidates.prefix { date.timeIntervalSince($0.date) > Self.window }.count
        if expired > 0 { candidates.removeFirst(expired) }
        guard let temperature else {
            sleepSegment = nil
            return nil
        }
        if candidates.isEmpty { run = segment }
        if let last = candidates.last, sleepSegment != segment || last.source != temperature.source
            || date.timeIntervalSince(last.date) > max(15, 2 * interval) {
            run += 1
        }
        sleepSegment = segment
        let reading = TimedValue(date: date, value: temperature.celsius, segment: run, source: temperature.source)
        // Only a later, cooler reading can become the peak as the oldest bucket ages out.
        while let last = candidates.last, sameBucket(last, reading), last.value <= reading.value {
            candidates.removeLast()
        }
        candidates.append(reading)
        // Leave room for manual refreshes beyond the fastest three-second timer.
        if candidates.count > 3_601 { candidates.removeFirst() }
        return reading
    }

    private func sameBucket(_ lhs: TimedValue, _ rhs: TimedValue) -> Bool {
        lhs.segment == rhs.segment &&
            floor(lhs.date.timeIntervalSinceReferenceDate / Self.bucket) == floor(rhs.date.timeIntervalSinceReferenceDate / Self.bucket)
    }
}
