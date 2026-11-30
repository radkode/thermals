import SwiftUI

/// A patch of text the field thins behind. Views sharing an `id` are covered by one rectangle, at the lowest strength among them.
struct CalmZone: Hashable {
    let id: Int
    /// How much of the field remains behind the text, 0 to 1.
    let strength: Double

    static let tabs = CalmZone(id: 0, strength: 0.12)
    static let settingsToggle = CalmZone(id: 1, strength: 0.2)
    static let footer = CalmZone(id: 2, strength: 0.12)
    static let reading = CalmZone(id: 3, strength: 0.5)
    static let caption = CalmZone(id: 4, strength: 0.04)
    static let history = history(strength: 0.82)
    static let historyStart = CalmZone(id: 6, strength: 0.04)
    static let historyRange = CalmZone(id: 7, strength: 0.03)
    static let historyEnd = CalmZone(id: 8, strength: 0.04)
    static let names = CalmZone(id: 9, strength: 0.06)
    static let values = CalmZone(id: 10, strength: 0.06)
    static let leading = CalmZone(id: 11, strength: 0.05)
    static let trailing = CalmZone(id: 12, strength: 0.05)

    /// A message where the chart would be needs a quieter field than the chart does.
    static func history(strength: Double) -> CalmZone { CalmZone(id: 5, strength: strength) }
}

/// What a view tells the field behind it: where text sits, and where a figure rises from and ends.
struct FieldMark {
    enum Kind: Equatable {
        case calm(CalmZone)
        case source(weight: Double)
        case strike
    }

    let kind: Kind
    let bounds: Anchor<CGRect>
}

struct FieldMarksKey: PreferenceKey {
    static var defaultValue: [FieldMark] { [] }
    static func reduce(value: inout [FieldMark], nextValue: () -> [FieldMark]) { value += nextValue() }
}

extension View {
    func calm(_ zone: CalmZone) -> some View { fieldMark(.calm(zone)) }

    /// Marks the top edge of this view as a place the figure rises from.
    func fieldSource(weight: Double) -> some View { fieldMark(.source(weight: weight)) }

    /// Marks the top edge of this view as the height where a figure ends.
    func fieldStrike() -> some View { fieldMark(.strike) }

    private func fieldMark(_ kind: FieldMark.Kind) -> some View {
        transformAnchorPreference(key: FieldMarksKey.self, value: .bounds) { $0.append(FieldMark(kind: kind, bounds: $1)) }
    }
}

/// Marks resolved in the field's space and packed the way the shader reads them.
struct FieldUniforms: Equatable {
    /// minX, minY, maxX, maxY, strength per zone, in points with y down.
    var calm: [Float] = []
    /// Center x, height above the field's foot, half width, weight per source.
    var sources: [Float] = []
    /// Height above the field's foot where a figure ends.
    var strike: Float = 0

    init(marks: [(kind: FieldMark.Kind, frame: CGRect)], height: CGFloat) {
        var zones: [Int: (strength: Double, frame: CGRect)] = [:]
        for mark in marks {
            switch mark.kind {
            case let .calm(zone):
                guard !mark.frame.isEmpty else { continue }
                let known = zones[zone.id]
                zones[zone.id] = (min(zone.strength, known?.strength ?? 1), known?.frame.union(mark.frame) ?? mark.frame)
            case let .source(weight):
                guard weight > 0, sources.count < Updraft.Field.maxSources * 4 else { continue }
                sources += [Float(mark.frame.midX), Float(height - mark.frame.minY), Float(mark.frame.width / 2), Float(weight)]
            case .strike:
                strike = Float(height - mark.frame.minY)
            }
        }
        for (_, zone) in zones.sorted(by: { $0.key < $1.key }).prefix(Updraft.Field.maxCalmZones) {
            calm += [Float(zone.frame.minX), Float(zone.frame.minY), Float(zone.frame.maxX), Float(zone.frame.maxY), Float(zone.strength)]
        }
    }
}
