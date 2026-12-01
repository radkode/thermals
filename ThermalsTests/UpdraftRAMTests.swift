import AppKit
import SwiftUI
import Testing
@testable import Thermals

/// The Updraft RAM board.
extension UpdraftTests {
    private static let tint = Updraft.Ink(rgb: Updraft.waterReading)

    // MARK: Rendering

    @Test func ramTextKeepsContrastInEveryState() throws {
        let states: [(name: String, monitor: Monitor, display: Int)] = [
            ("warn", PreviewMonitors.tank(), 2),
            ("normal", PreviewMonitors.tank(used: 14.2, pressure: .normal), 2),
            ("critical", PreviewMonitors.tank(used: 34.5, pressure: .critical), 2),
            ("stale", PreviewMonitors.tank(age: 42), 2),
            ("small", PreviewMonitors.tank(installed: 8), 2),
            ("large", PreviewMonitors.tank(installed: 512), 2),
            ("sampling", PreviewMonitors.tank(apps: 0, appState: .loading), 2),
            ("no-apps", PreviewMonitors.tank(apps: 0), 2),
            ("apps-failed", PreviewMonitors.tank(apps: 0, appState: .failed), 2),
            ("first-reading", PreviewMonitors.firstReading(), 0),
            ("unavailable", PreviewMonitors.noSensors(), 0),
        ]
        for state in states {
            try auditContrast("ram-\(state.name)", popover(state.monitor, .ram, height: 2000), display: state.display, atLeast: 15, submerged: Self.tint)
        }
    }

    /// The surface can cross any row, so a few sample levels are not enough. Critical pressure adds the most light.
    @Test func ramTextKeepsContrastWhereverTheSurfaceIs() throws {
        for step in 0...36 {
            let monitor = PreviewMonitors.tank(used: Double(step), pressure: .critical)
            try auditContrast("ram critical at \(step) of 36 GB", popover(monitor, .ram, height: 2000),
                              display: 2, atLeast: 15, submerged: Self.tint, writes: false)
        }
    }

