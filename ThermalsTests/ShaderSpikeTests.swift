import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Thermals

/// Feasibility spike for #91, not product tests. Opt in: `TEST_RUNNER_SHADER_SPIKE_DIR=<dir> xcodebuild ... test`.
/// `TEST_RUNNER_SHADER_SPIKE_COST=1` adds the on-screen cost run, which shows a window for about 80 seconds.
@MainActor @Suite(.serialized)
struct ShaderSpikeTests {
    nonisolated static let directory = ProcessInfo.processInfo.environment["SHADER_SPIKE_DIR"]
    nonisolated static let measuresCost = ProcessInfo.processInfo.environment["SHADER_SPIKE_COST"] == "1"

    // MARK: Question 1, live rendering

    @Test(.enabled(if: directory != nil))
    func nativeHostDrawsColorEffect() async throws {
        for controller in [false, true] {
            let name = controller ? "controller" : "view"
            let hosted = try await host(ShaderProbeView(), size: CGSize(width: 128, height: 64), controller: controller)
            defer { hosted.window.close() }
            let screen = try #require(windowServerImage(hosted.window), "the window server capture is the only native path that sees shaders")
            try write(screen, "probe-native-\(name)-windowserver")
            let low = pixel(screen, 64, 32), high = pixel(screen, 192, 96)
            record("Q1 native \(name) window server \(screen.pixelsWide)x\(screen.pixelsHigh) (64,32)=\(low) (192,96)=\(high)")
            #expect(high[0] - low[0] > 60 && high[1] - low[1] > 60 && low[2] - high[2] > 60, "the composited window must contain the probe gradient")

            let cached = try cache(hosted.view)
            try write(cached, "probe-native-\(name)-cache")
            let cachedLow = pixel(cached, 64, 32), cachedHigh = pixel(cached, 192, 96)
            record("Q1 native \(name) cacheDisplay \(cached.pixelsWide)x\(cached.pixelsHigh) (64,32)=\(cachedLow) (192,96)=\(cachedHigh)")
            #expect(cachedLow == cachedHigh, "cacheDisplay is expected to draw the unshaded rectangle")
        }
    }

    @Test(.enabled(if: directory != nil))
    func nativeHostDrawsTextEffects() async throws {
        var inks: [String: (red: Int, blue: Int, left: Int)] = [:]
        for (name, effect) in [("none", ShaderTextView.Effect.none), ("layer", .layer), ("distortion", .distortion)] {
            let hosted = try await host(ShaderTextView(effect: effect), size: CGSize(width: 240, height: 48), controller: false)
            defer { hosted.window.close() }
            let screen = try #require(windowServerImage(hosted.window))
            try write(screen, "text-native-\(name)-windowserver")
            inks[name] = ink(screen)
            record("Q1 native text \(name) window server ink=\(inks[name]!) cacheDisplay ink=\(ink(try cache(hosted.view)))")
        }
        try expectTextEffects(inks)
    }

