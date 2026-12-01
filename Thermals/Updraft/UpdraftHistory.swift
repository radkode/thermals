import SwiftUI

/// Three minutes of readings in a unit square: x by time, y up within a window that follows the readings.
struct HistoryTrace: Equatable {
    /// Points split wherever readings are missing.
    let runs: [[CGPoint]]
    let readings: ClosedRange<Double>
    let window: ClosedRange<Double>
    let direction: String

    /// `span` is the least range the window covers, so sensor jitter stays small. Nil until there are two readings.
    init?(_ values: [TimedValue], end: Date, span: Double, gap: TimeInterval) {
        let recent = values.filter { (0...Monitor.historyWindow).contains(end.timeIntervalSince($0.date)) }
        guard recent.count > 1, let low = recent.map(\.value).min(), let high = recent.map(\.value).max() else { return nil }
        let bottom: Double = min(low - span * 0.27, high - span)
        let top: Double = high + span * 0.18
        var runs: [[CGPoint]] = []
        var previous: TimedValue?
        for reading in recent {
            let x: Double = 1 - end.timeIntervalSince(reading.date) / Monitor.historyWindow
            let y: Double = (reading.value - bottom) / (top - bottom)
            if let previous, reading.segment == previous.segment, reading.source == previous.source,
               reading.date.timeIntervalSince(previous.date) <= gap {
                runs[runs.count - 1].append(CGPoint(x: x, y: y))
            } else {
                runs.append([CGPoint(x: x, y: y)])
            }
            previous = reading
        }
        self.runs = runs
        readings = low...high
        window = bottom...top
        direction = recent.allSatisfy { $0.source == recent[0].source } ? Self.direction(recent) : "Temperature source changed"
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
    var notice: String?
    var retry: (() async -> Void)?

    @Environment(\.readingDate) private var now
    @Environment(\.sampleInterval) private var interval

    static let height: CGFloat = 58

    var body: some View {
        let trace = notice == nil ? trace : nil
        VStack(spacing: 5) {
            if let trace { chart(trace) } else { empty }
            HStack {
                Text("3 min ago").ink(.secondary).calm(.historyStart)
                Spacer(minLength: 8)
                if let trace { Text(range(trace.readings)).ink(.primary).calm(.historyRange) }
                Spacer(minLength: 8)
                Text("Now").ink(.secondary).calm(.historyEnd)
            }
            .font(Updraft.font(.label))
            .shadow(color: Updraft.ground.color.opacity(0.95), radius: 4, y: 1)
            .frame(height: 13)
            .accessibilityHidden(true)
        }
    }

    /// A live chart ends at its newest reading; a stale one ends now, so the missing time shows.
    private var trace: HistoryTrace? {
        let stale = state.isStale(at: now, interval: interval)
        let end = stale ? now : values.last(where: { $0.date <= now })?.date ?? now
        return HistoryTrace(values, end: end, span: span, gap: max(15, interval * 2))
    }

    private func chart(_ trace: HistoryTrace) -> some View {
        // Room for the dot and the line's dark edge, which pass the chart's bounds.
        let bleed: CGFloat = 4
        return Canvas { context, size in
            let plot = CGRect(x: bleed, y: bleed, width: size.width - bleed * 2, height: size.height - bleed * 2)
            func place(_ point: CGPoint) -> CGPoint {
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
                layer.opacity = 0.2
                layer.fill(area, with: shading)
                layer.blendMode = .destinationIn
                layer.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(colors: [.white, .clear]), startPoint: CGPoint(x: 0, y: plot.minY), endPoint: CGPoint(x: 0, y: plot.maxY)))
            }
            let round = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
            context.stroke(line, with: .color(Updraft.ground.color.opacity(0.85)), style: round(5))
            context.stroke(line, with: shading, style: round(1.6))
            if let last = trace.runs.last?.last.map(place) {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(Updraft.Ink.primary.color))
            }
        }
        .padding(-bleed)
        .frame(height: Self.height)
        .calm(.history)
        .accessibilityElement()
        .accessibilityLabel("\(name) over the last three minutes. \(trace.direction). Observed minimum and maximum \(range(trace.readings)). Newest readings on the right. Gaps mark interrupted readings or a source change.")
        .help("The last three minutes, newest at the right. Gaps mark interrupted readings or a source change. Color shows magnitude. OS pressure is reported separately.")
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
        .frame(height: Self.height)
        .calm(.history(strength: 0.06))
        .overlay(alignment: .bottom) { Rectangle().fill(Updraft.Ink.hairline.color).frame(height: 1) }
    }
}
