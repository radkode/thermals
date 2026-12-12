import AppKit
import SwiftUI
import Testing
@testable import Thermals

/// The Updraft HEAT board.
extension UpdraftTests {
    private struct HeatState {
        let name: String
        let monitor: Monitor
        var unit = TemperatureUnit.celsius
        var open: Set<HeatSection> = []
        var updater: Updater?
        var height: CGFloat = 768
        var hasReading = true
    }

    private var heatStates: [HeatState] {
        [
            HeatState(name: "burning", monitor: PreviewMonitors.burning()),
            HeatState(name: "fahrenheit", monitor: PreviewMonitors.burning(), unit: .fahrenheit),
            HeatState(name: "cool", monitor: PreviewMonitors.cool()),
            HeatState(name: "hot", monitor: PreviewMonitors.hot()),
            HeatState(name: "stale", monitor: PreviewMonitors.burning(age: 42)),
            HeatState(name: "long-stale", monitor: PreviewMonitors.stale()),
            HeatState(name: "first-reading", monitor: PreviewMonitors.firstReading(), hasReading: false),
            HeatState(name: "sampling", monitor: PreviewMonitors.burning(sampled: false)),
            HeatState(name: "no-sensor", monitor: PreviewMonitors.withoutTemperature(.unavailable), hasReading: false),
            HeatState(name: "failed", monitor: PreviewMonitors.withoutTemperature(.failed), hasReading: false),
            HeatState(name: "nothing", monitor: PreviewMonitors.noSensors(), hasReading: false),
            HeatState(name: "recording", monitor: PreviewMonitors.burning(recording: true)),
            HeatState(name: "comparison", monitor: PreviewMonitors.sessionReceipt(comparison: true), open: [.comparison], height: 2000),
            HeatState(name: "session-history", monitor: PreviewMonitors.sessionReceipt(history: true), open: [.receipt], height: 2000),
            HeatState(name: "open", monitor: PreviewMonitors.burning(), open: [.sensors, .episodes, .receipt], height: 2000),
            HeatState(name: "update", monitor: PreviewMonitors.burning(), updater: Updater(previewing: "0.6.0")),
            HeatState(name: "critical", monitor: PreviewMonitors.lowTemperatureCritical()),
            HeatState(name: "long-names", monitor: PreviewMonitors.largeMachine(), open: [.sensors], hasReading: false),
        ]
    }

    // MARK: Rendering

    @Test func hourAndCooldownKeepContrast() throws {
        let view = PopoverView(monitor: PreviewMonitors.recordedHeat(), pinnedBoard: .heat, pinnedUnit: .celsius,
                               previewOpen: [.episodes], previewHeight: 1000, showsHour: true)
        try auditContrast("heat-hour", view.environment(\.snapshotRendering, true), display: 2, atLeast: 25)
    }

    @Test func heatTextKeepsContrastInEveryState() throws {
        for state in heatStates {
            try auditContrast("heat-\(state.name)",
                              popover(state.monitor, .heat, height: state.height, unit: state.unit, open: state.open, updater: state.updater),
                              display: state.hasReading ? 2 : 0, atLeast: 20)
        }
    }

    @Test func burningHeatFitsALaptopAndOverflowScrolls() async throws {
        let natural = try await settled(popover(PreviewMonitors.burning(), .heat, height: 2000))
        let laptop = try await settled(popover(PreviewMonitors.burning(), .heat, height: 736))
        #expect(natural.pixelsHigh <= 736 * 2, "HEAT is \(natural.pixelsHigh / 2) points")
        #expect(try bytes(laptop) == bytes(natural))
        let open: Set<HeatSection> = [.sensors, .episodes, .receipt]
        #expect(try render(popover(PreviewMonitors.burning(), .heat, height: 2000, open: open)).pixelsHigh > 736 * 2)
        #expect(try render(popover(PreviewMonitors.burning(), .heat, height: 736, open: open)).pixelsHigh == 736 * 2)
        func texts(_ height: CGFloat, _ open: Set<HeatSection>) throws -> Int {
            let audit = InkAudit()
            _ = try render(popover(PreviewMonitors.burning(), .heat, height: height, open: open).environment(\.inkAudit, audit))
            return audit.samples.count
        }
        let scrolled = try texts(736, open)
        #expect(try scrolled == texts(2000, open), "Sections must stay open when the board starts to scroll")
        #expect(try scrolled > texts(2000, []))
    }