    /// The app's real host: an `NSHostingController` as the content of a dark `NSPopover`.
    @Test(.enabled(if: directory != nil))
    func popoverDrawsColorEffect() async throws {
        let anchor = NSWindow(contentRect: CGRect(x: 300, y: 700, width: 24, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
        anchor.isReleasedWhenClosed = false
        anchor.contentView = NSView()
        anchor.orderFrontRegardless()
        defer { anchor.close() }
        let hosting = NSHostingController(rootView: ShaderProbeView())
        hosting.sizingOptions = [.minSize, .maxSize, .preferredContentSize]
        hosting.view.setFrameSize(hosting.view.fittingSize)
        let popover = NSPopover()
        popover.contentViewController = hosting
        popover.contentSize = hosting.view.fittingSize
        popover.behavior = .applicationDefined
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.animates = false
        let anchorView = try #require(anchor.contentView)
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
        defer { popover.close() }
        try await Task.sleep(for: .milliseconds(600))
        let window = try #require(hosting.view.window)
        let screen = try #require(windowServerImage(window))
        try write(screen, "probe-popover-windowserver")
        // The popover window adds an arrow and chrome, so locate the content by its frame inside the window.
        let frame = hosting.view.convert(hosting.view.bounds, to: nil)
        let scale = Double(screen.pixelsWide) / window.frame.width
        func sample(_ x: Double, _ y: Double) -> [Int] {
            pixel(screen, Int((frame.minX + frame.width * x) * scale), Int((window.frame.height - frame.maxY + frame.height * y) * scale))
        }
        let low = sample(0.25, 0.25), high = sample(0.75, 0.75)
        record("Q1 popover window server \(screen.pixelsWide)x\(screen.pixelsHigh) content=\(frame) (25%,25%)=\(low) (75%,75%)=\(high) shown=\(popover.isShown)")
        #expect(high[0] - low[0] > 60 && high[1] - low[1] > 60 && low[2] - high[2] > 60, "the popover must contain the probe gradient")
    }

    // MARK: Question 2, snapshots

    /// Always on, so one CI run says whether the runner draws shader effects offscreen.
    @Test func runnerDrawsShadersOffscreen() throws {
        let probe = try rendered(ShaderProbeView())
        let low = pixel(probe, 64, 32), high = pixel(probe, 192, 96)
        record("CI ImageRenderer probe (64,32)=\(low) (192,96)=\(high)")
        #expect(high[0] - low[0] > 60 && high[1] - low[1] > 60 && low[2] - high[2] > 60, "probe (64,32)=\(low) (192,96)=\(high)")
        let layer = ink(try rendered(ShaderTextView(effect: .layer))), plain = ink(try rendered(ShaderTextView(effect: .none)))
        record("CI ImageRenderer text plain=\(plain) layer=\(layer)")
        #expect(plain.red > 0 && layer.red == 0 && layer.blue > 0, "layerEffect must recolour the ink: plain=\(plain) layer=\(layer)")
    }

    @Test(.enabled(if: directory != nil))
    func imageRendererDrawsColorEffect() throws {
        let bitmap = try rendered(ShaderProbeView())
        try write(bitmap, "probe-imagerenderer")
        let low = pixel(bitmap, 64, 32), high = pixel(bitmap, 192, 96)
        record("Q2 ImageRenderer probe \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) (64,32)=\(low) (192,96)=\(high)")
        #expect(high[0] - low[0] > 60 && high[1] - low[1] > 60 && low[2] - high[2] > 60, "ImageRenderer must contain the probe gradient")
    }

    @Test(.enabled(if: directory != nil))
    func imageRendererDrawsTextEffects() throws {
        var inks: [String: (red: Int, blue: Int, left: Int)] = [:]
        for (name, effect) in [("none", ShaderTextView.Effect.none), ("layer", .layer), ("distortion", .distortion)] {
            let bitmap = try rendered(ShaderTextView(effect: effect))
            try write(bitmap, "text-imagerenderer-\(name)")
            inks[name] = ink(bitmap)
            record("Q2 ImageRenderer text \(name) ink=\(inks[name]!)")
        }
        try expectTextEffects(inks)
    }

    @Test(.enabled(if: directory != nil))
    func fixedTimeIsByteIdentical() async throws {
        let first = try rendered(ShaderFieldView(time: 1.5))
        let second = try rendered(ShaderFieldView(time: 1.5))
        let later = try rendered(ShaderFieldView(time: 2.5))
        try write(first, "field-imagerenderer")
        let sameRenderer = first.cgImage?.dataProvider?.data == second.cgImage?.dataProvider?.data
        let differs = first.cgImage?.dataProvider?.data != later.cgImage?.dataProvider?.data
        record("Q2 ImageRenderer field \(first.pixelsWide)x\(first.pixelsHigh) identical=\(sameRenderer) changesWithTime=\(differs) distinctColors=\(distinctColors(first))")
        #expect(differs)
        #expect(distinctColors(first) > 100)

        var native: [Data] = []
        for time in [1.5, 1.5, 2.5] {
            let hosted = try await host(ShaderFieldView(time: time), size: ShaderSpike.size, controller: false)
            defer { hosted.window.close() }
            let screen = try #require(windowServerImage(hosted.window))
            let again = try #require(windowServerImage(hosted.window))
            #expect(screen.tiffRepresentation == again.tiffRepresentation, "two captures of one window must match")
            if native.isEmpty { try write(screen, "field-native-windowserver") }
            native.append(try #require(screen.tiffRepresentation))
        }
        record("Q2 native window server field identical=\(native[0] == native[1]) changesWithTime=\(native[0] != native[2])")
        #expect(native[0] == native[1])
        #expect(native[0] != native[2])
    }

    @Test(.enabled(if: directory != nil))
    func imageRendererRepeatability() throws {
        func bytes(_ view: some View) throws -> [UInt8] {
            let data = try #require(try rendered(view).cgImage?.dataProvider?.data) as Data
            return [UInt8](data)
        }
        func survey(_ name: String, _ view: some View) throws -> Int {
            let first = try bytes(view)
            var distinct = Set([first]), worstCount = 0, worstDelta = 0
            for _ in 0..<19 {
                let next = try bytes(view)
                distinct.insert(next)
                var count = 0, delta = 0
                for index in first.indices where first[index] != next[index] {
                    count += 1
                    delta = max(delta, abs(Int(first[index]) - Int(next[index])))
                }
                worstCount = max(worstCount, count)
                worstDelta = max(worstDelta, delta)
            }
            record("Q2 repeatability \(name): 20 renders, distinct=\(distinct.count) worstDifferingBytes=\(worstCount)/\(first.count) maxDelta=\(worstDelta)")
            return distinct.count
        }
        let field = ShaderLibrary.field(.float2(ShaderSpike.size), .float(1.5), .floatArray(ShaderSpike.sources(32)), .floatArray(ShaderSpike.rects(14)))
        record("Q2 default dithersColor=\(field.dithersColor) colors default=\(distinctColors(try rendered(ShaderFieldBackground(time: 1.5)))) dithered=\(distinctColors(try rendered(ShaderFieldBackground(time: 1.5, dithers: true)))) undithered=\(distinctColors(try rendered(ShaderFieldBackground(time: 1.5, dithers: false))))")
        _ = try survey("field+text default", ShaderFieldView(time: 1.5))
        _ = try survey("field dithered", ShaderFieldBackground(time: 1.5, dithers: true))
        let plain = try survey("field undithered", ShaderFieldBackground(time: 1.5, dithers: false))
        _ = try survey("probe default", ShaderProbeView())
        _ = try survey("rows only, no shader", ShaderRows().background(.black))
        #expect(plain == 1, "a fixed time without dithering must be byte-identical")
    }

    /// Run alone so this is the process's first use of the field shader: `-only-testing:ThermalsTests/ShaderSpikeTests/firstRenderMatchesLater()`.
    @Test(.enabled(if: directory != nil))
    func firstRenderMatchesLater() async throws {
        let precompiles = ProcessInfo.processInfo.environment["SHADER_SPIKE_PRECOMPILE"] == "1"
        if precompiles, #available(macOS 15, *) {
            try await ShaderLibrary.field(.float2(ShaderSpike.size), .float(1.5), .floatArray(ShaderSpike.sources(32)), .floatArray(ShaderSpike.rects(14)))
                .compile(as: .colorEffect)
        }
        let variant = ProcessInfo.processInfo.environment["SHADER_SPIKE_VARIANT"] ?? "both"
        let delay = Double(ProcessInfo.processInfo.environment["SHADER_SPIKE_DELAY"] ?? "") ?? 3
        let monitor = PreviewMonitors.hot()
        func render() throws -> NSBitmapImageRep {
            switch variant {
            case "field": try rendered(ShaderFieldBackground(time: 1.5))
            case "rows": try rendered(ShaderRows().background(.black))
            case "probe": try rendered(ShaderProbeView(count: 128, size: ShaderSpike.size))
            case "popover": try rendered(PopoverView(monitor: monitor, pinnedBoard: .heat, pinnedUnit: .celsius, previewHeight: 736).environment(\.snapshotRendering, true))
            case "gradient": try rendered(ZStack { LinearGradient(colors: [.orange, .blue], startPoint: .top, endPoint: .bottom); ShaderRows() }
                .frame(width: ShaderSpike.size.width, height: ShaderSpike.size.height))
            case "gradient+tinyshader": try rendered(ZStack(alignment: .bottomTrailing) {
                LinearGradient(colors: [.orange, .blue], startPoint: .top, endPoint: .bottom)
                ShaderRows()
                ShaderProbeView(count: 4, size: CGSize(width: 2, height: 2))
            }.frame(width: ShaderSpike.size.width, height: ShaderSpike.size.height))
            default: try rendered(ShaderFieldView(time: 1.5))
            }
        }
        let began = DispatchTime.now().uptimeNanoseconds
        let first = try render()
        var previous = first, changes: [String] = [], count = 1
        while Double(DispatchTime.now().uptimeNanoseconds - began) / 1e9 < delay {
            try await Task.sleep(for: .milliseconds(40))
            let next = try render()
            count += 1
            if next.cgImage?.dataProvider?.data != previous.cgImage?.dataProvider?.data {
                var differing: [String] = []
                var total = 0, delta = 0
                for y in 0..<next.pixelsHigh {
                    for x in 0..<next.pixelsWide {
                        let a = pixel(previous, x, y), b = pixel(next, x, y)
                        guard a != b else { continue }
                        total += 1
                        delta = max(delta, zip(a, b).map { abs($0 - $1) }.max() ?? 0)
                        if differing.count < 4 { differing.append("(\(x),\(y)) \(a)->\(b)") }
                    }
                }
                changes.append(String(format: "render %d at %.2fs: %d pixels maxDelta=%d e.g. %@", count, Double(DispatchTime.now().uptimeNanoseconds - began) / 1e9, total, delta, differing.joined(separator: " ")))
                try write(previous, "first-use-\(variant)-before-\(getpid())")
                try write(next, "first-use-\(variant)-after-\(getpid())")
            }
            previous = next
        }
        record("Q2 first use variant=\(variant) window=\(delay)s precompiled=\(precompiles) renders=\(count) colors=\(distinctColors(first)) changes=\(changes.isEmpty ? "none" : changes.joined(separator: " | "))")
    }

    @Test(.enabled(if: directory != nil))
    func largeUniformArraysArrive() throws {
        for count in [128, 1024, 4096, 16384] {
            let bitmap = try rendered(ShaderProbeView(count: count))
            let low = pixel(bitmap, 64, 32), high = pixel(bitmap, 192, 96), last = pixel(bitmap, 255, 64)
            record("Limits floatArray count=\(count) (64,32)=\(low) (192,96)=\(high) lastColumn=\(last)")
            #expect(low[2] - high[2] > 60 && last[2] < 4, "all \(count) floats must reach the shader")
        }
    }

    /// The alternative host: an AppKit view (as an MTKView would be) inside the SwiftUI tree.
    @Test(.enabled(if: directory != nil))
    func imageRendererOmitsAppKitViews() throws {
        struct RedLayerView: NSViewRepresentable {
            func makeNSView(context: Context) -> NSView {
                let view = NSView()
                view.wantsLayer = true
                view.layer?.backgroundColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
                return view
            }
            func updateNSView(_ view: NSView, context: Context) {}
        }
        let bitmap = try rendered(RedLayerView().frame(width: 64, height: 64).background(.black))
        try write(bitmap, "appkit-view-imagerenderer")
        let center = pixel(bitmap, 64, 64)
        record("Recommendation ImageRenderer NSViewRepresentable red layer center=\(center)")
        #expect(center[0] < 250 || center[1] > 5, "an AppKit-backed view is expected to be missing from ImageRenderer output")
    }

    // MARK: Question 4, cost

    @Test(.enabled(if: directory != nil && measuresCost), .timeLimit(.minutes(5)))
    func animatedCost() async throws {
        let counter = ShaderSpikeCounter()
        let start = Date.now
        func view(_ framesPerSecond: Double, paused: Bool = false, _ content: AnimatedShaderFieldView.Content = .fieldAndText) -> AnimatedShaderFieldView {
            AnimatedShaderFieldView(framesPerSecond: framesPerSecond, paused: paused, counter: counter, start: start, content: content)
        }
        let host = NSHostingView(rootView: view(30, paused: true))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 40, y: 80), size: ShaderSpike.size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.level = .floating
        window.orderFrontRegardless()
        defer { window.close() }
        let cover = NSWindow(contentRect: window.frame.insetBy(dx: -4, dy: -4), styleMask: .borderless, backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.backgroundColor = .black
        cover.isOpaque = true
        cover.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        defer { cover.close() }

        let screen = try #require(window.screen ?? NSScreen.main)
        record("Q4 setup screenHz=\(screen.maximumFramesPerSecond) scale=\(screen.backingScaleFactor) reduceMotion=\(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled) thermal=\(ProcessInfo.processInfo.thermalState.rawValue) pixels=\(Int(ShaderSpike.size.width * screen.backingScaleFactor))x\(Int(ShaderSpike.size.height * screen.backingScaleFactor)) load=\(Self.run("/usr/sbin/sysctl", ["-n", "vm.loadavg"]) ?? "n/a")")
        let power = GPUPowerReader()
        let windowServer = Self.windowServerPID()
        let pid = getpid()
        try await Task.sleep(for: .seconds(2))

        func measure(_ name: String, seconds: Double, settle: Double = 1.5, _ rootView: AnimatedShaderFieldView) async throws {
            host.rootView = rootView
            try await Task.sleep(for: .seconds(settle))
            let serverBefore = windowServer.flatMap(Self.cpuSeconds)
            let gpuBefore = Self.gpuSeconds()
            let powerBefore = power?.sample()
            let energyBefore = Self.energyNanojoules()
            let ticksBefore = counter.ticks
            let cpuBefore = Self.processCPUSeconds()
            let wallBefore = DispatchTime.now().uptimeNanoseconds
            try await Task.sleep(for: .seconds(seconds))
            let wall = Double(DispatchTime.now().uptimeNanoseconds - wallBefore) / 1e9
            let cpu = Self.processCPUSeconds() - cpuBefore
            let ticks = counter.ticks - ticksBefore
            let energy = Self.energyNanojoules() - energyBefore
            let powerAfter = power?.sample()
            let gpuAfter = Self.gpuSeconds()
            let serverAfter = windowServer.flatMap(Self.cpuSeconds)
            let watts = powerBefore.flatMap { before in powerAfter.flatMap { GPUPower.watts(from: before, to: $0) } }
            let server = serverBefore.flatMap { before in serverAfter.map { ($0 - before) / wall * 100 } }
            func gpu(_ id: Int32?) -> String {
                guard let id, let before = gpuBefore[id], let after = gpuAfter[id] else { return "n/a" }
                return String(format: "%.2f%%", (after - before) / wall * 100)
            }
            record(String(format: "Q4 %@ wall=%.2fs ticks=%d (%.1f/s) processCPU=%.2f%% processGPUTime=%@ processCPUEnergy=%.1fmW windowServerCPU=%@ windowServerGPUTime=%@ systemGPUPower=%@ visible=%@",
                          name, wall, ticks, Double(ticks) / wall, cpu / wall * 100, gpu(pid), Double(energy) / 1e6 / wall,
                          server.map { String(format: "%.1f%%", $0) } ?? "n/a", gpu(windowServer), watts.map { String(format: "%.3fW", $0) } ?? "n/a",
                          String(window.occlusionState.contains(.visible))))
        }

        try await measure("paused", seconds: 12, view(30, paused: true))
        try await measure("30fps-field+text", seconds: 12, view(30))
        let early = try #require(windowServerImage(window))
        try await Task.sleep(for: .milliseconds(300))
        let late = try #require(windowServerImage(window))
        try write(late, "field-animated-frame")
        record("Q4 animated frames differ=\(early.tiffRepresentation != late.tiffRepresentation)")
        try await measure("60fps-field+text", seconds: 12, view(60))
        try await measure("30fps-field-static-text", seconds: 12, view(30, .fieldBehindStaticText))
        try await measure("60fps-field-static-text", seconds: 12, view(60, .fieldBehindStaticText))
        try await measure("30fps-plain-fill-control", seconds: 12, view(30, .plainFillBehindStaticText))
        try await measure("60fps-plain-fill-control", seconds: 12, view(60, .plainFillBehindStaticText))
        try await measure("120fps-request-field+text", seconds: 6, view(120))
        try await measure("paused-after-running", seconds: 10, settle: 4, view(30, paused: true))
        cover.orderFrontRegardless()
        try await measure("30fps-covered-by-opaque-window", seconds: 6, view(30))
        cover.orderOut(nil)
        window.orderOut(nil)
        try await measure("30fps-ordered-out", seconds: 6, view(30))
        window.orderFrontRegardless()
        try await measure("30fps-reshown", seconds: 4, view(30))
    }

    // MARK: Helpers

    private func expectTextEffects(_ inks: [String: (red: Int, blue: Int, left: Int)]) throws {
        let plain = try #require(inks["none"]), layer = try #require(inks["layer"]), distortion = try #require(inks["distortion"])
        #expect(plain.red > 200 && plain.blue == 0)
        #expect(layer.blue > 200 && layer.red == 0, "the layer effect must turn red ink blue")
        #expect(distortion.red > 200 && distortion.left - plain.left >= 20, "the distortion must move ink right by 12 points")
    }

    private func rendered(_ view: some View) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    private func host(_ view: some View, size: CGSize, controller: Bool) async throws -> (window: NSWindow, view: NSView) {
        let window: NSWindow
        let hosted: NSView
        if controller {
            let hosting = NSHostingController(rootView: view)
            hosting.sizingOptions = [.minSize, .maxSize, .preferredContentSize]
            window = NSWindow(contentViewController: hosting)
            window.styleMask = .borderless
            window.setContentSize(size)
            hosted = hosting.view
        } else {
            let hosting = NSHostingView(rootView: view)
            window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 40, y: 80), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = hosting
            hosted = hosting
        }
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(400))
        return (window, hosted)
    }

