import SwiftUI

/// The luminous figure a board draws behind its content. CPU and RAM join in their own slices.
enum FieldFigure: Equatable {
    case none
    case heat(HeatLevel)

    /// Calm at the cool end, violent at the hot end.
    var vigor: Double {
        guard case let .heat(level) = self else { return 0 }
        let t = min(1, max(0, (level.position - 0.12) / 0.76))
        return t * t * (3 - 2 * t)
    }

    var rate: Double { Self.rate(vigor: vigor) }

    /// Field seconds per second: a cool field barely moves.
    static func rate(vigor: Double) -> Double { 0.22 + 1.05 * vigor }
}

/// What a figure is drawn from.
struct FieldShape: Equatable {
    var level: Double
    var vigor: Double
    /// Packed as in `FieldUniforms.sources`.
    var sources: [Float]

    /// `fraction` of the way to `target`. A new source grows where it stands and a lost one fades where it stood.
    func eased(toward target: FieldShape, by fraction: Double) -> FieldShape {
        var result = FieldShape(level: level + (target.level - level) * fraction,
                                vigor: vigor + (target.vigor - vigor) * fraction, sources: [])
        for start in stride(from: 0, to: max(sources.count, target.sources.count), by: 4) {
            let from = start < sources.count ? Array(sources[start..<start + 4]) : target.sources[start..<start + 3] + [0]
            let to = start < target.sources.count ? Array(target.sources[start..<start + 4]) : sources[start..<start + 3] + [0]
            let next = zip(from, to).map { $0 + ($1 - $0) * Float(fraction) }
            result.sources += next
        }
        // Only from the end, so the sources that remain keep their places.
        while result.sources.count > target.sources.count, result.sources[result.sources.count - 1] < 0.005 {
            result.sources.removeLast(4)
        }
        return result
    }
}

enum FieldMode: Equatable {
    case live
    /// A stale reading: the figure stops where it was and drains of color.
    case held
    /// No reading: the figure is off.
    case off

    var dim: Double { self == .live ? 1 : self == .held ? 0.5 : 0 }
    var saturation: Double { self == .held ? 0.25 : 1 }
}

/// Field time and the shape last drawn. Time only moves while a visible field is drawing, so it stays small enough for a shader float.
@MainActor
final class FieldClock {
    private(set) var time = 20.0
    /// Animation frames produced.
    private(set) var ticks = 0
    private(set) var shape: FieldShape?
    private var last: Date?

    /// The next frame's shape, eased toward the latest reading. A field that has just appeared starts there.
    func advance(to date: Date, toward target: FieldShape) -> FieldShape {
        if date == last, let shape { return shape }
        let elapsed = last.map { min(0.1, max(0, date.timeIntervalSince($0))) } ?? 0
        let next = shape?.eased(toward: target, by: 1 - exp(-elapsed * Updraft.Field.easing)) ?? target
        time += elapsed * FieldFigure.rate(vigor: next.vigor)
        shape = next
        last = date
        ticks += 1
        return next
    }

    /// The field stopped moving but still shows `shape`; the time until it moves again is not field time.
    func hold(at shape: FieldShape) -> FieldShape {
        last = nil
        self.shape = shape
        return shape
    }

    /// The field is gone, so the next one has nothing to ease from.
    func stop() {
        last = nil
        shape = nil
    }
}

/// Text frames and inks collected while rendering, for measuring contrast against the field.
@MainActor
final class InkAudit {
    struct Sample {
        let frame: CGRect
        let ink: Updraft.Ink
        /// Drawn with its own dark edge, so contrast is measured where the glyphs are and not across the frame.
        let edged: Bool
    }

    var samples: [Sample] = []
}

extension EnvironmentValues {
    /// Replaces the field's own clock, so a test can count frames.
    @Entry var fieldClock: FieldClock? = nil
    /// Overrides the system's Reduce Motion setting for the field.
    @Entry var fieldReducesMotion: Bool? = nil
    /// When set, ink is laid out but not drawn and reports its frame, leaving the bare field to measure.
    @Entry var inkAudit: InkAudit? = nil
}

private struct InkMark {
    let ink: Updraft.Ink
    let edged: Bool
    let bounds: Anchor<CGRect>
}

private struct InkMarksKey: PreferenceKey {
    static var defaultValue: [InkMark] { [] }
    static func reduce(value: inout [InkMark], nextValue: () -> [InkMark]) { value += nextValue() }
}

/// What `ink(_:)` applies. `edged` text stands on a `glyphEdge()`.
struct InkModifier: ViewModifier {
    let ink: Updraft.Ink
    var edged = false
    @Environment(\.inkAudit) private var audit

