import Foundation
import Testing
@testable import Thermals

struct HeatEpisodeTests {
    let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func read(_ recorder: inout HeatEpisodeRecorder, _ seconds: Double, _ temperature: Double? = 90,
                      _ pressure: ProcessInfo.ThermalState = .nominal) {
        recorder.observe(at: start.addingTimeInterval(seconds), celsius: temperature, pressure: pressure,
                         systemWatts: 30, gpuWatts: 5, activity: nil)
    }

    @Test func temperatureAndOSPressureAreIndependent() {
        var recorder = HeatEpisodeRecorder()
        read(&recorder, 0, 90)
        read(&recorder, 10, 92)
        #expect(recorder.current?.peak == 92)
        #expect(recorder.current?.pressureSeconds == 0)
        read(&recorder, 20, 70, .serious)
        read(&recorder, 30, 70, .serious)
        #expect(recorder.current?.pressureSeconds == 10)
    }

    @Test func recoveryRequiresThirtyContinuousSeconds() {
        var recorder = HeatEpisodeRecorder()
        read(&recorder, 0)
        read(&recorder, 10, 70)
        read(&recorder, 30, 76)
        read(&recorder, 40, 70)
        read(&recorder, 60, 70)
        #expect(recorder.recent.isEmpty)
        read(&recorder, 70, 70)
        #expect(recorder.current == nil)
        #expect(recorder.recent.first?.duration == 70)
        #expect(recorder.recent.first?.interrupted == false)
    }

    @Test func cooldownFiresOnceAfterSustainedMeasuredRecovery() {
        var recorder = HeatEpisodeRecorder()
        var reminder = CooldownReminder()
        read(&recorder, 0)
        reminder.arm(for: start, in: recorder)
        var fired: [Double] = []
        for second in stride(from: 5.0, through: 95, by: 5) {
            let pressure: ProcessInfo.ThermalState = second == 40 ? .serious : second == 60 ? .critical : .fair
            read(&recorder, second, second == 20 ? 75 : 74, pressure)
            if reminder.observe(recorder, fresh: true) { fired.append(second) }
        }
        #expect(fired == [95])
        #expect(reminder.episodeID == nil)
        let repeated = reminder.observe(recorder, fresh: true)
        #expect(!repeated)
    }

    @Test func cancellationAndLatePermissionCannotTargetAnotherEpisode() {
        var recorder = HeatEpisodeRecorder()
        var reminder = CooldownReminder()
        read(&recorder, 0)
        reminder.arm(for: start, in: recorder)
        reminder.cancel()
        for second in [10.0, 20, 30, 40] { read(&recorder, second, 74) }
        let cancelled = reminder.observe(recorder, fresh: true)
        #expect(!cancelled)
        let expired = reminder.arm(for: start, in: recorder)
        #expect(!expired)
        read(&recorder, 50)
        reminder.arm(for: start.addingTimeInterval(50), in: recorder)
        let late = reminder.arm(for: start, in: recorder)
        #expect(!late)
        #expect(reminder.episodeID == start.addingTimeInterval(50))
    }

    @Test func interruptionsAndMissingReadingsCancelCooldown() {
        var recorder = HeatEpisodeRecorder()
        read(&recorder, 0)
        var reminder = CooldownReminder()
        reminder.arm(for: start, in: recorder)
        read(&recorder, 10, nil, .serious)
        #expect(recorder.current?.id == start)
        let missing = reminder.observe(recorder, fresh: false)
        #expect(!missing && reminder.episodeID == nil)

        read(&recorder, 20)
        reminder.arm(for: start, in: recorder)
        read(&recorder, 60, 70)
        let interrupted = reminder.observe(recorder, fresh: true)
        #expect(!interrupted && reminder.episodeID == nil)
    }

    @Test func aStaleFinalReadingCannotTriggerOrDeferACooldown() {
        var recorder = HeatEpisodeRecorder()
        var reminder = CooldownReminder()
        read(&recorder, 0)
        reminder.arm(for: start, in: recorder)
        read(&recorder, 10, 70)
        read(&recorder, 40, 70)
        #expect(recorder.recent.first?.interrupted == false)
        let stale = reminder.observe(recorder, fresh: false)
        let fresh = reminder.observe(recorder, fresh: true)
        #expect(!stale && !fresh && reminder.episodeID == nil)
    }

    @Test func armingAfterAGapWaitsForThirtyFreshSeconds() {
        var recorder = HeatEpisodeRecorder()
        read(&recorder, 0)
        read(&recorder, 10, 70)
        recorder.observe(at: start.addingTimeInterval(30), celsius: 70, pressure: .nominal,
                         systemWatts: nil, gpuWatts: nil, activity: nil, recoveryIsFresh: false)
        var reminder = CooldownReminder()
        reminder.arm(for: start, in: recorder)
        var fired: [Double] = []
        for second in [40.0, 50, 59, 60] {
            read(&recorder, second, 70)
            if reminder.observe(recorder, fresh: true) { fired.append(second) }
        }
        #expect(fired == [60])
        #expect(recorder.recent.first?.duration == 60)
    }

    @Test func shortSleepInterruptsAnEpisodeWithoutCountingAClockChange() throws {
        var recorder = HeatEpisodeRecorder()
        read(&recorder, 0, 91, .serious)
        let adjusted = start.addingTimeInterval(-600)
        recorder.observe(at: adjusted, celsius: 92, pressure: .serious, systemWatts: nil, gpuWatts: nil,
                         activity: nil, source: .pmuFallback, elapsed: 6)
        recorder.observe(at: adjusted.addingTimeInterval(6), celsius: 90, pressure: .serious, systemWatts: nil, gpuWatts: nil,
                         activity: nil, source: .die, elapsed: 6, interrupted: true)
        let previous = try #require(recorder.recent.first)
        #expect(previous.duration == 6 && previous.pressureSeconds == 6)
        #expect(previous.endedAt == adjusted && previous.interrupted)
        #expect(previous.peakSource == .pmuFallback)
        #expect(recorder.current?.duration == 0 && recorder.current?.pressureSeconds == 0)
    }

    @Test func sleepMissingTemperatureAndRestartDoNotInventCoverage() throws {
        var recorder = HeatEpisodeRecorder()
        read(&recorder, 0, 90, .serious)
        read(&recorder, 10, 91, .serious)
        read(&recorder, 600, 90, .serious)
        #expect(recorder.recent.first?.duration == 10)
        #expect(recorder.recent.first?.pressureSeconds == 10)
        #expect(recorder.recent.first?.interrupted == true)
        read(&recorder, 610, nil)
        #expect(recorder.current == nil)
        read(&recorder, 620, nil, .critical)
        #expect(recorder.current?.peak == nil)
        var restored = try JSONDecoder().decode(HeatEpisodeRecorder.self, from: JSONEncoder().encode(recorder))
        restored.finish(interrupted: true)
        #expect(restored.current == nil)
        #expect(restored.recent.first?.duration == 0)
    }

    @Test func retentionIsBoundedAndStaleProcessesAreNotAttributed() {
        var recorder = HeatEpisodeRecorder()
        for index in 0..<12 {
            recorder.observe(at: start.addingTimeInterval(Double(index) * 100), celsius: 90, pressure: .nominal,
                             systemWatts: nil, gpuWatts: nil,
                             activity: HeatActivity(process: ProcessLoad(name: "Old build", percent: 300), date: start.addingTimeInterval(-90)))
            recorder.finish(interrupted: true)
        }
        #expect(recorder.recent.count == 8)
        #expect(recorder.recent.allSatisfy { $0.topCPU == nil })
    }
}
