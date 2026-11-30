import AppKit
import SwiftUI
import Testing
@testable import Thermals

/// The Updraft CPU board.
extension UpdraftTests {
    private static let coreCounts = [(4, 4), (6, 6), (12, 6), (20, 8), (32, 16)]

    /// Every reading taken, and the load at `usage` on all twelve cores.
    private func steady(_ usage: Double) -> Monitor {
        let source = PreviewMonitors.building()
        return Monitor(sensors: source.sensors, cpuLoad: usage, thermalState: .serious, history: [],
                       coreLoads: source.coreLoads.map { CoreLoad(name: $0.name, cluster: $0.cluster, usage: usage) },
                       loadHistory: source.loadHistory, processes: source.processes, hiddenLoad: 445,
                       sampledAt: PreviewMonitors.referenceDate)
    }

    // MARK: Rendering

    @Test func cpuTextKeepsContrastInEveryState() throws {
        var states: [(name: String, monitor: Monitor, display: Int)] = [
            ("building", PreviewMonitors.building(), 2),
            ("idle", steady(0), 2),
            ("full", steady(1), 2),
            ("stale", PreviewMonitors.building(age: 42), 2),
            ("sampling", PreviewMonitors.building(sampled: false), 2),
            ("unknown-clusters", PreviewMonitors.building(clusters: false), 2),
            ("first-reading", PreviewMonitors.initialCPU(), 0),
            ("unavailable", PreviewMonitors.noSensors(), 0),
            ("no-processes", PreviewMonitors.emptyProcesses(), 2),
            ("long-names", PreviewMonitors.largeMachine(), 2),
        ]
        for (performance, efficiency) in Self.coreCounts {
            states.append(("\(performance + efficiency)-cores", PreviewMonitors.building(performance: performance, efficiency: efficiency), 2))
        }
        for state in states {
            try auditContrast("cpu-\(state.name)", popover(state.monitor, .cpu), display: state.display, atLeast: 15)
        }
    }

    @Test func cpuFitsALaptopWithAnyCoreCount() async throws {
        for (performance, efficiency) in Self.coreCounts {
            let monitor = PreviewMonitors.building(performance: performance, efficiency: efficiency)
            let natural = try await settled(popover(monitor, .cpu, height: 2000))
            let laptop = try await settled(popover(monitor, .cpu, height: 736))
            #expect(natural.pixelsHigh <= 736 * 2, "\(performance + efficiency) cores need \(natural.pixelsHigh / 2) points")
            #expect(try bytes(laptop) == bytes(natural))
        }
    }

    @Test func cpuKeepsItsHeightWhileProcessesAreSampled() throws {
        let sampling = try render(popover(PreviewMonitors.building(sampled: false), .cpu))
        #expect(try sampling.pixelsHigh == render(popover(PreviewMonitors.building(), .cpu)).pixelsHigh)
    }

    // MARK: Field

    @Test func boltsAreAsBrightAsTheirCores() throws {
        func fan(_ usage: [Double]) throws -> (left: Double, right: Double) {
            let source = PreviewMonitors.building()
            let cores = zip(source.coreLoads, usage).map { CoreLoad(name: $0.name, cluster: $0.cluster, usage: $1) }
            let monitor = Monitor(sensors: source.sensors, cpuLoad: 0.5, thermalState: .nominal, history: [], coreLoads: cores,
                                  sampledAt: PreviewMonitors.referenceDate)
            let field = try render(popover(monitor, .cpu).environment(\.inkAudit, InkAudit()))
            return (meanLuminance(field, in: CGRect(x: 20, y: 330, width: 150, height: 32)),
                    meanLuminance(field, in: CGRect(x: 230, y: 330, width: 150, height: 32)))
        }
        let busyLeft = try fan(Array(repeating: 1, count: 6) + Array(repeating: 0, count: 6))
        let busyRight = try fan(Array(repeating: 0, count: 6) + Array(repeating: 1, count: 6))
        #expect(busyLeft.left > busyLeft.right * 2, "\(busyLeft)")
        #expect(busyRight.right > busyRight.left * 2, "\(busyRight)")
    }

    @Test func boltsJoinAndStrikeTheReading() throws {
        let field = try render(popover(steady(1), .cpu).environment(\.inkAudit, InkAudit()))
        let channel = CGRect(x: 160, y: 222, width: 80, height: 30)
        #expect(peakLuminance(field, in: channel) > 0.4, "The channel must cross the space above the cores")
        #expect(peakLuminance(field, in: CGRect(x: 20, y: 222, width: 100, height: 20)) < 0.02, "Joined, the bolts leave the sides dark")
        #expect(peakLuminance(field, in: CGRect(x: 20, y: 50, width: 360, height: 60)) < 0.02, "Nothing passes the reading")
    }

    @Test func everyCoreKeepsItsOwnPlaceIncludingAnIdleOne() throws {
        var marks = FieldUniforms(marks: [], height: 700)
        #expect(marks.sources.isEmpty)
        marks = FieldUniforms(marks: [
            (.source(weight: max(0.001, 0)), CGRect(x: 10, y: 400, width: 6, height: 5)),
            (.source(weight: 0.5), CGRect(x: 40, y: 400, width: 6, height: 5)),
            (.strike, CGRect(x: 0, y: 160, width: 360, height: 1)),
        ], height: 700)
        #expect(marks.sources == [13, 300, 3, 0.001, 43, 300, 3, 0.5])
        #expect(marks.strike == 540)
        #expect(Updraft.Field.maxSources >= 48)
    }