    func body(content: Content) -> some View {
        content
            .foregroundStyle(ink.color)
            .opacity(audit == nil ? 1 : 0)
            .transformAnchorPreference(key: InkMarksKey.self, value: .bounds) { marks, bounds in
                if audit != nil { marks.append(InkMark(ink: ink, edged: edged, bounds: bounds)) }
            }
    }
}

extension View {
    /// Colors text on the field. Use this instead of `foregroundStyle` so contrast can be audited.
    func ink(_ ink: Updraft.Ink) -> some View { modifier(InkModifier(ink: ink)) }

    /// The dark edge that hugs display text the field stays bright behind, as it does the chart's line.
    /// Apply it to an uncolored copy placed behind all of the text, so no glyph's edge falls on its neighbor.
    func glyphEdge() -> some View {
        ZStack { ForEach(0..<4, id: \.self) { _ in self } }
            .foregroundStyle(Updraft.ground.color)
            .blur(radius: 2)
            .accessibilityHidden(true)
    }

    /// Draws `figure` behind this view, thinned wherever descendants are marked `calm`.
    func fieldBackground(_ figure: FieldFigure, mode: FieldMode = .live, visible: Bool = true) -> some View {
        modifier(FieldBackground(figure: figure, mode: mode, visible: visible))
    }
}

private struct FieldBackground: ViewModifier {
    let figure: FieldFigure
    let mode: FieldMode
    let visible: Bool

    @State private var ownClock = FieldClock()
    @Environment(\.fieldClock) private var injectedClock
    @Environment(\.fieldReducesMotion) private var reducesMotionOverride
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @Environment(\.snapshotRendering) private var snapshotRendering
    @Environment(\.inkAudit) private var audit

    func body(content: Content) -> some View {
        content
            .backgroundPreferenceValue(FieldMarksKey.self) { marks in
                GeometryReader { proxy in
                    field(FieldUniforms(marks: marks.map { ($0.kind, proxy[$0.bounds]) }, height: proxy.size.height))
                }
            }
            .overlayPreferenceValue(InkMarksKey.self) { marks in
                if let audit {
                    GeometryReader { proxy in
                        let _ = audit.samples = marks.map { InkAudit.Sample(frame: proxy[$0.bounds], ink: $0.ink, edged: $0.edged) }
                        Color.clear
                    }
                }
            }
    }

    @ViewBuilder private func field(_ uniforms: FieldUniforms) -> some View {
        let clock = injectedClock ?? ownClock
        let reducesMotion = reducesMotionOverride ?? systemReducesMotion
        if visible, case let .heat(level) = figure {
            let target = FieldShape(level: level.position, vigor: figure.vigor, sources: uniforms.sources)
            if snapshotRendering || reducesMotion {
                let _ = clock.stop()
                heat(target, uniforms.calm, time: (snapshotRendering ? Updraft.Field.snapshotTime : Updraft.Field.stillTime) * figure.rate)
            } else {
                TimelineView(.animation(minimumInterval: 1 / Updraft.Field.framesPerSecond, paused: mode != .live)) { context in
                    let shape = mode == .live ? clock.advance(to: context.date, toward: target) : clock.hold(at: target)
                    heat(shape, uniforms.calm, time: clock.time)
                }
                .animation(.easeOut(duration: 0.6), value: mode)
            }
        } else {
            let _ = clock.stop()
            Updraft.ground.color
        }
    }

    private func heat(_ shape: FieldShape, _ calm: [Float], time: Double) -> HeatSurface {
        HeatSurface(shape: shape, calm: calm, time: time, dim: mode.dim, saturation: mode.saturation)
    }
}

private struct HeatSurface: View, Animatable {
    let shape: FieldShape
    let calm: [Float]
    let time: Double
    var dim: Double
    var saturation: Double

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(dim, saturation) }
        set { (dim, saturation) = (newValue.first, newValue.second) }
    }

    var body: some View {
        Rectangle().fill(Updraft.ground.color).colorEffect(shader)
    }

    private var shader: Shader {
        let ground = Updraft.ground.floats
        var shader = ShaderLibrary.updraftHeat(
            .boundingRect, .float(time), .float(shape.level), .float(shape.vigor), .float(dim), .float(saturation),
            .float3(ground[0], ground[1], ground[2]),
            .floatArray(Updraft.heat.uniform), .floatArray(shape.sources), .floatArray(calm))
        // The shader adds its own grain; a second dither would make fixed-time renders differ.
        shader.dithersColor = false
        return shader
    }
}
