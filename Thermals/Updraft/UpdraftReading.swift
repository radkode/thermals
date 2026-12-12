import SwiftUI

/// A board's large number and its unit, or a quiet rule when there is no reading.
struct UpdraftReading: View {
    /// Nil unless the last read gave one.
    let value: String?
    let unit: String
    let unitColor: Updraft.RGB
    let stale: Bool
    /// What VoiceOver says before the value.
    let name: String
    /// The value as VoiceOver says it.
    let spoken: String?
    /// How full the tank is, 0 to 1, when the number stands in water.
    var submerged: Double?

    static let height = Updraft.TypeSize.hero.rawValue * 0.92

    var body: some View {
        Group {
            if let value {
                glyphs(value,
                       digits: InkModifier(ink: stale ? .tertiary : .primary, edged: true),
                       mark: InkModifier(ink: stale ? .tertiary : Updraft.Ink(rgb: unitColor), edged: true))
                    .compositingGroup()
                    .modifier(Submerged(level: submerged))
                    .shadow(color: Updraft.ground.color.opacity(0.85), radius: 11)
                    .shadow(color: Updraft.ground.color.opacity(0.6), radius: 17, y: 2)
                    .background {
                        glyphs(value, digits: EmptyModifier(), mark: EmptyModifier())
                            .glyphEdge(layers: 6)
                    }
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Updraft.Ink.tertiary.color)
                    .frame(width: 88, height: 3)
                    .frame(height: Self.height)
            }
        }
        .calm(.reading)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(spoken ?? "no reading")")
    }

    private func glyphs(_ value: String, digits: some ViewModifier, mark: some ViewModifier) -> some View {
        let size = Updraft.TypeSize.hero.rawValue
        let markSize = size * 0.2
        return HStack(alignment: .top, spacing: 0) {
            Text(value)
                .font(Updraft.font(.hero, .thin))
                .tracking(size * -0.035)
                .modifier(digits)
                .fixedSize()
                .frame(height: Self.height)
            Text(unit)
                .font(.system(size: markSize, weight: .medium))
                .modifier(mark)
                .fixedSize()
                .frame(height: markSize * 0.92)
                .padding(.top, markSize * 0.5)
                .padding(.leading, markSize * 0.14)
        }
    }
}

/// Tints and bends whatever is below the tank's surface, moving with the field behind it.
struct Submerged: ViewModifier {
    let level: Double?
    /// Whether the water reaches the number, or did until a moment ago and may still be falling away.
    @State private var lingers = false
    @Environment(\.fieldMoment) private var moment
    @Environment(\.snapshotRendering) private var snapshotRendering

    func body(content: Content) -> some View {
        if let level {
            let reaches = level >= Updraft.Field.numberReach
            if moment.moves, let clock = moment.clock {
                // Paused rather than removed, so the number keeps its identity as the water comes and goes.
                TimelineView(.animation(minimumInterval: 1 / Updraft.Field.framesPerSecond, paused: !reaches && !lingers)) { _ in
                    let shown = clock.follow().flatMap { $0.kind == .tank ? $0.level : nil } ?? level
                    water(content, level: shown, seconds: clock.phase.seconds, slosh: clock.phase.slosh, bend: 7 + 3 * sin(clock.phase.seconds * 2.1))
                }
                // Keyed to reach and not to the level, so the small changes at every reading do not restart the wait.
                .task(id: reaches) {
                    if reaches { lingers = true; return }
                    // Longer than the level takes to ease and the slosh to settle.
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { lingers = false }
                }
            } else {
                let seconds = moment.clock?.phase.seconds ?? (snapshotRendering ? Updraft.Field.snapshotTime : Updraft.Field.stillTime)
                water(content, level: level, seconds: seconds, slosh: moment.clock?.phase.slosh ?? 0, bend: 5)
            }
        } else {
            content
        }
    }

    private func water(_ content: Content, level: Double, seconds: Double, slosh: Double, bend: Double) -> some View {
        let tint = Updraft.waterReading.color
        return content.visualEffect { content, proxy in
            // The field's bounds in the number's own space: its bottom edge is the foot of the tank.
            let field = proxy.bounds(of: .named(Updraft.Field.space)) ?? .zero
            let waterline = field.maxY - level * Updraft.Field.tank(in: field.height)
            return content.layerEffect(
                ShaderLibrary.updraftSubmerged(.float(waterline), .float(field.minX), .float(field.width),
                                               .float(seconds), .float(slosh), .float(bend), .color(tint)),
                maxSampleOffset: CGSize(width: 8, height: 8), isEnabled: !field.isEmpty)
        }
    }
}

/// A small reading beside the large one.
struct UpdraftStat: View {
    let name: String
    let value: String?
    var ink = Updraft.Ink.primary

    static let height: CGFloat = 16

    var body: some View {
        HStack(spacing: 6) {
            Text(name).ink(.tertiary)
            Text(value ?? "–").fontWeight(.semibold).ink(value == nil ? .tertiary : ink)
        }
        .font(Updraft.font(.body))
        .fixedSize()
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(value ?? "unavailable")")
    }
}

/// A section's title, with room for a link at the right.
struct UpdraftHeading<Link: View>: View {
    let title: String
    /// Nil where the figure must stay bright beside the title.
    var zone: CalmZone? = .names
    @ViewBuilder var link: Link

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if let zone { text.calm(zone) } else { text }
            Spacer(minLength: 8)
            link
        }
        .font(Updraft.font(.caption, .semibold))
        .frame(height: 13)
        .padding(.top, 22)
        .padding(.bottom, 6)
    }

    private var text: some View { Text(title).ink(.primary).textEdge().accessibilityAddTraits(.isHeader) }
}

extension UpdraftHeading where Link == EmptyView {
    init(title: String, zone: CalmZone? = .names) { self.init(title: title, zone: zone) { EmptyView() } }
}
