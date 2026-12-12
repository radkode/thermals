import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Thermals

/// Writes popover renders for design review. Opt in: `TEST_RUNNER_SNAPSHOT_DIR=<dir> xcodebuild ... test`.
@MainActor @Suite(.serialized)
struct PopoverSnapshotTests {
    nonisolated static let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"]
    /// HEAT with everything open, the tallest content there is.
    private static let everything: Set<HeatSection> = [.sensors, .episodes, .receipt]

    @Test func panelRejectsExcessHeightProposals() async throws {
        for board in BoardKind.allCases {
            for settings in [false, true] {
                let view = PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: board, previewSettings: settings, previewHeight: 736)
                    .environment(\.snapshotRendering, true)
                let renderer = ImageRenderer(content: view)
                try await UpdraftTests.settle { _ = try #require(renderer.cgImage) }
                let natural = try #require(renderer.cgImage)
                renderer.proposedSize = ProposedViewSize(width: 400, height: 1200)
                let expanded = try #require(renderer.cgImage)
                #expect(expanded.height == natural.height, "Host proposals must not stretch \(board), settings \(settings)")
                #expect(expanded.dataProvider?.data == natural.dataProvider?.data)
            }
        }
        let overflow = PopoverView(monitor: PreviewMonitors.largeMachine(), pinnedBoard: .cpu, previewHeight: 520)
            .environment(\.snapshotRendering, true)
        let renderer = ImageRenderer(content: overflow)
        renderer.proposedSize = ProposedViewSize(width: 400, height: 1200)
        #expect(try #require(renderer.cgImage).height == 520)
    }

    @Test func ordinaryBoardsFitWithoutOverflow() async throws {
        for board in BoardKind.allCases {
            let monitor = PreviewMonitors.hot()
            let natural = try await render(monitor, board: board, height: 2000)
            let laptop = try await render(monitor, board: board, height: 736)
            #expect(natural.height < 736, "\(board) must fit on an 800-point desktop after screen margins")
            #expect(laptop.height == natural.height, "\(board) must keep its complete natural layout")
            #expect(laptop.dataProvider?.data == natural.dataProvider?.data)
        }
    }

    @Test func overflowUsesOnlyTheAvailableHeight() async throws {
        let natural = try await render(PreviewMonitors.burning(), board: .heat, height: 2000, open: Self.everything)
        let bounded = try await render(PreviewMonitors.burning(), board: .heat, height: 736, open: Self.everything)
        #expect(natural.height > 736)
        #expect(bounded.height == 736)
        let compact = try await render(PreviewMonitors.largeMachine(), board: .cpu, height: 520)
        #expect(compact.height == 520)
    }

    @Test func tenAppRowsFitOnANineHundredPointDesktop() async throws {
        let source = PreviewMonitors.hot()
        let monitor = Monitor(sensors: source.sensors, cpuLoad: source.cpuLoad, thermalState: source.thermalState,
                              history: source.history, memory: source.memory, memoryHistory: source.memoryHistory,
                              appMemory: source.appMemory + (7...10).map { AppMemory(name: "App \($0)", bytes: 100_000_000) })
        let natural = try await render(monitor, board: .ram, height: 2000)
        let bounded = try await render(monitor, board: .ram, height: 836)
        #expect(natural.height < 836)
        #expect(bounded.dataProvider?.data == natural.dataProvider?.data)
    }

