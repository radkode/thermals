import SwiftUI

/// The Updraft popover's frame: tabs and the Settings toggle above the content, the update row and footer below.
struct UpdraftShell<Content: View, UpdateRow: View>: View {
    @Binding var board: BoardKind
    let settingsOpen: Bool
    let toggleSettings: () -> Void
    let freshness: String
    /// Reads again when the reading is stale.
    var retry: (name: String, action: () -> Void)?
    var contentSpacing: CGFloat = 12
    @ViewBuilder var content: Content
    @ViewBuilder var updateRow: UpdateRow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabs
            content.padding(.top, contentSpacing)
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
                            Label(kind.updraftTitle, systemImage: kind.symbol)
                                .labelStyle(.titleAndIcon)
                                .font(Updraft.font(.body, .semibold))
                                .ink(selected || hovering ? .primary : .tertiary)
                                .textEdge()
                                .padding(.vertical, 5)
                                .overlay(alignment: .bottom) {
                                    if selected {
                                        Capsule().fill(Updraft.Ink.primary.color).frame(height: 2)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                        .help("\(kind.updraftTitle) (⌘\(index + 1))")
                        .accessibilityLabel("\(kind.updraftTitle) board")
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
                .help(settingsOpen ? "Back to readings (Esc)" : "Settings (⌘,)")
                .accessibilityLabel(settingsOpen ? "Back to readings" : "Open Thermals settings")
                .calm(.settingsToggle)
            }
        }
        .frame(height: Updraft.Field.tabsHeight)
        .padding(.horizontal, -8)
    }

    private var footer: some View {
        HStack {
            if settingsOpen {
                Hover { hovering in
                    Button(action: toggleSettings) {
                        HStack(spacing: 6) {
                            Label("Back to readings", systemImage: "chevron.left")
                                .ink(hovering ? .primary : .secondary)
                            Text("Esc").ink(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to readings")
                }
            } else {
                Text(freshness)
                    .ink(.tertiary)
                    .help("Age of the last successful reading on this board. Each source reports its own failures.")
            }
            if let retry {
                Hover { hovering in
                    Button(action: retry.action) {
                        Text("Retry").fontWeight(.semibold).ink(hovering ? .primary : .secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(retry.name)
                }
            }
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
            Rectangle().fill(Updraft.Ink.hairline.color).frame(height: 1)
        }
        .padding(.top, 8)
    }
}

extension Updraft {
    static func heldCaption(_ name: String, readAt date: Date, now: Date) -> String {
        let age = Int(now.timeIntervalSince(date))
        return age < 0 ? "\(name), stale" : "\(name), read \(duration(Double(age))) ago"
    }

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
            let age = Int(now.timeIntervalSince(date))
            if state.isStale(at: now, interval: interval) { return age < 0 ? "Stale" : "Stale \(duration(Double(age)))" }
            return age <= 0 ? "Read just now" : "Read \(age) s ago"
        }
    }
}

extension BoardKind {
    var symbol: String {
        switch self {
        case .heat: "thermometer.medium"
        case .cpu: "cpu"
        case .ram: "memorychip"
        }
    }

    var updraftTitle: String {
        switch self {
        case .heat: "Heat"
        case .cpu: "CPU"
        case .ram: "Memory"
        }
    }
}
