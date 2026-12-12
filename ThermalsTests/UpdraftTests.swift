import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Thermals

/// The Updraft popover's tokens, field and shell. `TEST_RUNNER_SNAPSHOT_DIR=<dir>` also writes `updraft-*.png`.
@MainActor @Suite(.serialized)
struct UpdraftTests {
    nonisolated static let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"]

    // MARK: Tokens

    @Test func tokensMatchTheSpec() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let spec = try String(contentsOf: root.appendingPathComponent("docs/redesign/updraft.html"), encoding: .utf8)
        func line(_ marker: String) throws -> String {
            String(try #require(spec.split(separator: "\n").first { $0.contains(marker) }, "the spec no longer has \(marker)"))
        }
        func hex(_ text: String) throws -> Updraft.RGB {
            let match = try #require(text.firstMatch(of: /#([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})/))
            func channel(_ digits: Substring) -> Double { Double(Int(digits, radix: 16)!) }
            return Updraft.RGB(channel(match.1), channel(match.2), channel(match.3))
        }
        func triples(_ text: String) -> [Updraft.RGB] {
            text.matches(of: /\[(\d+),\s*(\d+),\s*(\d+)\]/).map { Updraft.RGB(Double($0.1)!, Double($0.2)!, Double($0.3)!) }
        }
        func alpha(_ text: String) throws -> Double {
            Double(try #require(text.firstMatch(of: /,\s*(0?\.\d+)\)/)).1)!
        }

        #expect(try hex(line("--ground:")) == Updraft.ground)
        #expect(try hex(line("--ink:")) == Updraft.Ink.primary.rgb)
        #expect(try alpha(line("--ink-2:")) == Updraft.Ink.secondary.opacity)
        #expect(try alpha(line("--ink-3:")) == Updraft.Ink.tertiary.opacity)
        #expect(try alpha(line("--hair:")) == Updraft.Ink.hairline.opacity)
        #expect(triples(try line("const STOPS =")) == Updraft.heat.stops.map(\.rgb))
        #expect(triples(try line("const VOLT =")) == Updraft.volt.stops.map(\.rgb))
        #expect(triples(try line("const WATER =")) == Updraft.water.stops.map(\.rgb))
        let pressure = try line("const PRESSURE_INK =")
        #expect(try hex(String(pressure[pressure.range(of: "serious")!.upperBound...])) == Updraft.pressureWarn)
        #expect(try hex(String(pressure[pressure.range(of: "critical")!.upperBound...])) == Updraft.pressureCritical)
    }

    @Test func heatRampSharesTheBandEdges() {
        #expect(Updraft.heat.stops.map(\.position) == Board.darkHeatStops.map(\.position))
        #expect(Updraft.heat.rgb(at: -1) == Updraft.RGB(111, 156, 200))
        #expect(Updraft.heat.rgb(at: 2) == Updraft.RGB(255, 64, 56))
        let middle = Updraft.heat.rgb(at: (HeatLevel.burnStart + 1) / 2)
        let green: Double = middle.green * 255, blue: Double = middle.blue * 255
        #expect(abs(green - 88) < 1e-6)
        #expect(abs(blue - 52) < 1e-6)
        #expect(Updraft.heat.uniform.count == 24)
        let coolest: [Float] = [0, 111, 156, 200]
        #expect(Updraft.heat.uniform.prefix(4).enumerated().map { $0.offset == 0 ? $0.element : $0.element * 255 } == coolest)
    }

    // MARK: Field inputs

    @Test func calmZonesUnionByIdAndSourcesMeasureFromTheFoot() {
        let other = CalmZone(id: 7, strength: 0.5)
        let uniforms = FieldUniforms(marks: [
            (.calm(other), CGRect(x: 10, y: 300, width: 20, height: 10)),
            (.calm(.tabs), CGRect(x: 20, y: 14, width: 40, height: 26)),
            (.source(weight: 0.5), CGRect(x: 100, y: 660, width: 44, height: 1)),
            (.calm(.tabs), CGRect(x: 70, y: 14, width: 60, height: 26)),
            (.calm(CalmZone(id: 7, strength: 0.25)), CGRect(x: 10, y: 320, width: 20, height: 10)),
            (.calm(.footer), .zero),
            (.source(weight: 0), CGRect(x: 0, y: 0, width: 10, height: 10)),
        ], height: 700)
        #expect(uniforms.calm == [20, 14, 130, 40, 0.12, 10, 300, 30, 330, 0.25])
        #expect(uniforms.sources == [122, 40, 22, 0.5])
    }

    @Test func fieldInputsStayWithinTheShaderLimits() {
        let zones = (0..<20).map { (FieldMark.Kind.calm(CalmZone(id: $0, strength: 0.1)), CGRect(x: 0, y: CGFloat($0) * 10, width: 5, height: 5)) }
        let sources = (0..<Updraft.Field.maxSources + 8).map { _ in (FieldMark.Kind.source(weight: 1), CGRect(x: 0, y: 0, width: 4, height: 1)) }
        let uniforms = FieldUniforms(marks: zones + sources, height: 100)
        #expect(uniforms.calm.count == Updraft.Field.maxCalmZones * 5)
        #expect(uniforms.sources.count == Updraft.Field.maxSources * 4)
    }

    @Test func clockMovesOnlyForNewFramesAndNotWhileHeld() {
        let clock = FieldClock()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let shape = FieldShape(level: 0.5, vigor: 0.6, sources: [])
        // The spec's 0.22 + 1.05 * vigor.
        let rate = 0.85
        func time(at seconds: Double) -> Double {
            _ = clock.advance(to: start.addingTimeInterval(seconds), toward: shape)
            return clock.phase.heat
        }
        let origin = time(at: 0)
        #expect(clock.ticks == 1)
        #expect(time(at: 0) == origin)
        #expect(clock.ticks == 1, "The same frame must not count twice")
        let frame: Double = time(at: 1.0 / 30) - origin
        #expect(abs(frame - rate / 30) < 1e-9)
        let hitch: Double = time(at: 5) - origin
        #expect(abs(hitch - frame - rate * 0.1) < 1e-9, "A stalled frame must not jump the field forward")
        _ = clock.hold(at: shape)
        #expect(clock.phase.heat - origin == hitch)
        #expect(time(at: 3_600) - origin == hitch, "Time the field spent held must not reach the shader")
        clock.stop()
        #expect(time(at: 7_200) - origin == hitch, "Time the popover spent closed must not reach the shader")
        #expect(clock.ticks == 5)
    }

    @Test func heatFigureIsCalmWhenCoolAndViolentWhenHot() {
        #expect(FieldFigure.none.vigor == 0)
        #expect(FieldFigure.heat(HeatLevel(celsius: 30)).vigor == 0)
        #expect(FieldFigure.heat(HeatLevel(celsius: 105)).vigor == 1)
        let half: Double = FieldFigure.heat(HeatLevel(position: 0.5)).vigor
        #expect(abs(half - 0.5) < 1e-9)
        let hottest = FieldFigure.heat(HeatLevel(celsius: 105)).shape(sources: [])
        let fastest: Double = FieldPhase(seconds: 1, holding: hottest).heat
        #expect(abs(fastest - 1.27) < 1e-9)
        #expect(FieldMode.live.dim == 1)
        #expect(FieldMode.live.saturation == 1)
        #expect(FieldMode.held.dim == 0.5)
        #expect(FieldMode.held.saturation == 0.25)
        #expect(FieldMode.off.dim == 0)
    }

    @Test func footerSaysHowOldTheReadingIs() {
        let now = PreviewMonitors.referenceDate
        func text(_ state: ReadingState, _ board: BoardKind = .heat) -> String { Updraft.freshness(state, board: board, at: now, interval: 6) }
        #expect(text(.available(now)) == "Read just now")
        #expect(text(.available(now.addingTimeInterval(-3))) == "Read 3 s ago")
        #expect(text(.available(now.addingTimeInterval(-42))) == "Stale 42 s")
        #expect(text(.available(now.addingTimeInterval(-240))) == "Stale 4 min")
        #expect(text(.loading) == "Waiting for the first reading")
        #expect(text(.failed) == "Read failed")
        #expect(text(.unavailable) == "Temperature unavailable")
        #expect(text(.unavailable, .cpu) == "CPU load unavailable")
        #expect(text(.unavailable, .ram) == "Memory unavailable")
    }

    // MARK: Rendering

    @Test func shellFieldIsDrawnAndRepeatable() async throws {
        let first = try await settled(shell())
        try write(first, "shell")
        let field = CGRect(x: 0, y: 60, width: 400, height: 500)
        #expect(distinctColors(first, in: field) > 200, "The plume must show between the tabs and the footer")
        #expect(peakLuminance(first, in: field) > 0.2)
        #expect(try bytes(render(shell())) == bytes(first), "A fixed field time must render the same bytes")
    }

    @Test func fieldThinsBehindCalmZones() throws {
        func patch(calm: Bool) -> some View {
            ZStack(alignment: .bottom) {
                Color.clear.frame(width: 160, height: 60).calm(CalmZone(id: 0, strength: calm ? 0.1 : 1)).frame(maxHeight: .infinity)
                Color.clear.frame(width: 240, height: 1).fieldSource(weight: 1)
            }
            .frame(width: 400, height: 500)
            .fieldBackground(.heat(HeatLevel(celsius: 97)))
            .environment(\.snapshotRendering, true)
        }
        let zone = CGRect(x: 120, y: 220, width: 160, height: 60)
        let open = meanLuminance(try render(patch(calm: false)), in: zone)
        let thinned = meanLuminance(try render(patch(calm: true)), in: zone)
        let ground = Self.luminance(Updraft.ground.red, Updraft.ground.green, Updraft.ground.blue)
        #expect(open > ground * 4, "The plume must cross the zone for this to measure anything")
        let remaining: Double = (thinned - ground) / (open - ground)
        #expect(remaining < 0.2, "A zone of strength 0.1 left \(remaining) of the field")
    }

    @Test func heldDrainsTheFieldAndOffLeavesTheGround() throws {
        func field(_ mode: FieldMode) -> some View {
            Color.clear.frame(width: 240, height: 1).fieldSource(weight: 1)
                .frame(width: 400, height: 500, alignment: .bottom)
                .fieldBackground(.heat(HeatLevel(celsius: 97)), mode: mode)
                .environment(\.snapshotRendering, true)
        }
        let area = CGRect(x: 0, y: 0, width: 400, height: 500)
        let live = try render(field(.live))
        let held = try render(field(.held))
        let off = try render(field(.off))
        let drained: Double = peakChroma(held, in: area) / peakChroma(live, in: area)
        #expect(drained < 0.4, "A held field kept \(drained) of its color")
        #expect(peakLuminance(held, in: area) < peakLuminance(live, in: area))
        #expect(peakLuminance(off, in: area) < 0.006, "With no reading only the ground and its grain remain")
    }

    @Test func shellTextKeepsContrastAgainstTheRenderedField() throws {
        let states: [(String, Monitor, BoardKind, Bool)] = [
            ("heat-hot", PreviewMonitors.hot(), .heat, false), ("heat-cool", PreviewMonitors.cool(), .heat, false),
            ("heat-stale", PreviewMonitors.stale(), .heat, false), ("cpu", PreviewMonitors.hot(), .cpu, false),
            ("ram", PreviewMonitors.hot(), .ram, false), ("settings", PreviewMonitors.cool(), .heat, true),
        ]
        for (name, monitor, board, settings) in states {
            let audit = InkAudit()
            let view = popover(monitor, board, settings: settings)
            try write(try render(view), "popover-\(name)")
            let field = try render(view.environment(\.inkAudit, audit))
            #expect(audit.samples.count > 7, "\(name): the shell's seven texts, and the screen's own")
            for sample in audit.samples where !sample.edged {
                let ratio = worstContrast(of: sample.ink, on: field, in: sample.frame)
                #expect(ratio >= 4.5, "\(name): ink at \(sample.frame) reaches only \(ratio):1")
            }
        }
        let audit = InkAudit()
        let bare = try render(shell().environment(\.inkAudit, audit))
        let ratios: [Double] = audit.samples.map { worstContrast(of: $0.ink, on: bare, in: $0.frame) }
        #expect(ratios.count == 7)
        #expect(ratios.allSatisfy { $0 >= 4.5 }, "bare shell ratios \(ratios)")
    }

    @Test func boardsKeepTheirNaturalHeightOnALaptopAndScrollPastIt() async throws {
        for board in BoardKind.allCases {
            let natural = try await settled(popover(PreviewMonitors.hot(), board, height: 2000))
            let laptop = try await settled(popover(PreviewMonitors.hot(), board, height: 736))
            #expect(natural.pixelsWide == 800)
            #expect(natural.pixelsHigh < 736 * 2, "\(board) must fit a laptop without scrolling")
            #expect(try bytes(laptop) == bytes(natural), "\(board) must keep its natural layout")
        }
        #expect(try render(popover(PreviewMonitors.largeMachine(), .cpu, height: 736)).pixelsHigh < 736 * 2, "48 cores must fit a laptop")
        #expect(try render(popover(PreviewMonitors.largeMachine(), .cpu, height: 520)).pixelsHigh == 520 * 2)
    }

    @Test func savedRedesignSwitchHasNoEffect() throws {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        // The argument domain outranks saved preferences and is never written to disk.
        for saved in [false, true] {
            defaults.setVolatileDomain(arguments.merging(["updraftPopover": saved, "board": BoardKind.ram.rawValue]) { $1 },
                                       forName: UserDefaults.argumentDomain)
            let audit = InkAudit()
            _ = try render(PopoverView(monitor: PreviewMonitors.hot()).environment(\.snapshotRendering, true).environment(\.inkAudit, audit))
            #expect(audit.samples.count > 7, "With updraftPopover saved as \(saved), the popover must still be Updraft")
        }
    }

    // MARK: Frames

    @Test func fieldDrawsNoFramesWhileThePopoverIsClosed() async throws {
        let clock = FieldClock()
        func view(visible: Bool) -> AnyView {
            AnyView(PopoverView(monitor: PreviewMonitors.hot(), panelIsVisible: visible, pinnedBoard: .heat)
                .environment(\.fieldClock, clock).environment(\.fieldReducesMotion, false))
        }
        let host = NSHostingView(rootView: view(visible: false))
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 400, height: 720), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(600))
        #expect(clock.ticks == 0, "A closed popover must not start the field")