    @Test func nativeHostingResizesAndOnlyScrollsOverflow() async throws {
        let host = NSHostingView(rootView: PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: .heat))
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        let pair = PreviewMonitors.sessionReceipt(comparison: true)
        let history = PreviewMonitors.sessionReceipt(history: true)
        let cases: [(monitor: Monitor, board: BoardKind, open: Set<HeatSection>, height: CGFloat, needsScroll: Bool)] = [
            (pair, .heat, [], 736, false),
            (pair, .heat, [.comparison], 736, true),
            (history, .heat, [], 736, false),
            (history, .heat, [.receipt], 736, true),
            (PreviewMonitors.burning(), .heat, Self.everything, 736, true),
            (pair, .heat, [.comparison], 736, true),
            (PreviewMonitors.hot(), .heat, [], 736, false),
            (PreviewMonitors.hot(), .cpu, [], 736, false),
            (PreviewMonitors.largeMachine(), .cpu, [], 736, false),
            (PreviewMonitors.hot(), .ram, [], 736, false),
            (PreviewMonitors.largeMachine(), .cpu, [], 520, true),
        ]
        for (monitor, board, open, height, needsScroll) in cases {
            host.rootView = PopoverView(monitor: monitor, pinnedBoard: board, previewOpen: open, previewHeight: height)
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            #expect(host.frame.height <= height)
            if !needsScroll { #expect(host.fittingSize.height < height) }
            let scrolls = scrollViews(in: host).filter { !$0.isHiddenOrHasHiddenAncestor }
            #expect(!scrolls.isEmpty == needsScroll, "\(board) at \(height) points")
            if needsScroll {
                let scroll = try #require(scrolls.first)
                let document = try #require(scroll.documentView)
                #expect(document.frame.height > scroll.contentView.bounds.height)
                if open.contains(.comparison) || open == [.receipt] {
                    #expect(abs(scroll.documentVisibleRect.maxY - document.bounds.maxY) <= 1,
                            "Opening history or comparison should bring the results into view")
                    document.scroll(NSPoint(x: 0, y: 80))
                    let position = scroll.documentVisibleRect.minY
                    #expect(abs(position - 80) <= 1)
                    host.rootView = PopoverView(monitor: monitor, pinnedBoard: board, previewOpen: open,
                                                previewHeight: height, previewDate: PreviewMonitors.referenceDate.addingTimeInterval(1))
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(100))
                    #expect(abs(scroll.documentVisibleRect.minY - position) <= 1, "The clock must not pull the reader back down")
                }
            }
        }
        host.rootView = PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: .heat, previewSettings: true, previewHeight: 736)
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        #expect(host.fittingSize.height < 520, "Settings must relinquish the preceding overflow height")
        #expect(scrollViews(in: host).filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
    }

    @Test func nativeWindowShrinksWithoutManualSizing() async throws {
        let controller = NSHostingController(rootView: PopoverView(monitor: PreviewMonitors.burning(), pinnedBoard: .heat, previewOpen: Self.everything, previewHeight: 736))
        controller.sizingOptions = [.minSize, .maxSize, .preferredContentSize]
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 400, height: 1200))
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(controller.view.frame.height == 736)
        for board in BoardKind.allCases {
            controller.rootView = PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: board, previewHeight: 736)
            try await Task.sleep(for: .milliseconds(100))
            #expect(controller.view.frame.height < 736, "\(board) must release the previous overflow height")
            #expect(scrollViews(in: controller.view).filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        }
        controller.rootView = PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: .heat, previewSettings: true, previewHeight: 736)
        try await Task.sleep(for: .milliseconds(100))
        #expect(controller.view.frame.height < 520, "Settings must shrink through native sizing constraints")
    }

    @Test(arguments: [false, true]) func historyCanBeInspectedWithArrowKeys(hour: Bool) async throws {
        let end = PreviewMonitors.referenceDate
        let readings = [TimedValue(date: end.addingTimeInterval(hour ? -3_500 : -6), value: 70, source: .die),
                        TimedValue(date: end, value: 66, source: .pmuFallback)]
        var selected: Double?
        let history = UpdraftHistory(values: readings, state: .available(end), name: "Temperature", ramp: Updraft.heat,
                                     position: { HeatLevel(celsius: $0).position }, span: 22, range: { _ in "66 to 70°C" },
                                     sample: { selected = $0; return Format.temperature($0, unit: .celsius) },
                                     hour: hour ? .constant(true) : nil)
            .frame(width: 344).environment(\.readingDate, end)
        let controller = NSHostingController(rootView: history)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(100))
        window.selectNextKeyView(nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(selected == nil)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: right,
            charactersIgnoringModifiers: right, isARepeat: false, keyCode: 124))
        for reading in readings {
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(100))
            #expect(selected == reading.value)
        }
    }

    @Test func workloadCanBeNamedFromTheLatestReceipt() async throws {
        let monitor = PreviewMonitors.sessionReceipt()
        let controller = NSHostingController(rootView: PopoverView(monitor: monitor, pinnedBoard: .heat,
                                                                   previewOpen: [.receipt], previewHeight: 1200))
        try await editWorkload("4 jobs", in: controller)
        #expect(monitor.sessions.last?.workload == "4 jobs")
    }

    @Test func editingAnEarlierReceiptLeavesTheLatestAlone() async throws {
        let monitor = PreviewMonitors.sessionReceipt(history: true)
        let latest = try #require(monitor.sessions.last)
        let earlier = try #require(monitor.sessions.history.first { $0.workload == nil })
        let controller = NSHostingController(rootView: UpdraftSessionHistory(monitor: monitor, page: .constant(.receipt(earlier.id)))
            .frame(width: 344))
        try await editWorkload("Older run", in: controller)
        #expect(monitor.sessions.history.first { $0.id == earlier.id }?.workload == "Older run")
        #expect(monitor.sessions.last == latest)
    }

    private func editWorkload(_ name: String, in controller: NSViewController) async throws {
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(100))

        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        let input = try #require(field(in: controller.view))
        #expect(window.makeFirstResponder(input))
        let editor = try #require(input.currentEditor() as? NSTextView)
        editor.insertText(name, replacementRange: editor.selectedRange())
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(100))
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func render(_ monitor: Monitor, board: BoardKind, height: CGFloat, open: Set<HeatSection> = []) async throws -> CGImage {
        let view = PopoverView(monitor: monitor, pinnedBoard: board, pinnedUnit: .celsius, previewOpen: open, previewHeight: height)
            .environment(\.snapshotRendering, true)
        let renderer = ImageRenderer(content: view)
        try await UpdraftTests.settle { _ = try #require(renderer.cgImage) }
        return try #require(renderer.cgImage)
    }

    /// The content is 360 points wide; persistent scrollbars take 16 of them.
    @Test func boardsFitWithPersistentScrollbars() throws {
        let history = PreviewMonitors.sessionReceipt(history: true)
        let earlier = try #require(history.sessions.history.last)
        history.labelSession(id: earlier.id, String(repeating: "Wide workload ", count: 5))
        let boards: [(String, AnyView)] = [
            ("session-history", AnyView(UpdraftSessionHistory(monitor: history, page: .constant(.list)))),
            ("older-receipt", AnyView(UpdraftSessionHistory(monitor: history, page: .constant(.receipt(earlier.id))))),
            ("older-comparison", AnyView(UpdraftSessionHistory(monitor: history, page: .constant(.comparison(earlier.id))))),
            ("heat", AnyView(UpdraftHeatBoard(monitor: PreviewMonitors.burning(), open: .constant(Self.everything)))),
            ("heat-hour", AnyView(UpdraftHeatBoard(monitor: PreviewMonitors.recordedHeat(), open: .constant([.episodes]), hour: .constant(true)))),
            ("session-comparison", AnyView(UpdraftHeatBoard(monitor: PreviewMonitors.sessionReceipt(comparison: true), open: .constant([.comparison])))),
            ("heat-long-names", AnyView(UpdraftHeatBoard(monitor: PreviewMonitors.largeMachine(), open: .constant([.sensors])))),
            ("cpu", AnyView(UpdraftCPUBoard(monitor: PreviewMonitors.building(performance: 12, efficiency: 6)))),
            ("ram", AnyView(UpdraftRAMBoard(monitor: PreviewMonitors.tank()))),
        ]
        for (name, board) in boards {
            let renderer = ImageRenderer(content: board.environment(\.readingDate, PreviewMonitors.referenceDate)
                .environment(\.snapshotRendering, true).background(Updraft.ground.color))
            renderer.proposedSize = ProposedViewSize(width: 344, height: nil)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            #expect(image.width <= 688, "\(name) must fit after reserving 16 points for a persistent scrollbar")
            if let directory = Self.directory {
                let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("narrow-\(name).png"))
            }
        }
    }

    @Test(.enabled(if: directory != nil))
    func renderStates() throws {
        let now = PreviewMonitors.referenceDate
        let pmu = Monitor(sensors: [SensorReading(id: 1, name: "PMU tdev1", celsius: 73)], cpuLoad: 0.4,
                          thermalState: .nominal, history: [], systemPower: 22, sampledAt: now)
        let states: [(String, Monitor, BoardKind)] = [
            ("cool", PreviewMonitors.cool(), .heat),
            ("hot", PreviewMonitors.hot(), .heat),
            ("recorded-heat", PreviewMonitors.recordedHeat(), .heat),
            ("heat-hour", PreviewMonitors.recordedHeat(), .heat),
            ("cooldown", PreviewMonitors.recordedHeat(), .heat),
            ("cooldown-armed-fahrenheit", PreviewMonitors.recordedHeat(armed: true), .heat),
            ("cooldown-denied", PreviewMonitors.recordedHeat(), .heat),
            ("burning", PreviewMonitors.burning(), .heat),
            ("sections-open", PreviewMonitors.burning(), .heat),
            ("session-receipt", PreviewMonitors.sessionReceipt(), .heat),
            ("session-history", PreviewMonitors.sessionReceipt(history: true), .heat),
            ("compare-sessions", PreviewMonitors.sessionReceipt(comparison: true), .heat),
            ("session-recording", PreviewMonitors.sessionReceipt(recording: true), .heat),
            ("no-sensors", PreviewMonitors.noSensors(), .heat),
            ("pmu-temperature", pmu, .heat),
            ("pmu-companion", pmu, .cpu),
            ("cpu-cool", PreviewMonitors.cool(), .cpu),
            ("cpu-hot", PreviewMonitors.hot(), .cpu),
            ("ram-cool", PreviewMonitors.cool(), .ram),
            ("ram-hot", PreviewMonitors.hot(), .ram),
            ("ram-unavailable", PreviewMonitors.noSensors(), .ram),
            ("hot-fahrenheit", PreviewMonitors.hot(), .heat),
            ("update-available", PreviewMonitors.cool(), .heat),
            ("login-error", PreviewMonitors.cool(), .heat),
            ("settings", PreviewMonitors.cool(), .heat),
            ("settings-fahrenheit", PreviewMonitors.cool(), .heat),
            ("settings-denied", PreviewMonitors.cool(), .heat),
            ("settings-permission-needed", PreviewMonitors.cool(), .heat),
            ("settings-off", PreviewMonitors.cool(), .heat),
            ("settings-denied-off", PreviewMonitors.cool(), .heat),
            ("settings-permission-needed-off", PreviewMonitors.cool(), .heat),
            ("login-pending", PreviewMonitors.cool(), .heat),
            ("compact", PreviewMonitors.cool(), .heat),
            ("large-cores", PreviewMonitors.largeMachine(), .cpu),
            ("long-names", PreviewMonitors.largeMachine(), .heat),
            ("stale", PreviewMonitors.stale(), .heat),
            ("cpu-unavailable", PreviewMonitors.noSensors(), .cpu),
            ("cpu-initial", PreviewMonitors.initialCPU(), .cpu),
            ("cpu-empty", PreviewMonitors.emptyProcesses(), .cpu),
            ("low-temperature-critical", PreviewMonitors.lowTemperatureCritical(), .heat),
            ("no-temperature-critical", PreviewMonitors.missingTemperatureCritical(), .heat),
            ("ram-high-normal", PreviewMonitors.lowTemperatureCritical(), .ram),
        ]
        for (name, monitor, board) in states {
            let unit: TemperatureUnit = name.hasSuffix("fahrenheit") ? .fahrenheit : .celsius
            let open: Set<HeatSection> = switch name {
            case "sections-open": Self.everything
            case "cooldown", "cooldown-armed-fahrenheit", "cooldown-denied": [.episodes]
            case "compare-sessions": [.comparison]
            case "session-history": [.receipt]
            default: []
            }
            let height: CGFloat = name == "compact" ? 520 : open.isEmpty ? 768 : 2000
            let view = PopoverView(
                monitor: monitor, updater: name.hasPrefix("update") ? Updater(previewing: "0.3.3") : nil,
                pinnedBoard: board, pinnedUnit: unit, previewLoginError: name == "login-error",
                previewSettings: name.hasPrefix("settings") || name.hasPrefix("login"),
                previewLoginPending: name == "login-pending",
                previewNotification: name.hasPrefix("settings-denied") || name == "cooldown-denied" ? .denied : name.hasPrefix("settings-permission-needed") ? .notRequested : .allowed,
                previewAlerts: name.hasSuffix("-off") ? .off : .on,
                previewOpen: open,
                previewHeight: height,
                showsHour: name == "heat-hour" || name.hasPrefix("cooldown")
            ).environment(\.snapshotRendering, true)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            #expect(image.width == 800)
            #expect(image.height <= Int(height * 2))
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: Self.directory!).appendingPathComponent("popover-\(name).png"))
        }
    }
}
