import SwiftUI

/// Three minutes of readings in a unit square: x by time, y up within a window that follows the readings.
struct HistoryTrace: Equatable {
    struct Point: Equatable {
        let x, y: Double
        let reading: TimedValue
    }

    enum Inspection {
        case pointer(x: CGFloat, width: CGFloat)
        case sample(Date)
    }

    /// Points split wherever readings are missing.
    let runs: [[Point]]
    let readings: ClosedRange<Double>
    let window: ClosedRange<Double>
    let direction: String

    /// `span` is the least range the window covers, so sensor jitter stays small. Nil until there are two readings.
    init?(_ values: [TimedValue], end: Date, span: Double, gap: TimeInterval) {
        let recent = values.filter { (0...Monitor.historyWindow).contains(end.timeIntervalSince($0.date)) }
        guard recent.count > 1, let low = recent.map(\.value).min(), let high = recent.map(\.value).max() else { return nil }
        let bottom: Double = min(low - span * 0.27, high - span)
        let top: Double = high + span * 0.18
        var runs: [[Point]] = []
        var previous: TimedValue?
        for reading in recent {
            let x: Double = 1 - end.timeIntervalSince(reading.date) / Monitor.historyWindow
            let y: Double = (reading.value - bottom) / (top - bottom)
            let point = Point(x: x, y: y, reading: reading)
            if let previous, reading.segment == previous.segment, reading.source == previous.source,
               reading.date.timeIntervalSince(previous.date) <= gap {
                runs[runs.count - 1].append(point)
            } else { runs.append([point]) }
            previous = reading
        }
        self.runs = runs
        readings = low...high
        window = bottom...top
        direction = recent.allSatisfy { $0.source == recent[0].source } ? Self.direction(recent) : "Temperature source changed"
    }

    /// New readings move under a stationary pointer. Keyboard selection follows the original sample.
    func point(at inspection: Inspection) -> Point? {
        switch inspection {
        case let .sample(date):
            return runs.joined().first { $0.reading.date == date }
        case let .pointer(x, width):
            guard width > 0 else { return nil }
            let position = x / width, radius = 3 / width
            return runs.lazy.filter { position >= $0[0].x - radius && position <= $0[$0.count - 1].x + radius }
                .joined().min { abs($0.x - position) < abs($1.x - position) }
        }
    }

    func step(from date: Date?, forward: Bool) -> Point? {
        let points = runs.joined()
        guard let date else { return forward ? points.first : points.last }
        if forward { return points.first { $0.reading.date > date } ?? points.last }
        return points.last { $0.reading.date < date } ?? points.first
    }

    /// Which way the readings went, as VoiceOver says it.
    static func direction(_ readings: [TimedValue]) -> String {
        guard let first = readings.first, let last = readings.last, readings.count > 1 else { return "Not enough readings for a trend" }
        let change = last.value - first.value
        if abs(change) < 1 { return "Steady across the sampled period" }
        return change > 0 ? "Rising across the sampled period" : "Falling across the sampled period"
    }
}

/// A reading's last three minutes, drawn in its board's ramp. A notice takes the chart's place when there is no reading.
struct UpdraftHistory: View {
    let values: [TimedValue]
    let state: ReadingState
    let name: String
    /// What Retry reads again, when that is not `name`.
    var source: String?
    let ramp: Updraft.Ramp
    /// Where a value sits on `ramp`.
    let position: (Double) -> Double
    let span: Double
    let range: (ClosedRange<Double>) -> String
    let sample: (Double) -> String
    var notice: String?
    var retry: (() async -> Void)?

    @Environment(\.readingDate) private var now
    @Environment(\.sampleInterval) private var interval
    @State private var inspected: HistoryTrace.Inspection?

    static let height: CGFloat = 58

    var body: some View {
        if notice == nil, let trace {
            let point = inspected.flatMap(trace.point)
            VStack(spacing: 5) {
                chart(trace, selected: point)
                HStack {
                    Text("3 min ago").ink(.secondary).calm(.historyStart)
                    Spacer()
                    Text("Now").ink(.secondary).calm(.historyEnd)
                }
                .overlay {
                    HStack(spacing: 5) {
                        if let point {
                            Text(point.reading.date, format: .dateTime.hour().minute().second()).ink(.secondary)
                            Text(value(point)).fontWeight(.semibold).ink(.primary)
                        } else {
                            Text("Range").ink(.secondary)
                            Text(range(trace.readings)).fontWeight(.semibold).ink(.primary)
                        }
                    }
                    .calm(.historyRange)
                }
                .font(Updraft.font(.label))
                .textEdge()
                .frame(height: 13)
                .accessibilityHidden(true)
            }
        } else {
            empty
        }
    }

    private func value(_ point: HistoryTrace.Point) -> String {
        let source = point.reading.source.map { "\($0.title) " } ?? ""
        return source + sample(point.reading.value)
    }

