import SwiftUI

/// The Updraft popover's frame: tabs and the Settings toggle above the content, the update row and footer below.
struct UpdraftShell<Content: View, UpdateRow: View>: View {
    @Binding var board: BoardKind
    let settingsOpen: Bool
    let toggleSettings: () -> Void
    let freshness: String
    @ViewBuilder var content: Content
    @ViewBuilder var updateRow: UpdateRow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabs
            content.padding(.top, 12)
            updateRow.padding(.top, 8)
            footer
        }
        .padding(Updraft.contentInsets)
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(Array(BoardKind.allCases.enumerated()), id: \.element) { index, kind in
                    let selected = kind == board && !settingsOpen
                    Hover { hovering in
                        Button { board = kind } label: {
                            Text(kind.updraftTitle)
                                .font(Updraft.font(.body, selected ? .semibold : .medium))
                                .ink(selected || hovering ? .primary : .tertiary)
                                .shadow(color: Updraft.ground.color.opacity(0.9), radius: 4, y: 1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                        .accessibilityLabel("\(kind.title.capitalized) board")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .calm(.tabs)
            Spacer(minLength: 0)
            Hover { hovering in
                Button(action: toggleSettings) {
                    Image(systemName: "gearshape")
                        .font(Updraft.font(.body, .medium))
                        .ink(settingsOpen || hovering ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(settingsOpen ? Updraft.Ink.pressed.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",", modifiers: .command)
                .accessibilityLabel(settingsOpen ? "Back to readings" : "Open Thermals settings")
                .calm(.settingsToggle)
            }
        }
        .padding(.horizontal, -8)
    }

    private var footer: some View {
        HStack {
            Text(freshness)
                .ink(.tertiary)
                .help("Age of the last successful reading on this board. Each source reports its own failures.")
            Spacer(minLength: 12)
            Hover { hovering in
                Button { NSApplication.shared.terminate(nil) } label: {
                    HStack(spacing: 6) {
                        Text("Quit").ink(hovering ? .primary : .tertiary)
                        Text("⌘Q").ink(hovering ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q")
                .accessibilityLabel("Quit Thermals")
            }
        }
        .font(Updraft.font(.caption))
        .calm(.footer)
        .padding(.top, 11)
        .overlay(alignment: .top) {
            Rectangle().fill(Updraft.Ink.hairline.color).frame(height: 1).overlay { pilotSources }
        }
        .padding(.top, 12)
    }

    /// Stand-ins along the footer rule until the HEAT board marks its process rows as sources (#90, S4).
    private var pilotSources: some View {
        HStack(spacing: 0) {
            ForEach(Array([(44.0, 0.9), (36.0, 0.7), (28.0, 0.5), (20.0, 0.35), (14.0, 0.2)].enumerated()), id: \.offset) { _, source in
                Color.clear.frame(width: source.0).fieldSource(weight: source.1).frame(maxWidth: .infinity)
            }
        }
    }
}

extension Updraft {
    /// The footer's account of how old the board's reading is.
    static func freshness(_ state: ReadingState, board: BoardKind, at now: Date, interval: TimeInterval) -> String {
        switch state {
        case .loading: return "Waiting for the first reading"
        case .failed: return "Read failed"
        case .unavailable:
            return switch board {
            case .heat: "Temperature unavailable"
            case .cpu: "CPU load unavailable"
            case .ram: "Memory unavailable"
            }
        case let .available(date):
            let age = max(0, Int(now.timeIntervalSince(date)))
            return state.isStale(at: now, interval: interval) ? "Stale \(age) s" : "Read \(age) s ago"
        }
    }
}

extension BoardKind {
    var updraftTitle: String {
        switch self {
        case .heat: "Heat"
        case .cpu: "CPU"
        case .ram: "Memory"
        }
    }
}

private struct Hover<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovering = false

    var body: some View {
        content(hovering).onHover { hovering = $0 }
    }
}
