import Foundation
import Testing
@testable import Thermals

struct TemperatureHourTests {
    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
    private func die(_ value: Double) -> CPUTemperature { CPUTemperature(celsius: value, source: .die) }

    @Test func peaksUseActualTimesEvenWhenAdjacentPeaksAreAlmostAMinuteApart() {
        var hour = TemperatureHour()
        hour.observe(die(96), at: date(0), segment: 0, interval: 6)
        for second in stride(from: 6, through: 54, by: 6) {
            hour.observe(die(50), at: date(Double(second)), segment: 0, interval: 6)
        }
        hour.observe(die(89), at: date(59), segment: 0, interval: 6)
        #expect(hour.peaks() == [
            TimedValue(date: date(0), value: 96, source: .die),
            TimedValue(date: date(59), value: 89, source: .die)
        ])
        #expect(TemperatureHour.gap == 60)
    }

    @Test func missingValuesSourceChangesAndSleepSplitEvenOneHalfMinute() {
        var hour = TemperatureHour()
        hour.observe(die(90), at: date(0), segment: 0, interval: 3)
        hour.observe(nil, at: date(3), segment: 0, interval: 3)
        hour.observe(die(80), at: date(6), segment: 0, interval: 3)
        hour.observe(CPUTemperature(celsius: 70, source: .pmuFallback), at: date(9), segment: 0, interval: 3)
        hour.observe(die(60), at: date(12), segment: 0, interval: 3)
        hour.observe(die(50), at: date(15), segment: 1, interval: 3)
        #expect(hour.peaks().map(\.value) == [90, 80, 70, 60, 50])
        #expect(hour.peaks().map(\.source) == [.die, .die, .pmuFallback, .die, .die])
        #expect(Set(hour.peaks().map(\.segment)).count == 5)
    }

    @Test func chartUsesOneHourAndLeavesTimeAfterTheLatestPeak() throws {
        let values = [
            TimedValue(date: date(-1), value: 100),
            TimedValue(date: date(0), value: 96),
            TimedValue(date: date(59), value: 89),
            TimedValue(date: date(3_575), value: 70, segment: 1)
        ]
        let trace = try #require(HistoryTrace(values, end: date(3_600), span: 22, gap: TemperatureHour.gap, duration: TemperatureHour.window))
        #expect(trace.readings == 70...96)
        #expect(trace.runs.map(\.count) == [2, 1])
        #expect(trace.runs[0][0].x == 0)
        #expect(abs(trace.runs[1][0].x - 3_575.0 / 3_600) < 0.0001)
        #expect(trace.point(at: .pointer(x: 150, width: 300)) == nil)
        #expect(trace.step(from: date(59), forward: true)?.reading.date == date(3_575))
    }

    @Test func rawGapUsesTheSamplingRateBeforeBucketing() {
        var hour = TemperatureHour()
        hour.observe(die(60), at: date(0), segment: 0, interval: 10)
        hour.observe(die(70), at: date(20), segment: 0, interval: 10)
        hour.observe(die(80), at: date(36), segment: 0, interval: 6)
        #expect(hour.peaks().map(\.value) == [70, 80])
        #expect(hour.peaks().first?.segment != hour.peaks().last?.segment)
    }

    @Test func stalledSamplingPromotesTheOldestPeakWithoutAnotherObservation() {
        var hour = TemperatureHour()
        for (second, value) in [(0.0, 96.0), (12, 71), (18, 70), (3_600, 60)] {
            hour.observe(die(value), at: date(second), segment: 0, interval: 6)
        }
        #expect(hour.peaks().map(\.value) == [96, 60])
        #expect(hour.peaks(endingAt: date(3_616)).map(\.value) == [70, 60])
        #expect(hour.peaks(endingAt: date(3_619)).map(\.value) == [60])
    }

    @Test func oldestPartialBucketPromotesTheNextPeakEvenDuringAnOutage() {
        var hour = TemperatureHour()
        hour.observe(die(90), at: date(0), segment: 0, interval: 6)
        hour.observe(die(60), at: date(6), segment: 0, interval: 6)
        hour.observe(die(70), at: date(12), segment: 0, interval: 6)
        hour.observe(nil, at: date(3_600), segment: 0, interval: 6)
        #expect(hour.peaks().map(\.value) == [90])
        hour.observe(nil, at: date(3_601), segment: 0, interval: 6)
        #expect(hour.peaks() == [TimedValue(date: date(12), value: 70, source: .die)])
        hour.observe(nil, at: date(3_613), segment: 0, interval: 6)
        #expect(hour.peaks().isEmpty)
    }

    @Test func liveHistoryStaysBoundedAcrossHoursAndResetsOnClockReversal() {
        var hour = TemperatureHour()
        for second in stride(from: 0, through: 7_200, by: 3) {
            hour.observe(die(60), at: date(Double(second)), segment: 0, interval: 3)
        }
        #expect(hour.peaks().count == 121)
        #expect(hour.peaks().allSatisfy { $0.date >= date(3_600) })
        hour.observe(die(70), at: date(7_100), segment: 0, interval: 3)
        #expect(hour.peaks().map(\.date) == [date(7_100)])
    }
}