    @Test func popoverKeepsItsHeightWhileProcessesAreSampled() throws {
        let sampling = try render(popover(PreviewMonitors.burning(sampled: false), .heat))
        #expect(try sampling.pixelsHigh == render(popover(PreviewMonitors.burning(), .heat)).pixelsHigh)
        #expect(peakLuminance(sampling, in: CGRect(x: 120, y: 225, width: 160, height: 60)) > 0.05,
                "The plume must show before its causes are known")
    }

    @Test func comparisonSelectionSurvivesOtherDisclosuresWhileRecording() {
        var sessions = PreviewMonitors.sessionReceipt(comparison: true).sessions
        var open: Set<HeatSection> = [.comparison]
        #expect(open.showsComparison(for: sessions))
        sessions.start(at: PreviewMonitors.referenceDate)
        #expect(!open.showsComparison(for: sessions))
        open.insert(.sensors)
        sessions.finish()
        #expect(open.showsComparison(for: sessions))
        #expect(open.contains(.sensors))
    }

    @Test func comparisonKeepsOneProcessRowAcrossSamples() throws {
        let now = PreviewMonitors.referenceDate
        let sample = PreviewMonitors.sessionReceipt(comparison: true)
        func height(_ processes: [ProcessLoad], _ state: ReadingState) throws -> Int {
            let monitor = Monitor(sensors: sample.sensors, cpuLoad: sample.cpuLoad, thermalState: sample.thermalState,
                                  history: sample.history, processes: processes, sessions: sample.sessions,
                                  sampledAt: now, processState: state)
            return try render(popover(monitor, .heat, height: 2000, open: [.comparison])).pixelsHigh
        }
        let empty = try height([], .available(now))
        #expect(try height([], .loading) == empty)
        #expect(try height(PreviewMonitors.burning().processes, .available(now)) == empty)
        let open = try render(popover(sample, .heat, height: 2000, open: [.comparison]))
        let closed = try render(popover(sample, .heat, height: 2000))
        let details = try render(UpdraftSessionComparison(comparison: SessionComparison(
            previous: #require(sample.sessions.previous), latest: #require(sample.sessions.last)
        )).frame(width: 360))
        #expect(open.pixelsHigh == closed.pixelsHigh + details.pixelsHigh - 2 * 100)
    }

    // MARK: Field

    @Test func liveFieldEasesBetweenReadings() {
        let clock = FieldClock()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let cool = FieldShape(level: 0.2, vigor: 0, sources: [200, 300, 10, 0.4])
        let hot = FieldShape(level: 0.9, vigor: 1, sources: [200, 300, 90, 1, 180, 275, 40, 0.6])
        #expect(clock.advance(to: start, toward: cool) == cool, "A field that has just appeared starts at its reading")

        let first = clock.advance(to: start.addingTimeInterval(1.0 / 30), toward: hot)
        #expect(first.level > 0.2 && first.level < 0.35, "A new reading must not step the level")
        #expect(first.vigor > 0 && first.vigor < 0.2)
        #expect(first.sources.count == 8)
        #expect(first.sources[4...6] == [180, 275, 40], "A new source grows where it stands")
        #expect(first.sources[7] < 0.1)

        var shape = first
        for frame in 2...90 { shape = clock.advance(to: start.addingTimeInterval(Double(frame) / 30), toward: hot) }
        #expect(abs(shape.level - 0.9) < 0.001)
        #expect(abs(shape.sources[7] - 0.6) < 0.001)

        shape = clock.advance(to: start.addingTimeInterval(91.0 / 30), toward: cool)
        #expect(shape.sources.count == 8, "A lost source fades instead of vanishing")
        for frame in 92...200 { shape = clock.advance(to: start.addingTimeInterval(Double(frame) / 30), toward: cool) }
        #expect(shape.sources.count == 4)

        #expect(clock.hold(at: hot) == hot)
        clock.stop()
        #expect(clock.advance(to: start.addingTimeInterval(60), toward: cool) == cool, "A reopened field starts at its reading")
    }

    @Test func fadingSourcesDoNotHideBrighterOnes() {
        let before = FieldShape(level: 0, vigor: 0, sources: [10, 10, 5, 1, 20, 20, 5, 0.004, 30, 30, 5, 0.8])
        let after = before.eased(toward: FieldShape(level: 0, vigor: 0, sources: [10, 10, 5, 1]), by: 0.1)
        #expect(after.sources.count == 12, "A source still at 0.72 must not vanish with the faint one before it")
        #expect(after.sources.suffix(4).prefix(3) == [30, 30, 5])
    }

    @Test func easingMovesSharedSourcesAndFadesOnlyUnmatchedWeights() {
        let a = FieldShape(level: 0, vigor: 0, sources: [10, 20, 8, 0.25])
        let b = FieldShape(level: 1, vigor: 1, sources: [30, 10, 4, 0.75, 14, 18, 6, 1])
        #expect(a.eased(toward: b, by: 0.25).sources == [15, 17.5, 7, 0.375, 14, 18, 6, 0.25])
        #expect(b.eased(toward: a, by: 0.25).sources == [25, 12.5, 5, 0.625, 14, 18, 6, 0.75])
    }

    @Test func stillFieldLeavesNothingToEaseFrom() throws {
        let clock = FieldClock()
        _ = clock.hold(at: FieldShape(level: 0.1, vigor: 0, sources: []))
        _ = try render(popover(PreviewMonitors.burning(), .heat, snapshot: false)
            .environment(\.fieldClock, clock).environment(\.fieldReducesMotion, true))
        #expect(clock.shape == nil, "Turning Reduce Motion off must start at the current reading")
    }

    @Test func plumeRisesFromTheProcessRows() throws {
        func area(_ processes: [ProcessLoad]) throws -> Double {
            let source = PreviewMonitors.burning()
            let monitor = Monitor(sensors: source.sensors, cpuLoad: 0.97, thermalState: .serious, history: source.history,
                                  processes: processes, sampledAt: PreviewMonitors.referenceDate)
            let field = try render(popover(monitor, .heat).environment(\.inkAudit, InkAudit()))
            return meanLuminance(field, in: CGRect(x: 140, y: 320, width: 120, height: 60))
        }
        let busy = try area([ProcessLoad(name: "Xcode", percent: 300), ProcessLoad(name: "swift-frontend", percent: 240)])
        let quiet = try area([ProcessLoad(name: "Xcode", percent: 3)])
        #expect(busy > quiet * 1.5, "Busier rows must send up more of the plume, got \(busy) and \(quiet)")
    }

    @Test func missingReadingNeverShowsAnOldValue() throws {
        // A failed read that still carries the last temperature.
        let monitor = Monitor(sensors: PreviewMonitors.burning().sensors, cpuLoad: 0.5, thermalState: .nominal, history: [],
                              sampledAt: PreviewMonitors.referenceDate, temperatureState: .failed)
        #expect(monitor.cpuTemperature == 97)
        let audit = InkAudit()
        _ = try render(popover(monitor, .heat).environment(\.inkAudit, audit))
        #expect(audit.samples.count > 20)
        #expect(audit.samples.allSatisfy { !$0.edged }, "The number must not be drawn")
    }

    @Test func fieldIsOffWithoutATemperature() throws {
        for state in [ReadingState.unavailable, .failed] {
            let field = try render(popover(PreviewMonitors.withoutTemperature(state), .heat).environment(\.inkAudit, InkAudit()))
            #expect(peakLuminance(field, in: CGRect(x: 110, y: 310, width: 180, height: 80)) < 0.006, "\(state)")
        }
    }

    // MARK: Text

    @Test func heatCaptionSaysWhatTheReadingIsDoing() {
        let now = PreviewMonitors.referenceDate
        func caption(_ state: ReadingState, _ trend: TemperatureTrend? = nil) -> String {
            Updraft.heatCaption(state, trend: trend, at: now, interval: 6)
        }
        #expect(caption(.available(now), .rising) == "CPU die, rising")
        #expect(caption(.available(now), .falling) == "CPU die, cooling")
        #expect(caption(.available(now), .steady) == "CPU die, steady")
        #expect(caption(.available(now)) == "CPU die")
        #expect(caption(.available(now.addingTimeInterval(-42)), .rising) == "CPU die, read 42 s ago")
        #expect(caption(.loading) == "Reading the sensors")
        #expect(caption(.unavailable) == "CPU die unavailable")
        #expect(caption(.failed) == "CPU die unavailable")
    }

    @Test func processRowsNeverShowOldOrGuessedActivity() {
        let now = PreviewMonitors.referenceDate
        let six = (1...6).map { ProcessLoad(name: "App \($0)", percent: Double(60 - $0)) }
        let busiest = HeatActivity(process: six[0], date: now.addingTimeInterval(-20))
        func rows(_ processes: [ProcessLoad], _ state: ReadingState, _ activity: HeatActivity? = nil) -> Updraft.RunningProcesses {
            Updraft.RunningProcesses(processes, state: state, activity: activity, at: now)
        }
        #expect(rows(six, .available(now)) == .ranked(Array(six.prefix(5))))
        #expect(rows(six, .available(now.addingTimeInterval(-46))) == .message("Waiting for a fresh sample"))
        #expect(rows(six, .available(now.addingTimeInterval(0.8))) == .ranked(Array(six.prefix(5))),
                "A sample taken since the popover's clock last ticked is current")
        #expect(rows([], .loading, HeatActivity(process: six[0], date: now.addingTimeInterval(0.8))) == .ranked([six[0]]))
        #expect(rows(six, .available(now.addingTimeInterval(10))) == .message("Waiting for a fresh sample"))
        #expect(rows([], .available(now)) == .message("No active processes in this sample"))
        #expect(rows([], .loading, busiest) == .ranked([six[0]]))
        #expect(rows([], .loading, HeatActivity(process: six[0], date: now.addingTimeInterval(-60))) == .message("Sampling"))
        #expect(rows([], .loading) == .message("Sampling"))
        #expect(rows([], .failed, busiest) == .message("Process activity unavailable"))
    }

    @Test func conditionsReadAsWords() {
        func fan(_ id: Int, _ rpm: Double?) -> FanReading { FanReading(id: id, rpm: rpm, minimum: 1350, maximum: 5900) }
        #expect(Updraft.fans([]) == nil)
        #expect(Updraft.fans([fan(1, 0), fan(2, 0)]) == "Off")
        #expect(Updraft.fans([fan(1, 5600), fan(2, 5800.4)]) == "5,600 · 5,800 rpm")
        #expect(Updraft.fans([fan(1, 0), fan(2, nil)]) == "0 · -- rpm", "An unread fan must not count as off")
        #expect(Updraft.powerSource(PowerSourceReading(state: .charging, adapterWatts: 96)) == "Charging · 96 W")
        #expect(Updraft.powerSource(PowerSourceReading(state: .battery, adapterWatts: nil)) == "On battery")
        #expect(Updraft.duration(45) == "45 s")
        #expect(Updraft.duration(1_080) == "18 min")
        #expect(Updraft.elapsed(724) == "12:04")
        #expect(ProcessInfo.ThermalState.serious.updraftInk.rgb == Updraft.pressureWarn)
        #expect(ProcessInfo.ThermalState.critical.updraftInk.rgb == Updraft.pressureCritical)
        #expect(SensorLabels.title(for: "PMU tdie6") == "CPU die 6")
        #expect(SensorLabels.title(for: "Mystery Sensor 4") == "Mystery Sensor 4")
    }

    @Test func historyFollowsTimeAndLeavesGapsOpen() throws {
        let end = PreviewMonitors.referenceDate
        func reading(_ age: Double, _ value: Double) -> TimedValue { TimedValue(date: end.addingTimeInterval(-age), value: value) }
        let trace = try #require(HistoryTrace([reading(200, 10), reading(180, 60), reading(174, 62), reading(90, 70), reading(0, 80)],
                                              end: end, span: 22, gap: 15))
        #expect(trace.runs.map(\.count) == [2, 1, 1], "Missing readings must not be joined by a line")
        #expect(trace.runs.map { $0[0].x } == [0, 0.5, 1])
        #expect(trace.readings == 60...80, "Readings older than three minutes must not set the range")
        // The spec's window: at least 22 degrees below the highest reading, and 18% of that above it.
        #expect(abs(trace.window.lowerBound - min(60 - 22 * 0.27, 80 - 22)) < 1e-9)
        #expect(abs(trace.window.upperBound - (80 + 22 * 0.18)) < 1e-9)
        #expect(HistoryTrace([reading(0, 50)], end: end, span: 22, gap: 15) == nil)
    }

    @Test func historyInspectionSelectsOnlyPlottedSamples() throws {
        let end = PreviewMonitors.referenceDate
        let first = TimedValue(date: end.addingTimeInterval(-180), value: 48, source: .die)
        let second = TimedValue(date: end.addingTimeInterval(-170), value: 63, source: .die)
        let fallback = TimedValue(date: end.addingTimeInterval(-160), value: 52, source: .pmuFallback)
        let latest = TimedValue(date: end.addingTimeInterval(-30), value: 72, source: .pmuFallback)
        let trace = try #require(HistoryTrace([first, second, fallback, latest], end: end, span: 22, gap: 15))
        func hover(_ seconds: Double) -> TimedValue? { trace.point(at: .pointer(x: seconds * 2, width: 360))?.reading }

        #expect(hover(1) == first)
        #expect(hover(6) == second)
        #expect(hover(15) == nil, "No reading between different temperature sources")
        #expect(hover(21) == fallback)
        #expect(hover(80) == nil)
        #expect(hover(150) == latest)
        #expect(hover(180) == nil, "The trailing gap of a stale chart stays empty")
        let shifted = try #require(HistoryTrace([first, second, fallback, latest], end: end.addingTimeInterval(6), span: 22, gap: 15))
        #expect(shifted.point(at: .pointer(x: 12, width: 360)) == nil, "The pointer now sits in the gap between sources")
        #expect(shifted.point(at: .sample(second.date))?.reading == second)
        #expect(trace.step(from: nil, forward: true)?.reading == first)
        #expect(trace.step(from: nil, forward: false)?.reading == latest)
        #expect(trace.step(from: latest.date, forward: false)?.reading == fallback)
        #expect(trace.step(from: fallback.date, forward: true)?.reading == latest)
        #expect(trace.step(from: first.date, forward: false)?.reading == first)
        #expect(trace.step(from: latest.date, forward: true)?.reading == latest)
    }

    @Test func chartDrawsNothingAcrossAGap() throws {
        let end = PreviewMonitors.referenceDate
        func chart(missing: Range<Double>) throws -> Double {
            let values = stride(from: 180.0, through: 0, by: -6).filter { !missing.contains($0) }
                .map { TimedValue(date: end.addingTimeInterval(-$0), value: 70) }
            let view = UpdraftHistory(values: values, state: .available(end), name: "Test", ramp: Updraft.heat,
                                      position: { HeatLevel(celsius: $0).position }, span: 22, range: { _ in "" }, sample: { _ in "" })
                .frame(width: 400).background(Updraft.ground.color).environment(\.readingDate, end)
            // The middle of the gap, 60 to 120 seconds ago, across the full height of the chart.
            return peakLuminance(try render(view), in: CGRect(x: 180, y: 0, width: 40, height: UpdraftHistory.height))
        }
        #expect(try chart(missing: 0..<0) > 0.2, "The line must cross here when nothing is missing")
        #expect(try chart(missing: 60..<121) < 0.006, "Neither the line nor its fill may cross missing readings")
    }

    @Test func laterOutlierDoesNotRecolorEarlierReadings() throws {
        let end = PreviewMonitors.referenceDate
        func color(outlier: Bool) throws -> [Double] {
            var values = stride(from: 180.0, through: 12, by: -6).map { TimedValue(date: end.addingTimeInterval(-$0), value: 80) }
            values.append(TimedValue(date: end, value: outlier ? 104 : 80))
            let view = UpdraftHistory(values: values, state: .available(end), name: "Test", ramp: Updraft.heat,
                                      position: { HeatLevel(celsius: $0).position }, span: 22, range: { _ in "" }, sample: { _ in "" })
                .frame(width: 400).background(Updraft.ground.color).environment(\.readingDate, end)
            // The line's own color is the most saturated pixel of its first third.
            return try #require(pixels(render(view), in: CGRect(x: 20, y: 0, width: 110, height: UpdraftHistory.height))
                .max { $0.max()! - $0.min()! < $1.max()! - $1.min()! })
        }
        let plain = try color(outlier: false), beside = try color(outlier: true)
        #expect(plain.max()! - plain.min()! > 0.5, "80 degrees must be drawn in a saturated color")
        #expect(zip(plain, beside).allSatisfy { abs($0 - $1) < 0.06 }, "\(plain) became \(beside)")
    }

    @Test func chartIsWholeWhileTheBoardScrolls() throws {
        // White pixels past the content's right edge: the half of the newest reading's dot that bleeds over it.
        func bleed(_ height: CGFloat) throws -> Int {
            let drawn = try render(popover(PreviewMonitors.cool(), .heat, height: height))
            return pixels(drawn, in: CGRect(x: 380, y: 225, width: 6, height: 75)).filter { $0.allSatisfy { $0 > 0.8 } }.count
        }
        let whole = try bleed(768), scrolled = try bleed(520)
        #expect(whole > 20)
        #expect(scrolled == whole, "The dot keeps \(scrolled) of its \(whole) outer pixels when the board scrolls")
    }

    // MARK: Sampling

    @Test func eachBoardSamplesOnlyWhatItShows() {
        func sampling(_ board: BoardKind?) -> [Bool] { [BoardSampling(board).processes, BoardSampling(board).appMemory] }
        #expect(sampling(.heat) == [true, false])
        #expect(sampling(.cpu) == [true, false])
        #expect(sampling(.ram) == [false, true])
        #expect(sampling(nil) == [false, false], "Nothing is sampled while the popover is closed")
    }
}
