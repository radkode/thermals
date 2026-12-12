import Foundation
import Testing
@testable import Thermals

struct ThermalSessionTests {
    let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func energyUsesWattHoursAndIntegratesChangingPower() {
        var session = ThermalSession(at: start)
        for seconds in stride(from: 0.0, through: 60, by: 10) {
            session.observe(at: start.addingTimeInterval(seconds), celsius: 80, pressure: .nominal, watts: 30)
        }
        #expect(abs(session.energyWh - 0.5) < 0.000001)
        #expect(session.powerSeconds == 60)
        #expect(session.observedSeconds == 60)
        #expect(session.pressureSeconds == 0)
        session.observe(at: start.addingTimeInterval(70), celsius: 90, pressure: .serious, watts: 60)
        #expect(abs(session.energyWh - 0.625) < 0.000001)
        #expect(session.peak == 90)
    }

    @Test func sleepAndMissingPowerDoNotBecomeEstimatedEnergy() {
        var session = ThermalSession(at: start)
        for seconds in [0.0, 10, 600, 610] {
            session.observe(at: start.addingTimeInterval(seconds), celsius: nil, pressure: .critical, watts: 36)
        }
        #expect(session.duration == 610)
        #expect(session.observedSeconds == 20)
        #expect(session.pressureSeconds == 20)
        #expect(abs(session.energyWh - 0.2) < 0.000001)
        #expect(session.hasGaps)
        #expect(session.peak == nil)
        session.observe(at: start.addingTimeInterval(620), celsius: 85, pressure: .nominal, watts: nil)
        session.observe(at: start.addingTimeInterval(630), celsius: 84, pressure: .nominal, watts: 36)
        #expect(session.powerSeconds == 20)
    }

    @Test func initialDelayInvalidPowerAndClockChangesPreserveCoverage() {
        var session = ThermalSession(at: start)
        session.observe(at: start.addingTimeInterval(10), celsius: 80, pressure: .serious, watts: .nan)
        #expect(session.observedSeconds == 0)
        session.observe(at: start.addingTimeInterval(20), celsius: 81, pressure: .serious, watts: -1)
        #expect(session.powerSeconds == 0)
        session.observe(at: start.addingTimeInterval(5), celsius: 90, pressure: .serious, watts: 36)
        session.observe(at: start.addingTimeInterval(30), celsius: 83, pressure: .serious, watts: 36)
        #expect(session.observedSeconds == 10)
        #expect(session.powerSeconds == 0)
        #expect(session.hasGaps)
    }

    @Test func explicitStartStopAndRelaunchPreserveTheLatestReceipt() throws {
        var sessions = ThermalSessions()
        sessions.start(at: start)
        sessions.start(at: start.addingTimeInterval(10))
        #expect(sessions.current?.startedAt == start)
        sessions.observe(at: start, celsius: 80, pressure: .nominal, watts: 30)
        sessions.observe(at: start.addingTimeInterval(10), celsius: 85, pressure: .serious, watts: 30)
        sessions.finish()
        #expect(sessions.current == nil)
        #expect(sessions.last?.duration == 10)
        #expect(sessions.last?.interrupted == false)
        sessions.start(at: start.addingTimeInterval(100))
        #expect(sessions.last?.duration == 10)
        sessions.observe(at: start.addingTimeInterval(110), celsius: 70, pressure: .nominal, watts: nil)
        var restored = try JSONDecoder().decode(ThermalSessions.self, from: JSONEncoder().encode(sessions))
        restored.finish(interrupted: true)
        #expect(restored.last?.interrupted == true)
        #expect(restored.last?.endedAt == start.addingTimeInterval(110))
        let receipt = try #require(restored.last?.receipt(unit: .fahrenheit))
        #expect(receipt.contains("Peak temperature: 158°F"))
        #expect(restored.last?.receipt(unit: .celsius).contains("Peak temperature: 70°C") == true)
        #expect(receipt.contains("energy: unavailable"))
        #expect(receipt.contains("No process names included"))
    }

    @Test func elapsedCoverageAndPeakSourceSurviveAClockJumpAndShortSleep() throws {
        var session = ThermalSession(at: start)
        session.observe(at: start, celsius: 86, pressure: .serious, watts: 36, source: .die, duration: 0)
        session.observe(at: start.addingTimeInterval(-590), celsius: 88, pressure: .serious, watts: 36,
                        source: .pmuFallback, elapsed: 10, duration: 10)
        session.observe(at: start.addingTimeInterval(400), celsius: 85, pressure: .serious, watts: 36,
                        source: .die, elapsed: 10, duration: 20, interrupted: true)
        session.observe(at: start.addingTimeInterval(410), celsius: 86, pressure: .serious, watts: 36,
                        source: .die, elapsed: 10, duration: 30)
        let restored = try JSONDecoder().decode(ThermalSession.self, from: JSONEncoder().encode(session))
        #expect(restored.duration == 30)
        #expect(restored.hasGaps)
        #expect(restored.observedSeconds == 20)
        #expect(restored.pressureSeconds == 20)
        #expect(abs(restored.energyWh - 0.2) < 0.000001)
        #expect(restored.peakSource == .pmuFallback)
        #expect(restored.receipt(unit: .celsius).contains("Peak PMU temperature: 88°C"))
    }
}

