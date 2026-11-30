import SwiftUI

/// A patch of text the field thins behind. Views sharing an `id` are covered by one rectangle, at the lowest strength among them.
struct CalmZone: Hashable {
    let id: Int
    /// How much of the field remains behind the text, 0 to 1.
    let strength: Double

    static let tabs = CalmZone(id: 0, strength: 0.12)
    static let settingsToggle = CalmZone(id: 1, strength: 0.2)
    static let footer = CalmZone(id: 2, strength: 0.12)
}

/// What a view tells the field behind it: where text sits, and where a figure rises from.
struct FieldMark {
    enum Kind: Equatable {
        case calm(CalmZone)
        case source(weight: Double)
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
            }
        }
        for (_, zone) in zones.sorted(by: { $0.key < $1.key }).prefix(Updraft.Field.maxCalmZones) {
            calm += [Float(zone.frame.minX), Float(zone.frame.minY), Float(zone.frame.maxX), Float(zone.frame.maxY), Float(zone.strength)]
        }
    }
}