    @Test func ramFitsWithSixAppsAndWithTen() async throws {
        for (apps, height) in [(6, 736.0), (10, 836.0)] {
            let monitor = PreviewMonitors.tank(apps: apps)
            let natural = try await settled(popover(monitor, .ram, height: 2000))
            #expect(Double(natural.pixelsHigh) <= height * 2, "\(apps) apps need \(natural.pixelsHigh / 2) points")
            #expect(try await bytes(settled(popover(monitor, .ram, height: height))) == bytes(natural))
        }
        let sampling = try render(popover(PreviewMonitors.tank(apps: 0, appState: .loading), .ram, height: 2000))
        #expect(try sampling.pixelsHigh == render(popover(PreviewMonitors.tank(), .ram, height: 2000)).pixelsHigh,
                "The popover must not grow when the first scan ends")
    }

    // MARK: Field

    @Test func surfaceStandsAtTheMemoryInUse() throws {
        for used in [9.0, 18, 27] {
            let field = try render(popover(PreviewMonitors.tank(used: used, pressure: .normal), .ram, height: 2000)
                .environment(\.inkAudit, InkAudit()))
            let height = Double(field.pixelsHigh) / 2
            let expected: Double = height - used / 36 * Updraft.Field.tank(in: height)
            // Between the names, the bars and the wall's marks, only the surface is this bright.
            let rows = stride(from: 60.0, to: height - 60, by: 1).map { y in
                (y: y, light: meanLuminance(field, in: CGRect(x: 12, y: y, width: 6, height: 1)))
            }
            let brightest = try #require(rows.max { $0.light < $1.light })
            #expect(brightest.light > 0.05, "\(used) GB")
            #expect(abs(brightest.y - expected) < 6, "\(used) GB should stand at \(expected), not \(brightest.y)")
        }
    }

    @Test func tankIsMeasuredFromThePopoverAndNotFromItsContent() {
        #expect(Updraft.Field.rim == Updraft.contentInsets.top + Updraft.Field.tabsHeight + 8)
        #expect(Updraft.Field.tank(in: 805) == 757)
        #expect(Updraft.Field.tank(in: 20) == 0)
        let shape = FieldFigure.tank(used: 0.5, cached: 0.6, boil: 0.5).shape(sources: [1, 2, 3, 4], tank: 757)!
        #expect(shape == FieldShape(kind: .tank, level: 0.5, vigor: 0.5, mist: 0.6, sources: [], tank: 757))
    }

    @Test func numberIsTintedOnlyBelowTheSurface() throws {
        func tinted(_ used: Double) throws -> Bool {
            let drawn = try render(popover(PreviewMonitors.tank(used: used, pressure: .normal), .ram, height: 2000))
            let digits = pixels(drawn, in: CGRect(x: 60, y: 60, width: 250, height: 100))
            let tint = Updraft.waterReading
            let count = digits.filter { abs($0[0] - tint.red) < 0.03 && abs($0[1] - tint.green) < 0.03 && abs($0[2] - tint.blue) < 0.03 }.count
            let white = digits.filter { $0.allSatisfy { $0 > 0.93 } }.count
            #expect((count > 200) != (white > 200), "\(used) GB: \(count) tinted and \(white) white pixels")
            return count > 200
        }
        #expect(try tinted(36), "A full tank covers the whole number")
        #expect(try !tinted(10), "A low one covers none of it")
    }

    @Test func numberOnlyFollowsWaterThatCanReachIt() {
        // The number ends 173 points down: the shell's 40, a gap of 6, and its own height.
        let foot: Double = Updraft.Field.rim - 8 + 6 + UpdraftReading.height
        #expect(abs(foot - 173) < 0.1)
        for height in [520.0, 577, 705, 805] {
            let tank: Double = Updraft.Field.tank(in: height)
            // Slosh lifts an end by up to 16 points and the swell by up to 2.3.
            let lowest: Double = (height - foot - 16 - 2.3) / tank
            #expect(Updraft.Field.numberReach < lowest, "At \(height) points the surface reaches the number from \(lowest)")
        }
    }

    @Test func numberFollowsTheWaterDownAndThenStops() async throws {
        let clock = FieldClock()
        func view(_ level: Double) -> AnyView {
            AnyView(Color.white.frame(width: 200, height: 100).modifier(Submerged(level: level))
                .environment(\.fieldMoment, FieldMoment(clock: clock, moves: true))
                .frame(width: 400, height: 700).coordinateSpace(.named(Updraft.Field.space)))
        }
        func frames(in seconds: Double) async throws -> Int {
            let before = clock.follows
            try await Task.sleep(for: .seconds(seconds))
            return clock.follows - before
        }
        let host = NSHostingView(rootView: view(0.9))
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 400, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        // Water that drops a second after the popover opens, and water that has stood high for a while.
        for high in [1.0, 4.0] {
            host.rootView = view(0.9)
            let following = try await frames(in: high)
            #expect(following >= 5, "A number in the water must follow it, after \(high) s")

            host.rootView = view(0.3)
            let falling = try await frames(in: 1)
            #expect(falling >= 5, "The number must follow the water until it has fallen away, after \(high) s")

            // It keeps changing a little, as it does at every reading.
            for step in 1...8 {
                host.rootView = view(0.3 + Double(step) / 1_000)
                try await Task.sleep(for: .milliseconds(500))
            }
            host.rootView = view(0.31)
            let late = try await frames(in: 1)
            #expect(late <= 2, "Small changes out of reach must not keep the number animating, after \(high) s, got \(late) frames")
        }
    }

    @Test func tintFollowsATiltedSurface() throws {
        let clock = FieldClock()
        var date = Date(timeIntervalSinceReferenceDate: 0)
        func tank(_ used: Double) -> FieldShape { FieldFigure.tank(used: used, cached: used, boil: 0).shape(sources: [], tank: 757)! }
        _ = clock.advance(to: date, toward: tank(0.2))
        while abs(clock.phase.slosh) < 6, date.timeIntervalSinceReferenceDate < 3 {
            date.addTimeInterval(1.0 / 30)
            _ = clock.advance(to: date, toward: tank(0.9))
        }
        let slosh = clock.phase.slosh
        #expect(abs(slosh) >= 6, "The surface must be tilted for this to measure anything")
        // Held in motion, so the number is drawn with the clock's slosh. A row of blocks stands in for the digits.
        func tinted(in area: CGRect, of bitmap: NSBitmapImageRep) -> Int {
            let tint = Updraft.waterReading
            return pixels(bitmap, in: area).filter {
                abs($0[0] - tint.red) < 0.05 && abs($0[1] - tint.green) < 0.05 && abs($0[2] - tint.blue) < 0.05
            }.count
        }
        let view = Color.white.frame(width: 400, height: 200)
            .modifier(Submerged(level: 0.5))
            .environment(\.fieldMoment, FieldMoment(clock: clock, moves: false))
            .coordinateSpace(.named(Updraft.Field.space))
        let drawn = try render(view)
        let left = tinted(in: CGRect(x: 10, y: 0, width: 40, height: 200), of: drawn)
        let right = tinted(in: CGRect(x: 350, y: 0, width: 40, height: 200), of: drawn)
        #expect(left > 500 && right > 500, "Both ends must reach the water, got \(left) and \(right)")
        #expect((left > right) == (slosh > 0), "A slosh of \(slosh) raises the left end, got \(left) and \(right)")
        // Each end is 40 points wide at 2x: the two waterlines differ by nearly twice the slosh.
        let difference: Double = Double(left - right) / 160
        #expect(abs(difference - 2 * slosh) < 4, "The ends differ by \(difference) points at a slosh of \(slosh)")
    }

    @Test func pressureChangesTheBubblesAndNotTheLevel() throws {
        func warmth(_ pressure: MemoryPressure) throws -> Double {
            let field = try render(popover(PreviewMonitors.tank(used: 27, pressure: pressure), .ram, height: 2000).environment(\.inkAudit, InkAudit()))
            let foot = pixels(field, in: CGRect(x: 130, y: 650, width: 180, height: 110))
            return foot.map { $0[0] - $0[2] }.reduce(0, +) / Double(foot.count)
        }
        let normal = try warmth(.normal), warn = try warmth(.warn), critical = try warmth(.critical)
        #expect(normal < warn && warn < critical, "\(normal), \(warn), \(critical)")
    }

    @Test func tankSloshesWhenMemoryChangesAndNotWhenLayoutDoes() {
        func tank(_ used: Double, height: Double = 757, boil: Double = 0) -> FieldShape {
            FieldFigure.tank(used: used, cached: used, boil: boil).shape(sources: [], tank: height)!
        }
        let clock = FieldClock()
        var date = Date(timeIntervalSinceReferenceDate: 0)
        func run(_ shape: FieldShape, frames: Int) -> Double {
            var most = 0.0
            for _ in 0..<frames {
                date.addTimeInterval(1.0 / 30)
                _ = clock.advance(to: date, toward: shape)
                most = max(most, abs(clock.phase.slosh))
            }
            return most
        }
        #expect(run(tank(0.5), frames: 30) == 0, "A steady level leaves the surface still")
        #expect(run(tank(0.5, height: 505), frames: 60) == 0, "A shorter popover must not shake the tank")
        #expect(run(tank(0.5, height: 757, boil: 1), frames: 30) == 0, "Pressure is the boil, not the level")
        let moved = run(tank(0.7), frames: 30)
        #expect(moved > 2 && moved <= 16, "A fifth of the tank must move the surface, got \(moved)")
        _ = run(tank(0.7), frames: 240)
        #expect(abs(clock.phase.slosh) < 0.1, "It must settle")
    }

    @Test func aChangeInPressureNeverMakesTheBubblesJump() {
        func tank(_ boil: Double) -> FieldShape { FieldFigure.tank(used: 0.5, cached: 0.6, boil: boil).shape(sources: [], tank: 757)! }
        let clock = FieldClock()
        var date = Date(timeIntervalSinceReferenceDate: 0)
        for _ in 0..<36_000 {
            date.addTimeInterval(0.1)
            _ = clock.advance(to: date, toward: tank(0))
        }
        var before = clock.phase.boil
        for _ in 0..<60 {
            date.addTimeInterval(1.0 / 30)
            _ = clock.advance(to: date, toward: tank(1))
            let moved: Double = clock.phase.boil - before
            // The spec's fastest bubbles run at 0.6 + 1.4 times the clock.
            #expect(moved > 0 && moved <= 2.01 / 30, "Moved \(moved) in one frame")
            before = clock.phase.boil
        }
        #expect(abs(FieldPhase(seconds: 47, holding: tank(0.5)).boil - 47 * 1.3) < 1e-9, "A fixed moment must match the spec's")
    }

    // MARK: Text

    @Test func memoryReadsAsWords() {
        let now = PreviewMonitors.referenceDate
        func caption(_ state: ReadingState) -> String { Updraft.memoryCaption(state, at: now, interval: 6) }
        #expect(caption(.available(now)) == "Memory used")
        #expect(caption(.available(now.addingTimeInterval(-42))) == "Memory, read 42 s ago")
        #expect(caption(.loading) == "Reading memory")
        #expect(caption(.failed) == "Memory unavailable")
        let total: UInt64 = 36 * 1_073_741_824
        #expect(Updraft.installed(total) == "36")
        #expect(Updraft.memoryRange(50...75, total: total) == "18.0 to 27.0 GB")
        #expect(Updraft.memoryRange(50...75, total: nil) == "50 to 75%")
    }

    @Test func appBarsAreRelativeToInstalledMemory() {
        func bar(_ gigabytes: Double, of installed: Double) -> Double { Updraft.appBar(gigabytes / installed) }
        let spec: Double = bar(4, of: 36)
        #expect(abs(spec - 0.5) < 1e-9, "On the spec's Mac a full bar is 8 GB")
        let small: Double = bar(1, of: 8), large: Double = bar(16, of: 128)
        #expect(abs(small - large) < 1e-9, "An eighth of the memory is the same bar on any Mac")
        #expect(bar(100, of: 36) == 1)
    }

    @Test func memoryPartLabelsDistinguishMissingFromMeasuredZero() {
        #expect(Updraft.memoryPartLabel("App", bytes: nil, total: nil) == "App, unavailable")
        #expect(Updraft.memoryPartLabel("App", bytes: 0, total: 16_000_000_000) == "App, 0.0 gigabytes, 0 percent of memory")
    }

    @Test func appRowsNeverShowOldFootprints() {
        let now = PreviewMonitors.referenceDate
        let twelve = (1...12).map { AppMemory(name: "App \($0)", bytes: UInt64(100 - $0)) }
        func rows(_ apps: [AppMemory], _ state: ReadingState) -> Updraft.RunningApps { Updraft.RunningApps(apps, state: state, at: now) }
        #expect(rows(twelve, .available(now)) == .ranked(Array(twelve.prefix(10))))
        #expect(rows(twelve, .available(now.addingTimeInterval(0.8))) == .ranked(Array(twelve.prefix(10))))
        #expect(rows(twelve, .available(now.addingTimeInterval(-46))) == .message("Waiting for a fresh sample"))
        #expect(rows([], .available(now)) == .message("No active apps in this sample"))
        #expect(rows([], .loading) == .sampling)
        #expect(rows([], .failed) == .message("App memory unavailable"))
    }

    @Test func tankFollowsTheReadingAndItsPressure() {
        func reading(_ pressure: MemoryPressure?, used: UInt64 = 60, cached: UInt64 = 20, total: UInt64 = 100) -> MemoryReading {
            MemoryReading(total: total, app: used, wired: 0, compressed: 0, cached: cached, free: 0, swapUsed: nil, pressure: pressure)
        }
        #expect(Updraft.tank(reading(.normal)) == .tank(used: 0.6, cached: 0.8, boil: 0))
        #expect(Updraft.tank(reading(.warn)) == .tank(used: 0.6, cached: 0.8, boil: 0.5))
        #expect(Updraft.tank(reading(.critical)) == .tank(used: 0.6, cached: 0.8, boil: 1))
        #expect(Updraft.tank(reading(nil)) == .tank(used: 0.6, cached: 0.8, boil: 0), "Unknown pressure must not look like strain")
        #expect(Updraft.tank(reading(.normal, used: 120)) == .tank(used: 1, cached: 1, boil: 0))
        #expect(Updraft.tank(reading(.normal, total: 0)) == nil)
    }
}