    @Test func aChangeInLoadNeverMakesTheStormJump() {
        func storm(_ load: Double) -> FieldShape {
            FieldFigure.storm(load: load).shape(sources: [100, 300, 3, Float(load), 200, 300, 3, 0.5])!
        }
        let clock = FieldClock()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var date = start
        // An hour open, then a jump from idle to full load.
        for _ in 0..<36_000 {
            date.addTimeInterval(0.1)
            _ = clock.advance(to: date, toward: storm(0.1))
        }
        var before = clock.phase
        for _ in 0..<60 {
            date.addTimeInterval(1.0 / 30)
            _ = clock.advance(to: date, toward: storm(1))
            let after = clock.phase
            // The fastest any of these can move in one frame is one frame at full weight.
            #expect(after.churn >= before.churn && after.churn - before.churn <= 1.01 / 30)
            for index in 0..<2 {
                let moved: Double = after.travel[index] - before.travel[index]
                #expect(moved >= 0 && moved <= 1.01 / 30, "Core \(index) moved \(moved)")
            }
            before = after
        }
        let idleHour: Double = 3_600 * 0.1
        #expect(abs(before.travel[0] - idleHour) < 10, "An hour at a tenth of full load must add up to a tenth of an hour")
    }

    @Test func fixedMomentsMatchTheSpecsFrozenTime() {
        let shape = FieldFigure.storm(load: 0.5).shape(sources: [100, 300, 3, 0.25])!
        let phase = FieldPhase(seconds: 47, holding: shape)
        // The spec multiplies its frozen time by 0.06 + 0.86 * load, and by each core's load.
        let vigor: Double = 0.06 + 0.86 * 0.5
        #expect(phase.seconds == 47)
        #expect(abs(phase.churn - 47 * vigor) < 1e-9)
        #expect(phase.travel == [47 * 0.25])
    }

    @Test func oneFigureNeverMorphsIntoAnother() {
        let clock = FieldClock()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let heat = FieldFigure.heat(HeatLevel(celsius: 97)).shape(sources: [200, 270, 90, 1])!
        let storm = FieldFigure.storm(load: 0.4).shape(sources: [30, 340, 3, 0.4, 60, 340, 3, 0.2])!
        _ = clock.advance(to: start, toward: heat)
        #expect(clock.advance(to: start.addingTimeInterval(1.0 / 30), toward: storm) == storm)
        #expect(clock.advance(to: start.addingTimeInterval(2.0 / 30), toward: heat) == heat)
        #expect(clock.ticks == 3)
        #expect(clock.advance(to: start.addingTimeInterval(2.0 / 30), toward: storm) == storm,
                "Switching boards within a frame must not draw the last board's figure")
        #expect(clock.ticks == 3, "The same frame must not count twice")
    }

    @Test func joinedChannelIsAsBrightWhateverTheCoreCount() throws {
        func glow(_ performance: Int, _ efficiency: Int) throws -> Double {
            let source = PreviewMonitors.building(performance: performance, efficiency: efficiency)
            let cores = source.coreLoads.map { CoreLoad(name: $0.name, cluster: $0.cluster, usage: 1) }
            let monitor = Monitor(sensors: source.sensors, cpuLoad: 1, thermalState: .nominal, history: [], coreLoads: cores,
                                  sampledAt: PreviewMonitors.referenceDate)
            let field = try render(popover(monitor, .cpu).environment(\.inkAudit, InkAudit()))
            return meanLuminance(field, in: CGRect(x: 150, y: 222, width: 100, height: 50))
        }
        let few = try glow(6, 6), many = try glow(32, 16)
        #expect(many < few * 1.35, "48 cores glow \(many) against \(few) for 12")
        #expect(many > few * 0.65, "48 cores glow \(many) against \(few) for 12")
    }

    @Test func unmeasuredLoadIsHiddenWithItsSample() {
        let now = PreviewMonitors.referenceDate
        func shown(_ state: ReadingState, _ load: Double? = 445.4) -> Int? { Updraft.unmeasured(load, state: state, at: now) }
        #expect(shown(.available(now)) == 445)
        #expect(shown(.available(now.addingTimeInterval(0.8))) == 445)
        #expect(shown(.available(now.addingTimeInterval(-46))) == nil, "An estimate must not outlive the list it came from")
        #expect(shown(.loading) == nil)
        #expect(shown(.failed) == nil)
        #expect(shown(.available(now), nil) == nil)
    }

    // MARK: Text

    @Test func loadCaptionSaysWhatTheReadingIs() {
        let now = PreviewMonitors.referenceDate
        func caption(_ state: ReadingState) -> String { Updraft.loadCaption(state, at: now, interval: 6) }
        #expect(caption(.available(now)) == "CPU load")
        #expect(caption(.available(now.addingTimeInterval(-42))) == "CPU load, read 42 s ago")
        #expect(caption(.loading) == "Measuring CPU load")
        #expect(caption(.failed) == "CPU load unavailable")
    }

    @Test func coresAreGroupedAndSummarizedPastEighteen() {
        #expect(Updraft.CoreLabels(count: 14) == .each)
        #expect(Updraft.CoreLabels(count: 15) == .tight)
        #expect(Updraft.CoreLabels(count: 18) == .tight)
        #expect(Updraft.CoreLabels(count: 19) == .summaries)
        let known = Updraft.coreGroups(PreviewMonitors.building(performance: 20, efficiency: 8).coreLoads)
        #expect(known.map(\.summary) == ["20 performance, 86 to 96%", "8 efficiency, 70 to 84%"])
        let unknown = Updraft.coreGroups(PreviewMonitors.building(performance: 20, efficiency: 8, clusters: false).coreLoads)
        #expect(unknown.map(\.summary) == ["28 cores, 70 to 96%"])
        #expect(Updraft.coreGroups(PreviewMonitors.largeMachine().coreLoads).map(\.summary) == ["32 performance, 50%", "16 efficiency, 50%"])
    }
}