        host.rootView = view(visible: true)
        try await Task.sleep(for: .milliseconds(300))
        let before = clock.ticks, began = ContinuousClock.now
        try await Task.sleep(for: .seconds(1))
        let frames: Int = clock.ticks - before
        let seconds: Double = (ContinuousClock.now - began) / .seconds(1)
        let ceiling: Double = Updraft.Field.framesPerSecond * seconds + 2
        #expect(frames >= 5, "An open popover must animate the field, got \(frames) frames in \(seconds) s")
        #expect(Double(frames) <= ceiling, "The field must stay at 30 frames per second, got \(frames) in \(seconds) s")

        host.rootView = view(visible: false)
        try await Task.sleep(for: .milliseconds(200))
        let closed = clock.ticks
        try await Task.sleep(for: .milliseconds(600))
        #expect(clock.ticks == closed, "Closing the popover must stop the field")
    }

    @Test func reduceMotionHoldsOneStillFrame() async throws {
        let clock = FieldClock()
        let view = popover(PreviewMonitors.hot(), .heat, snapshot: false)
            .environment(\.fieldClock, clock).environment(\.fieldReducesMotion, true)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 400, height: 720), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(800))
        #expect(clock.ticks == 0, "Reduce Motion must not run the animation clock")

        let still = try await settled(view)
        try await Task.sleep(for: .milliseconds(300))
        #expect(try bytes(render(view)) == bytes(still), "Reduce Motion must hold the same frame")
        #expect(peakLuminance(still, in: CGRect(x: 0, y: 60, width: 400, height: 300)) > 0.2, "The still frame must still show the figure")
        #expect(try bytes(render(popover(PreviewMonitors.hot(), .heat))) != bytes(still), "The still frame is its own moment, not the snapshot's")
    }

    // MARK: Helpers

    func popover(_ monitor: Monitor, _ board: BoardKind, settings: Bool = false, height: CGFloat = 768,
                 unit: TemperatureUnit = .celsius, open: Set<HeatSection> = [], updater: Updater? = nil,
                 snapshot: Bool = true) -> some View {
        PopoverView(monitor: monitor, updater: updater, pinnedBoard: board, pinnedUnit: unit, previewSettings: settings,
                    previewOpen: open, previewHeight: height)
            .environment(\.snapshotRendering, snapshot)
    }

    /// The shell around empty content, so everything between the tabs and the footer is the field.
    private func shell() -> some View {
        UpdraftShell(board: .constant(.heat), settingsOpen: false, toggleSettings: {}, freshness: "Read 3 s ago") {
            Color.clear.frame(height: 520)
        } updateRow: {
            EmptyView()
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 30) {
                ForEach([44.0, 36, 28, 20, 14], id: \.self) { Color.clear.frame(width: $0, height: 1).fieldSource(weight: $0 / 50) }
            }
            .padding(.bottom, 42)
        }
        .frame(width: Updraft.width)
        .fieldBackground(.heat(HeatLevel(celsius: 97)))
        .environment(\.colorScheme, .dark)
        .environment(\.snapshotRendering, true)
    }

    func render(_ view: some View) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    private static var processHasSettled = false

    /// ImageRenderer output shifts early (#97): once about a second into a process, and a shader field once more at its third render.
    /// Warm the view up past both, then compare only what follows.
    static func settle(_ render: () throws -> Void) async throws {
        if !processHasSettled {
            try render()
            try await Task.sleep(for: .milliseconds(1_500))
            processHasSettled = true
        }
        for _ in 0..<3 { try render() }
    }

    func settled(_ view: some View) async throws -> NSBitmapImageRep {
        try await Self.settle { _ = try render(view) }
        return try render(view)
    }

    func bytes(_ bitmap: NSBitmapImageRep) throws -> Data {
        try #require(bitmap.cgImage?.dataProvider?.data) as Data
    }

    func write(_ bitmap: NSBitmapImageRep, _ name: String) throws {
        guard let directory = Self.directory else { return }
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("updraft-\(name).png"))
    }

    /// Red, green and blue of every pixel under `rect`, given in points from the top left.
    func pixels(_ bitmap: NSBitmapImageRep, in rect: CGRect) -> [[Double]] {
        let scale = CGFloat(bitmap.pixelsWide) / Updraft.width
        let read = reader(bitmap)
        var result: [[Double]] = []
        for y in max(0, Int(rect.minY * scale))..<min(bitmap.pixelsHigh, Int((rect.maxY * scale).rounded(.up))) {
            for x in max(0, Int(rect.minX * scale))..<min(bitmap.pixelsWide, Int((rect.maxX * scale).rounded(.up))) {
                let pixel = read(x, y)
                result.append([Double(pixel.0) / 255, Double(pixel.1) / 255, Double(pixel.2) / 255])
            }
        }
        return result
    }

    /// Reads stored samples from memory. `getPixel` gives the same values, but a call per sample is too slow for a sweep.
    private func reader(_ bitmap: NSBitmapImageRep) -> (Int, Int) -> (Int, Int, Int) {
        var probe = [UInt](repeating: 0, count: bitmap.samplesPerPixel)
        guard let data = bitmap.bitmapData, bitmap.bitsPerSample == 8, !bitmap.isPlanar else {
            return { x, y in
                bitmap.getPixel(&probe, atX: x, y: y)
                return (Int(probe[0]), Int(probe[1]), Int(probe[2]))
            }
        }
        let row = bitmap.bytesPerRow, step = bitmap.bitsPerPixel / 8
        let first = bitmap.bitmapFormat.contains(.alphaFirst) ? 1 : 0
        return { x, y in
            let pixel = data + y * row + x * step + first
            return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
        }
    }

    @Test func barsUseTheAvailableTrackWithAndWithoutScrollbars() throws {
        for width in [344, 360] {
            let track = width - 124 - 60
            for percent in [0, 150, 273, 300] {
                let row = UpdraftBarRow(name: "", value: "", valueInk: .primary,
                                        length: Updraft.processBar(Double(percent)), bar: Updraft.Ink.primary.rgb, weight: 0)
                let image = try render(row.frame(width: CGFloat(width)).background(Color.black))
                let pixel = reader(image)
                let lit = (0..<image.pixelsWide).filter { pixel($0, image.pixelsHigh / 2).0 > 128 }
                let expected = max(4, Double(track * percent) / 300)
                #expect(abs(Double(lit.count) / 2 - expected) <= 0.5)
                #expect(try #require(lit.first) + #require(lit.last) + 1 == 2 * (2 * 124 + track))
            }
        }
    }

    @Test func fastPixelsMatchGetPixel() throws {
        let bitmap = try render(popover(PreviewMonitors.burning(), .heat))
        let read = reader(bitmap)
        var sample = [UInt](repeating: 0, count: bitmap.samplesPerPixel)
        var distinct = Set<[Int]>()
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 37) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 23) {
                bitmap.getPixel(&sample, atX: x, y: y)
                let pixel = read(x, y)
                let expected: [Int] = [Int(sample[0]), Int(sample[1]), Int(sample[2])]
                #expect([pixel.0, pixel.1, pixel.2] == expected)
                distinct.insert([pixel.0, pixel.1, pixel.2])
            }
        }
        #expect(distinct.count > 50, "A blank image would match too")
    }

    private static func luminance(_ red: Double, _ green: Double, _ blue: Double) -> Double {
        func linear(_ channel: Double) -> Double { channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func peakLuminance(_ bitmap: NSBitmapImageRep, in rect: CGRect) -> Double {
        pixels(bitmap, in: rect).map { Self.luminance($0[0], $0[1], $0[2]) }.max() ?? 0
    }

    func meanLuminance(_ bitmap: NSBitmapImageRep, in rect: CGRect) -> Double {
        let values = pixels(bitmap, in: rect).map { Self.luminance($0[0], $0[1], $0[2]) }
        return values.reduce(0, +) / Double(max(1, values.count))
    }

    private func peakChroma(_ bitmap: NSBitmapImageRep, in rect: CGRect) -> Double {
        pixels(bitmap, in: rect).map { $0.max()! - $0.min()! }.max() ?? 0
    }

    private func distinctColors(_ bitmap: NSBitmapImageRep, in rect: CGRect) -> Int {
        Set(pixels(bitmap, in: rect).map { Int($0[0] * 255) << 16 | Int($0[1] * 255) << 8 | Int($0[2] * 255) }).count
    }

    /// `worstContrast` for text with its own dark edge: the pixels its glyphs cover and those within 1.5 points of them.
    func worstEdgedContrast(of ink: Updraft.Ink, drawn: NSBitmapImageRep, on field: NSBitmapImageRep, in frame: CGRect) -> (ratio: Double, covered: Int) {
        let scale = CGFloat(field.pixelsWide) / Updraft.width
        let box = frame.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        let reach = Int(1.5 * scale)
        let (before, after) = (reader(field), reader(drawn))
        let wide = field.pixelsWide, high = field.pixelsHigh
        var near = [Bool](repeating: false, count: wide * high)
        var covered = 0
        for y in max(0, Int(box.minY))..<min(high, Int(box.maxY)) {
            for x in max(0, Int(box.minX))..<min(wide, Int(box.maxX)) {
                let (old, new) = (before(x, y), after(x, y))
                // Ink only ever brightens a channel; its shadow only darkens them.
                guard max(new.0 - old.0, new.1 - old.1, new.2 - old.2) > 50 else { continue }
                covered += 1
                for dy in -reach...reach {
                    for dx in -reach...reach where dx * dx + dy * dy <= reach * reach {
                        if (0..<wide).contains(x + dx), (0..<high).contains(y + dy) { near[(y + dy) * wide + x + dx] = true }
                    }
                }
            }
        }
        var worst = Double.infinity
        for index in near.indices where near[index] {
            let pixel = before(index % wide, index / wide)
            worst = min(worst, contrast(of: ink, on: Double(pixel.0) / 255, Double(pixel.1) / 255, Double(pixel.2) / 255))
        }
        return (worst.isFinite ? worst : 0, covered)
    }

    /// Writes `view` as a snapshot and checks all of its text against the field behind it.
    /// `submerged` also checks the large number in this ink, for when part of it stands in water.
    func auditContrast(_ name: String, _ view: some View, display: Int, atLeast texts: Int,
                       submerged: Updraft.Ink? = nil, writes: Bool = true) throws {
        let audit = InkAudit()
        let drawn = try render(view)
        if writes { try write(drawn, name) }
        let field = try render(view.environment(\.inkAudit, audit))
        #expect(audit.samples.count > texts, "\(name): the board's text must be audited, not only the shell's")
        let edged = audit.samples.filter(\.edged)
        #expect(edged.count == display, "\(name): a reading is a number and its unit, and a missing one is neither")
        for sample in edged {
            for ink in [sample.ink] + [submerged].compactMap({ $0 }) {
                let (ratio, covered) = worstEdgedContrast(of: ink, drawn: drawn, on: field, in: sample.frame)
                #expect(covered > 300, "\(name): the glyphs must be found for this to measure anything")
                #expect(ratio >= 4.5, "\(name): display ink at \(sample.frame) reaches only \(ratio):1")
            }
        }
        for sample in audit.samples where !sample.edged {
            let ratio = worstContrast(of: sample.ink, on: field, in: sample.frame)
            #expect(ratio >= 4.5, "\(name): ink at \(sample.frame) reaches only \(ratio):1")
        }
        #expect(audit.samples.allSatisfy { $0.frame.minX >= 0 && $0.frame.maxX <= Updraft.width }, "\(name): text must stay inside the popover")
    }

    /// The spec's audit: the ink, composited over each field pixel behind it, against that pixel.
    func worstContrast(of ink: Updraft.Ink, on field: NSBitmapImageRep, in frame: CGRect) -> Double {
        let scale = CGFloat(field.pixelsWide) / Updraft.width
        let read = reader(field)
        var worst = Double.infinity
        // Text sits on smooth parts of the field, so most pixels repeat: measure each color once.
        var seen = Set<Int>()
        for y in max(0, Int(frame.minY * scale))..<min(field.pixelsHigh, Int((frame.maxY * scale).rounded(.up))) {
            for x in max(0, Int(frame.minX * scale))..<min(field.pixelsWide, Int((frame.maxX * scale).rounded(.up))) {
                let pixel = read(x, y)
                guard seen.insert(pixel.0 << 16 | pixel.1 << 8 | pixel.2).inserted else { continue }
                worst = min(worst, contrast(of: ink, on: Double(pixel.0) / 255, Double(pixel.1) / 255, Double(pixel.2) / 255))
            }
        }
        return worst.isFinite ? worst : 0
    }

    private func contrast(of ink: Updraft.Ink, on red: Double, _ green: Double, _ blue: Double) -> Double {
        func over(_ channel: Double, _ under: Double) -> Double { channel * ink.opacity + under * (1 - ink.opacity) }
        let text = Self.luminance(over(ink.rgb.red, red), over(ink.rgb.green, green), over(ink.rgb.blue, blue))
        let behind = Self.luminance(red, green, blue)
        return (max(text, behind) + 0.05) / (min(text, behind) + 0.05)
    }
}