    private func cache(_ view: NSView) throws -> NSBitmapImageRep {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    /// The composited window as the window server holds it, redrawn as sRGB RGBA. The Swift overlay marks the call unavailable, so resolve it at runtime.
    private func windowServerImage(_ window: NSWindow) -> NSBitmapImageRep? {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        guard let image = create(.null, 1 << 3, UInt32(window.windowNumber), 1 | 1 << 3)?.takeRetainedValue(),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage().map(NSBitmapImageRep.init(cgImage:))
    }

    private func pixel(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Int] {
        var samples = [UInt](repeating: 0, count: bitmap.samplesPerPixel)
        bitmap.getPixel(&samples, atX: x, y: y)
        return samples.map { Int($0) }
    }

    private func ink(_ bitmap: NSBitmapImageRep) -> (red: Int, blue: Int, left: Int) {
        var red = 0, blue = 0, left = bitmap.pixelsWide
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let p = pixel(bitmap, x, y)
                if p[0] > 200 && p[2] < 50 { red += 1; left = min(left, x) }
                if p[2] > 200 && p[0] < 50 { blue += 1; left = min(left, x) }
            }
        }
        return (red, blue, left)
    }

    private func distinctColors(_ bitmap: NSBitmapImageRep) -> Int {
        var seen = Set<Int>()
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                let p = pixel(bitmap, x, y)
                seen.insert(p[0] << 16 | p[1] << 8 | p[2])
            }
        }
        return seen.count
    }

    private func write(_ bitmap: NSBitmapImageRep, _ name: String) throws {
        let directory = URL(fileURLWithPath: try #require(Self.directory))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(name).png"))
    }

    private func record(_ line: String) {
        print("SPIKE \(line)")
        guard let directory = Self.directory else { return }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("results.txt")
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (existing + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private static func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    private static func energyNanojoules() -> Int64 {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        return status == 0 ? Int64(clamping: info.ri_energy_nj) : 0
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Seconds of GPU time per process from the accelerator's user clients, the figure Activity Monitor's GPU column uses.
    private static func gpuSeconds() -> [Int32: Double] {
        guard let text = run("/usr/sbin/ioreg", ["-r", "-w0", "-c", "AGXDeviceUserClient"]) else { return [:] }
        var totals: [Int32: Double] = [:]
        for block in text.components(separatedBy: "+-o AGXDeviceUserClient") {
            guard let creator = block.firstMatch(of: /"IOUserClientCreator" = "pid (\d+),/), let pid = Int32(creator.1) else { continue }
            for usage in block.matches(of: /"accumulatedGPUTime"=(\d+)/) {
                totals[pid, default: 0] += (Double(usage.1) ?? 0) / 1e9
            }
        }
        return totals
    }

    private static func windowServerPID() -> Int32? {
        guard let first = run("/usr/bin/pgrep", ["-x", "WindowServer"])?.split(separator: "\n").first else { return nil }
        return Int32(String(first))
    }

    private static func cpuSeconds(_ pid: Int32) -> Double? {
        guard let text = run("/bin/ps", ["-o", "time=", "-p", String(pid)]) else { return nil }
        let parts = text.split(separator: ":").compactMap { Double($0) }
        return parts.isEmpty ? nil : parts.reduce(0) { $0 * 60 + $1 }
    }
}
