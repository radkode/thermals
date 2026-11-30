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

    /// Field seconds per second: a cool field barely moves.
    var rate: Double { 0.22 + 1.05 * vigor }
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

/// Field time. It only moves while a visible field is drawing, so it stays small enough for a shader float.
@MainActor
final class FieldClock {
    private(set) var time = 20.0
    /// Animation frames produced.
    private(set) var ticks = 0
    private var last: Date?

    func advance(to date: Date, rate: Double) -> Double {
        guard date != last else { return time }
        if let last { time += min(0.1, max(0, date.timeIntervalSince(last))) * rate }
        last = date
        ticks += 1
        return time
    }

    /// The field stopped drawing; the time until it starts again is not field time.
    func hold() -> Double {
        last = nil
        return time
    }
}

/// Text frames and inks collected while rendering, for measuring contrast against the field.
@MainActor
final class InkAudit {
    struct Sample {
        let frame: CGRect
        let ink: Updraft.Ink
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
    let bounds: Anchor<CGRect>
}

private struct InkMarksKey: PreferenceKey {
    static var defaultValue: [InkMark] { [] }
    static func reduce(value: inout [InkMark], nextValue: () -> [InkMark]) { value += nextValue() }
}

private struct InkModifier: ViewModifier {
    let ink: Updraft.Ink
    @Environment(\.inkAudit) private var audit

    func body(content: Content) -> some View {
        content
            .foregroundStyle(ink.color)
            .opacity(audit == nil ? 1 : 0)
            .transformAnchorPreference(key: InkMarksKey.self, value: .bounds) { marks, bounds in
                if audit != nil { marks.append(InkMark(ink: ink, bounds: bounds)) }
            }
    }
}

extension View {
    /// Colors text on the field. Use this instead of `foregroundStyle` so contrast can be audited.
    func ink(_ ink: Updraft.Ink) -> some View { modifier(InkModifier(ink: ink)) }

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
                        let _ = audit.samples = marks.map { InkAudit.Sample(frame: proxy[$0.bounds], ink: $0.ink) }
                        Color.clear
                    }
                }
            }
    }

    @ViewBuilder private func field(_ uniforms: FieldUniforms) -> some View {
        let clock = injectedClock ?? ownClock
        let reducesMotion = reducesMotionOverride ?? systemReducesMotion
        if visible, case let .heat(level) = figure {
            if snapshotRendering || reducesMotion {
                heat(level, uniforms, time: (snapshotRendering ? Updraft.Field.snapshotTime : Updraft.Field.stillTime) * figure.rate)
            } else {
                TimelineView(.animation(minimumInterval: 1 / Updraft.Field.framesPerSecond, paused: mode != .live)) { context in
                    heat(level, uniforms, time: mode == .live ? clock.advance(to: context.date, rate: figure.rate) : clock.hold())
                }
                .animation(.easeOut(duration: 0.6), value: mode)
            }
        } else {
            let _ = clock.hold()
            Updraft.ground.color
        }
    }

    private func heat(_ level: HeatLevel, _ uniforms: FieldUniforms, time: Double) -> HeatSurface {
        HeatSurface(level: level.position, vigor: figure.vigor, time: time, dim: mode.dim, saturation: mode.saturation, uniforms: uniforms)
    }
}

private struct HeatSurface: View, Animatable {
    let level: Double
    let vigor: Double
    let time: Double
    var dim: Double
    var saturation: Double
    let uniforms: FieldUniforms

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
            .boundingRect, .float(time), .float(level), .float(vigor), .float(dim), .float(saturation),
            .float3(ground[0], ground[1], ground[2]),
            .floatArray(Updraft.heat.uniform), .floatArray(uniforms.sources), .floatArray(uniforms.calm))
        // The shader adds its own grain; a second dither would make fixed-time renders differ.
        shader.dithersColor = false
        return shader
    }
}
