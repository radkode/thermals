import SwiftUI

/// Tracks the pointer for views that brighten under it.
struct Hover<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovering = false

    var body: some View {
        content(hovering).onHover { hovering = $0 }
    }
}

extension View {
    /// The dark edge that keeps small text legible where the field passes near it.
    func textEdge() -> some View { shadow(color: Updraft.ground.color.opacity(0.9), radius: 4, y: 1) }
}

/// A name on the left and its value on the right.
struct UpdraftRow<Accessory: View>: View {
    let name: String
    var value = ""
    var nameInk = Updraft.Ink.secondary
    var valueInk = Updraft.Ink.primary
    /// A detail of the row above it.
    var detail = false
    @ViewBuilder var accessory: Accessory

    static var height: CGFloat { 23 }

    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .fontWeight(detail ? .regular : .medium)
                .ink(detail ? .tertiary : nameInk)
                .textEdge()
                .truncationMode(.middle)
                .calm(.names)
                .padding(.leading, detail ? 14 : 0)
            Spacer(minLength: 0)
            if !value.isEmpty {
                Text(value)
                    .fontWeight(detail ? .medium : .semibold)
                    .ink(valueInk)
                    .textEdge()
                    .calm(.values)
            }
            accessory
        }
        .font(Updraft.font(.body))
        .lineLimit(1)
        .frame(height: Self.height)
    }
}

extension UpdraftRow where Accessory == EmptyView {
    init(name: String, value: String, nameInk: Updraft.Ink = .secondary, valueInk: Updraft.Ink = .primary, detail: Bool = false) {
        self.init(name: name, value: value, nameInk: nameInk, valueInk: valueInk, detail: detail) { EmptyView() }
    }
}

/// A name and its value with a bar between them, as long as the value is large.
struct UpdraftBarRow: View {
    let name: String
    let value: String
    let valueInk: Updraft.Ink
    /// 0 to 1.
    let length: Double
    let bar: Updraft.RGB
    /// How much of the figure rises from the bar; 0 for none.
    let weight: Double

    static let height: CGFloat = 25
    static let barHeight: CGFloat = 5

    var body: some View {
        HStack(spacing: 0) {
            Text(name)
                .fontWeight(.medium)
                .ink(.secondary)
                .textEdge()
                .truncationMode(.middle)
                .calm(.names)
                .padding(.trailing, 8)
                .frame(width: 124, alignment: .leading)
            GeometryReader { track in
                Capsule()
                    .fill(bar.color)
                    .frame(width: max(4, length * track.size.width))
                    .fieldSource(weight: weight)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: Self.barHeight)
            Text(value)
                .fontWeight(.semibold)
                .ink(valueInk)
                .textEdge()
                .calm(.values)
                .frame(width: 60, alignment: .trailing)
        }
        .font(Updraft.font(.body))
        .lineLimit(1)
        // Rows slide and bars stretch, but a number never fades through another.
        .contentTransition(.identity)
        .frame(height: Self.height)
    }
}

/// A row that opens and closes the details under it.
struct UpdraftDisclosure<Details: View>: View {
    let name: String
    let value: String
    @Binding var isOpen: Bool
    @ViewBuilder var details: Details

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hover { hovering in
                Button { isOpen.toggle() } label: {
                    UpdraftRow(name: name, value: value, nameInk: hovering ? .primary : .secondary) {
                        Image(systemName: "chevron.right")
                            .font(Updraft.font(.micro, .semibold))
                            .ink(.tertiary)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name), \(value)")
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            }
            if isOpen { details }
        }
    }
}

/// A sentence or two under an open row.
struct UpdraftNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Updraft.font(.caption))
            .ink(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 14)
            .padding(.vertical, 3)
    }
}

/// A small outlined button.
struct UpdraftPill: View {
    let title: String
    let accessibilityName: String
    let action: () -> Void

    var body: some View {
        Hover { hovering in
            Button(action: action) {
                Text(title)
                    .font(Updraft.font(.caption, .semibold))
                    .ink(.primary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder((hovering ? Updraft.Ink.outlineHover : .outline).color))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityName)
            .calm(.values)
        }
    }
}
