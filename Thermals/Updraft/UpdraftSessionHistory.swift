import Accessibility
import SwiftUI

enum SessionHistoryPage: Equatable {
    case list, receipt(UUID), comparison(UUID)
}

struct UpdraftSessionHistory: View {
    let monitor: Monitor
    @Binding var page: SessionHistoryPage
    @Environment(\.temperatureUnit) private var unit

    var body: some View {
        let runs = monitor.sessions.history
        if let latest = runs.first {
            if runs.count == 1 {
                SessionReceipt(monitor: monitor, session: latest)
                UpdraftNote("Let the Mac settle, then record the same workload again to compare the two sessions.")
            } else {
                switch page {
                case let .receipt(id):
                    if let run = runs.first(where: { $0.id == id }) {
                        navigation {
                            if id != latest.id {
                                UpdraftPill(title: "Compare with latest", accessibilityName: "Compare this session with the latest") {
                                    page = .comparison(id)
                                }
                            }
                        }
                        SessionReceipt(monitor: monitor, session: run) { page = .list }
                    }
                case let .comparison(id):
                    if let run = runs.first(where: { $0.id == id }), id != latest.id {
                        navigation {
                            UpdraftPill(title: "View receipt", accessibilityName: "View the earlier session receipt") {
                                page = .receipt(id)
                            }
                        }
                        UpdraftSessionComparison(comparison: SessionComparison(previous: run, latest: latest), earlierTitle: "Earlier")
                    }
                case .list:
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(runs) { run in
                            row(run, latest: run.id == latest.id)
                        }
                        Text("The last \(ThermalSessions.limit) sessions stay on this Mac.")
                            .font(Updraft.font(.label)).ink(.tertiary)
                            .padding(.vertical, 6)
                    }
                    .padding(.leading, 14)
                }
            }
        }
    }

    private func navigation(@ViewBuilder action: () -> some View) -> some View {
        HStack {
            Hover { hovering in
                Button { page = .list } label: {
                    Label("All sessions", systemImage: "chevron.left")
                        .font(Updraft.font(.caption, .medium))
                        .ink(hovering ? .primary : .secondary)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 8)
            action()
        }
        .padding(.leading, 14)
        .padding(.vertical, 3)
    }

    private func row(_ run: ThermalSession, latest: Bool) -> some View {
        let name = run.workload ?? "Work session"
        let date = run.startedAt.formatted(date: .abbreviated, time: .shortened)
        let duration = Format.duration(run.duration)
        let peak = run.peak.map { "Peak \(Format.temperature($0, unit: unit))" } ?? "Peak unavailable"
        let spoken = [latest ? "Latest" : nil, name, date, duration, peak, run.interrupted ? "Interrupted" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        return Hover { hovering in
            Button { page = .receipt(run.id) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: name).font(Updraft.font(.body, .semibold))
                            .ink(hovering ? .primary : .secondary).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 5) {
                            if latest { Text("Latest ·").ink(.secondary) }
                            Text(date).ink(.tertiary)
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(peak).font(Updraft.font(.body, .medium)).ink(.primary)
                        Text(run.interrupted ? "\(duration) · Interrupted" : duration).ink(.secondary)
                    }
                    .fixedSize()
                    Image(systemName: "chevron.right").font(Updraft.font(.micro, .semibold))
                        .ink(hovering ? .primary : .tertiary)
                }
                .font(Updraft.font(.label))
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spoken)
            .accessibilityHint("View the session receipt")
        }
    }
}

private struct SessionReceipt: View {
    let monitor: Monitor
    let session: ThermalSession
    var onDelete: () -> Void = {}
    @Environment(\.temperatureUnit) private var unit
    @State private var copyFeedback: String?
    @State private var confirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Workload (optional)", text: Binding(
                get: { monitor.sessions.history.first { $0.id == session.id }?.workload ?? "" },
                set: { monitor.labelSession(id: session.id, $0) }
            ))
            .accessibilityLabel("Workload label")
            .help("A local label for comparison, such as Build with 4 jobs. Copied receipts omit it.")
            Text(session.receipt(unit: unit))
                .font(.system(size: Updraft.TypeSize.label.rawValue, design: .monospaced))
                .ink(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(copyFeedback ?? "Copied receipts omit process and workload names.")
                .font(Updraft.font(.label))
                .ink(copyFeedback == nil ? .tertiary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if confirmingDelete {
                    Text("Delete this session?").font(Updraft.font(.caption)).ink(.primary)
                    Spacer(minLength: 0)
                    UpdraftPill(title: "Delete", accessibilityName: "Permanently delete this session") {
                        onDelete()
                        monitor.removeSession(id: session.id)
                    }
                    UpdraftPill(title: "Cancel", accessibilityName: "Cancel deletion") { confirmingDelete = false }
                } else {
                    UpdraftPill(title: "Delete…", accessibilityName: "Delete this session") { confirmingDelete = true }
                    Spacer(minLength: 0)
                    UpdraftPill(title: "Copy receipt", accessibilityName: "Copy the session receipt") {
                        let message = session.copyReceipt(unit: unit) ? "Receipt copied." : "Copy failed. Retry or select the text."
                        copyFeedback = message
                        AccessibilityNotification.Announcement(message).post()
                    }
                }
            }
        }
        .id(session.id)
        .onChange(of: unit) { _, _ in copyFeedback = nil }
        .onDisappear {
            copyFeedback = nil
            confirmingDelete = false
        }
        .padding(.leading, 14)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}
