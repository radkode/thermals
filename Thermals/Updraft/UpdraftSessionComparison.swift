import SwiftUI

struct UpdraftSessionComparison: View {
    let comparison: SessionComparison
    var earlierTitle = "Previous"
    @Environment(\.temperatureUnit) private var unit

    var body: some View {
        let summary = comparison.summary
        VStack(alignment: .leading, spacing: 12) {
            if let summary {
                Text(summary)
                    .font(Updraft.font(.caption, .medium))
                    .ink(.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 7) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes(.vertical)
                    Text(earlierTitle)
                    Text("Latest")
                    Text("Change")
                }
                .font(Updraft.font(.label, .semibold))
                .ink(.secondary)

                Rectangle().fill(Updraft.Ink.hairline.color).frame(height: 1).gridCellUnsizedAxes(.horizontal)

                ForEach(SessionComparison.Metric.allCases, id: \.self) { metric in
                    let before = reading(metric, comparison.previous)
                    let after = reading(metric, comparison.latest)
                    let change = comparison.change(for: metric, unit: unit)
                    GridRow {
                        Text(metric.rawValue).gridColumnAlignment(.leading).ink(.secondary)
                        Text(before).ink(.secondary)
                        Text(after).ink(.primary)
                        Text(change ?? "n/a").fontWeight(.semibold).ink(change == nil ? .tertiary : .primary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(metric.rawValue), \(earlierTitle) \(before), latest \(after), change \(change ?? "unavailable")")
                }
            }
            .font(Updraft.font(.caption))

            context(earlierTitle, comparison.previous)
            context("Latest", comparison.latest)
            ForEach(limitations.filter { $0 != summary }, id: \.self) { note in
                Text(note).ink(.secondary)
            }
            Text("Other work on this Mac can affect both runs. Compare similar workloads and starting temperatures.")
                .ink(.tertiary)
        }
        .font(Updraft.font(.label))
        .fixedSize(horizontal: false, vertical: true)
        .textEdge()
        .padding(.leading, 14)
        .padding(.vertical, 6)
    }

    private func reading(_ metric: SessionComparison.Metric, _ run: ThermalSession) -> String {
        metric.value(in: run, unit: unit).map { metric.format($0, unit: unit) } ?? "n/a"
    }

    private var limitations: [String] {
        SessionComparison.Metric.allCases.compactMap { comparison.limitation(for: $0) }
            .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func context(_ name: String, _ run: ThermalSession) -> some View {
        let temperature = run.startContext?.temperature.map { Format.temperature($0, unit: unit) }
        let power = run.startContext?.power.map { Updraft.powerSource(.init(state: $0, adapterWatts: nil)) }
        let sensor = run.startContext?.source?.title
        let start = [temperature ?? "Temperature unknown", sensor, power ?? "Power source unknown"].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(Updraft.font(.caption, .semibold)).ink(.primary)
                if run.interrupted { Text("Interrupted").ink(.secondary) }
                Spacer(minLength: 0)
                Text(run.startedAt.formatted(date: .abbreviated, time: .shortened)).ink(.tertiary)
            }
            if let workload = run.workload { Text(verbatim: workload).font(Updraft.font(.caption)).ink(.primary) }
            Text("At start · \(start)").ink(.secondary)
            if run.peakSource != run.startContext?.source, let source = run.peakSource {
                Text("Peak source · \(source.title)").ink(.secondary)
            }
            Text("Observed \(Format.duration(run.observedSeconds)) · Power measured \(Format.duration(run.powerSeconds))").ink(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}