extension ThermalSessionTests {
    private func recorded(_ temperature: Double, source: TemperatureSource = .die, power: Double? = 36) -> ThermalSession {
        var run = ThermalSession(at: start)
        for seconds in [0, 10, 20] {
            run.observe(at: start.addingTimeInterval(Double(seconds)), celsius: temperature, pressure: .serious,
                        watts: power, source: source, power: .charging)
        }
        run.endedAt = run.lastObservedAt
        return run
    }

    @Test func upgradesOldReceiptsAndKeepsTheirIdentityAcrossRelaunch() throws {
        let receipt = """
        {"last":{"startedAt":0,"lastObservedAt":10,"endedAt":10,"interrupted":false,"hasGaps":false,
        "peak":60,"peakSource":"die","observedSeconds":10,"pressureSeconds":0,"energyWh":0,
        "powerSeconds":0,"previousPressure":false,"hasSample":true}}
        """
        var sessions = try JSONDecoder().decode(ThermalSessions.self, from: Data(receipt.utf8))
        let legacy = try #require(sessions.last)
        #expect(sessions.previous == nil && legacy.startContext == nil)
        sessions.start(at: start)
        sessions.observe(at: start, celsius: 44, pressure: .nominal, watts: 36, source: .die, power: .battery)
        sessions.observe(at: start.addingTimeInterval(10), celsius: 72, pressure: .serious, watts: 36, source: .die)
        sessions.finish()
        sessions.labelLast("4 jobs")
        let first = try #require(sessions.last)
        #expect(sessions.previous == legacy)
        #expect(first.startContext?.temperature == 44 && first.startContext?.power == .battery)
        #expect(SessionComparison(previous: legacy, latest: first).change(for: .peak, unit: .celsius) == nil)
        sessions.start(at: start.addingTimeInterval(30))
        sessions = try JSONDecoder().decode(ThermalSessions.self, from: JSONEncoder().encode(sessions))
        sessions.finish(interrupted: true)
        sessions.finish()
        #expect(sessions.previous == first && sessions.last?.interrupted == true)
        #expect(sessions.previous?.workload == "4 jobs")
        #expect(sessions.history.count == 3 && sessions.history.last == legacy)
        #expect(!first.receipt(unit: .celsius).contains("4 jobs"))
    }

    @Test func historyKeepsTenFinishedRunsInCompletionOrderAcrossClockChanges() throws {
        var sessions = ThermalSessions()
        for number in 1...12 {
            sessions.start(at: start.addingTimeInterval(-Double(number / 2)))
            sessions.finish()
            sessions.labelLast("Run \(number)")
        }
        let expected = (3...12).reversed().map { "Run \($0)" }
        #expect(sessions.history.compactMap(\.workload) == expected)
        #expect(Set(sessions.history.map(\.id)).count == 10)
        let before = sessions.history
        sessions.start(at: start)
        #expect(sessions.history == before)
        let data = try JSONEncoder().encode(sessions)
        var restored = try JSONDecoder().decode(ThermalSessions.self, from: data)
        #expect(restored == sessions)
        restored.finish(interrupted: true)
        #expect(restored.history.dropFirst().elementsEqual(before.prefix(9)))
        #expect(restored.last?.id == sessions.current?.id && restored.last?.interrupted == true)
    }

    @Test func historyEditsOnlyTheSelectedRunWithIdenticalDates() throws {
        var sessions = ThermalSessions()
        for _ in 0..<3 {
            sessions.start(at: start)
            sessions.finish()
        }
        let latest = try #require(sessions.last)
        let previous = try #require(sessions.previous)
        let oldest = try #require(sessions.history.last)
        sessions.start(at: start)
        let active = try #require(sessions.current)
        sessions.label(id: oldest.id, String(repeating: "x", count: 70))
        #expect(sessions.history.last?.workload == String(repeating: "x", count: 60))
        sessions.label(id: oldest.id, "")
        #expect(sessions.history == [latest, previous, oldest])
        sessions.remove(id: previous.id)
        #expect(sessions.previous == oldest)
        sessions.remove(id: latest.id)
        #expect(sessions.last == oldest && sessions.previous == nil)
        sessions.remove(id: oldest.id)
        #expect(sessions.history.isEmpty && sessions.current == active)
    }