    /// A live chart ends at its newest reading; a stale one ends now, so the missing time shows.
    private var trace: HistoryTrace? {
        let stale = state.isStale(at: now, interval: interval)
        let end = stale ? now : values.last(where: { $0.date <= now })?.date ?? now
        return HistoryTrace(values, end: end, span: span, gap: max(15, interval * 2))
    }

    private func chart(_ trace: HistoryTrace, selected: HistoryTrace.Point?) -> some View {
        // Room for the dot and the line's dark edge, which pass the chart's bounds.
        let bleed: CGFloat = 4
        return Canvas { context, size in
            let plot = CGRect(x: bleed, y: bleed, width: size.width - bleed * 2, height: size.height - bleed * 2)
            func place(_ point: HistoryTrace.Point) -> CGPoint {
                CGPoint(x: plot.minX + point.x * plot.width, y: plot.maxY - point.y * plot.height)
            }
            let gradient = Gradient(colors: (0...24).map { step in
                let value: Double = trace.window.lowerBound + (trace.window.upperBound - trace.window.lowerBound) * Double(step) / 24
                return ramp.rgb(at: position(value)).color
            })
            let shading = GraphicsContext.Shading.linearGradient(
                gradient, startPoint: CGPoint(x: 0, y: plot.maxY), endPoint: CGPoint(x: 0, y: plot.minY))

            var line = Path()
            var area = Path()
            for run in trace.runs {
                let points = run.map(place)
                line.addLines(points.count == 1 ? [points[0], points[0]] : points)
                area.addLines([CGPoint(x: points[0].x, y: plot.maxY)] + points + [CGPoint(x: points[points.count - 1].x, y: plot.maxY)])
                area.closeSubpath()
            }
            context.drawLayer { layer in
                layer.opacity = 0.36
                layer.fill(area, with: shading)
                layer.blendMode = .destinationIn
                layer.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(colors: [.white, .clear]), startPoint: CGPoint(x: 0, y: plot.minY), endPoint: CGPoint(x: 0, y: plot.maxY)))
            }
            let round = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
            context.stroke(line, with: .color(Updraft.ground.color.opacity(0.85)), style: round(5))
            context.stroke(line, with: shading, style: round(1.6))
            if let point = selected ?? trace.runs.last?.last {
                let center = place(point)
                if selected != nil {
                    let guide = CGRect(x: center.x - 0.5, y: plot.minY, width: 1, height: plot.height)
                    context.fill(Path(guide), with: .color(Updraft.Ink.outlineHover.color))
                }
                let dot = CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -1, dy: -1)), with: .color(Updraft.ground.color))
                context.fill(Path(ellipseIn: dot), with: .color(Updraft.Ink.primary.color))
            }
        }
        .padding(-bleed)
        .frame(height: Self.height)
        .calm(.history)
        .overlay {
            GeometryReader { proxy in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    switch phase {
                    case .active(let position):
                        inspected = .pointer(x: position.x, width: proxy.size.width)
                    case .ended: inspected = nil
                    }
                }
            }
        }
        .modifier(ChartFocus(inspected: $inspected))
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            inspected = trace.step(from: selected?.reading.date, forward: key.key == .rightArrow).map { .sample($0.reading.date) }
            return .handled
        }
        .onDisappear { inspected = nil }
        .accessibilityElement()
        .accessibilityLabel("\(name) over the last three minutes. \(trace.direction). Observed minimum and maximum \(range(trace.readings)). Newest readings on the right. Gaps mark interrupted readings or a source change.")
        .accessibilityValue(selected.map { "\($0.reading.date.formatted(date: .omitted, time: .standard)), \(value($0))" } ?? "")
        .accessibilityAdjustableAction { direction in
            inspected = trace.step(from: selected?.reading.date, forward: direction == .increment).map { .sample($0.reading.date) }
        }
        .help("Move across the chart or use the arrow keys to inspect samples. Gaps mark interrupted readings or a source change.")
    }

    private struct ChartFocus: ViewModifier {
        @Environment(\.isFocused) private var focused
        @Binding var inspected: HistoryTrace.Inspection?

        func body(content: Content) -> some View {
            content.onChange(of: focused) { _, active in if !active { inspected = nil } }
        }
    }

    private var recent: [TimedValue] { values.filter { (0...Monitor.historyWindow).contains(now.timeIntervalSince($0.date)) } }

    @ViewBuilder private var empty: some View {
        HStack(spacing: 12) {
            if let notice {
                Text(notice)
                    .font(Updraft.font(.body))
                    .ink(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let retry {
                    UpdraftPill(title: "Retry", accessibilityName: "Retry \(source ?? name) reading") { Task { await retry() } }
                }
            } else {
                Text(state == .loading ? "Collecting readings" : recent.isEmpty ? "No recent readings" : "Waiting for the next reading")
                    .font(Updraft.font(.caption))
                    .ink(.tertiary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: Self.height + 18)
        .calm(.history(strength: 0.06))
        .overlay(alignment: .bottom) { Rectangle().fill(Updraft.Ink.hairline.color).frame(height: 1) }
    }
}