    @Test func comparesOnlyCoveredMetricsInDisplayUnits() {
        let first = recorded(60)
        var second = recorded(55, power: 18)
        second.pressureSeconds = 0
        let pair = SessionComparison(previous: first, latest: second)
        #expect(pair.change(for: .peak, unit: .fahrenheit) == "−9°F")
        #expect(pair.change(for: .elapsed, unit: .celsius) == "0s")
        #expect(pair.change(for: .energy, unit: .celsius) == "−0.10 Wh")
        #expect(pair.change(for: .pressure, unit: .celsius) == "−20s")
        #expect(pair.summary == "The latest run took about the same time and logged 20s less under serious or critical pressure.")
        second.powerSeconds = 17.99
        #expect(SessionComparison(previous: first, latest: second).change(for: .energy, unit: .celsius) == nil)
        second.powerSeconds = 18
        #expect(SessionComparison(previous: first, latest: second).change(for: .energy, unit: .celsius) != nil)
        second.observedSeconds = 10
        let gapped = SessionComparison(previous: first, latest: second)
        #expect(gapped.change(for: .pressure, unit: .celsius) == nil)
        #expect(gapped.change(for: .elapsed, unit: .celsius) == "0s")
        second.interrupted = true
        #expect(SessionComparison.Metric.allCases.allSatisfy {
            SessionComparison(previous: first, latest: second).change(for: $0, unit: .celsius) == nil
        })
    }

    @Test func comparisonSummarizesElapsedAndPressureChanges() {
        var first = recorded(85)
        first.elapsedSeconds = 150
        first.observedSeconds = 150
        first.pressureSeconds = 0
        var second = recorded(93, power: nil)
        second.elapsedSeconds = 120
        second.observedSeconds = 108
        second.pressureSeconds = 50
        #expect(SessionComparison(previous: first, latest: second).summary ==
                "The latest run took 30s less but logged 50s more under serious or critical pressure.")
        #expect(SessionComparison(previous: second, latest: first).summary ==
                "The latest run took 30s more but logged 50s less under serious or critical pressure.")

        second.pressureSeconds = 0
        #expect(SessionComparison(previous: first, latest: second).summary ==
                "The latest run took 30s less and logged about the same time under serious or critical pressure.")
        first.pressureSeconds = 10
        #expect(SessionComparison(previous: first, latest: second).summary ==
                "The latest run took 30s less and logged 10s less under serious or critical pressure.")
    }

    @Test func comparisonSummaryExplainsMissingCoverage() {
        let first = recorded(60)
        var second = recorded(65)
        second.pressureSeconds = 0
        for observed in [0.0, 17.99] {
            second.observedSeconds = observed
            #expect(SessionComparison(previous: first, latest: second).summary == "Less than 90% of a session was observed.")
        }
        second.elapsedSeconds = 0
        #expect(SessionComparison(previous: first, latest: second).summary == "A recording has no elapsed time.")
        second.interrupted = true
        #expect(SessionComparison(previous: second, latest: first).summary == "A recording was interrupted.")
    }

    @Test func missingOrMixedTemperatureNeverProducesAPeakChange() {
        let first = recorded(60)
        let fallback = recorded(60, source: .pmuFallback)
        #expect(SessionComparison(previous: first, latest: fallback).change(for: .peak, unit: .celsius) == nil)
        for reading in [nil, 40.0] {
            var run = first
            run.endedAt = nil
            run.observe(at: start.addingTimeInterval(30), celsius: reading, pressure: .nominal,
                        watts: nil, source: .pmuFallback)
            #expect(run.peakSource == .die)
            let pair = SessionComparison(previous: first, latest: run)
            #expect(pair.change(for: .peak, unit: .celsius) == nil)
            #expect(pair.change(for: .pressure, unit: .celsius) != nil)
            #expect(pair.change(for: .energy, unit: .celsius) == nil)
        }
    }

    @Test func changesUseTheRecordedPrecisionAndDurationsMatchTheReceipt() throws {
        var before = recorded(60.49)
        var after = recorded(60.51)
        before.energyWh = 1.0049
        after.energyWh = 1.0051
        before.elapsedSeconds = 59.8
        after.elapsedSeconds = 60.1
        before.pressureSeconds = 9.49
        after.pressureSeconds = 9.51
        for run in [before, after] {
            let elapsed = try #require(SessionComparison.Metric.elapsed.value(in: run, unit: .celsius))
            let display = SessionComparison.Metric.elapsed.format(elapsed, unit: .celsius)
            #expect(run.receipt(unit: .celsius).contains("Duration: \(display)\n"))
        }
        before.observedSeconds = 59.8
        before.powerSeconds = 59.8
        after.observedSeconds = 60.1
        after.powerSeconds = 60.1
        for pair in [SessionComparison(previous: before, latest: after),
                     SessionComparison(previous: after, latest: before)] {
            #expect(pair.change(for: .elapsed, unit: .celsius) == "0s")
            #expect(pair.change(for: .pressure, unit: .celsius) == "0s")
            #expect(pair.summary == "Elapsed time and time under serious or critical pressure were unchanged to the nearest second.")
            #expect(pair.change(for: .peak, unit: .celsius) == "0°C")
            #expect(pair.change(for: .energy, unit: .celsius) == "0.00 Wh")
        }
        let nearOneDegree = SessionComparison(previous: recorded(62.51), latest: recorded(63.49))
        #expect(nearOneDegree.change(for: .peak, unit: .celsius) == "+1°C")
        #expect(nearOneDegree.change(for: .peak, unit: .fahrenheit) == "+2°F")
    }
}
