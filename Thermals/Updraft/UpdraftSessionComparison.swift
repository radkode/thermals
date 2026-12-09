import SwiftUI

struct UpdraftSessionComparison: View {
    let comparison: SessionComparison
    @Environment(\.temperatureUnit) private var unit

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("Previous")
                    Text("Latest")
                    Text("Change")
                }
                .font(Updraft.font(.label, .semibold))
                .ink(.secondary)

                ForEach(SessionComparison.Metric.allCases, id: \.self) { metric in
                    let before = reading(metric, comparison.previous)
                    let after = reading(metric, comparison.latest)
                    let change = comparison.change(for: metric, unit: unit)
                    GridRow {
                        Text(metric.rawValue).gridColumnAlignment(.leading).ink(.secondary)
                        Text(before).ink(.primary)
                        Text(after).ink(.primary)
                        Text(change ?? "n/a").ink(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(metric.rawValue), previous \(before), latest \(after), change \(change ?? "unavailable")")
                }
            }
            .font(Updraft.font(.caption))
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)

            context("Previous", comparison.previous)
            context("Latest", comparison.latest)
            ForEach(limitations, id: \.self) { note in
                Text(note).ink(.secondary)
            }
            Text("Other work on this Mac can affect both runs. Repeat the same workload from a similar starting temperature to check normal variation.")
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
        let temperature = run.startContext?.temperature.map { "\(Int(unit.value($0).rounded()))\(unit.title)" }
        let power = run.startContext?.power.map { Updraft.powerSource(.init(state: $0, adapterWatts: nil)) }
        let sensor = run.startContext?.source?.title
        let start = [temperature ?? "Temperature unknown", sensor, power ?? "Power source unknown"].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(name) · \(run.startedAt.formatted(date: .abbreviated, time: .shortened))\(run.interrupted ? " · Interrupted" : "")")
                .font(Updraft.font(.label, .semibold)).ink(.secondary)
            if let workload = run.workload { Text(verbatim: workload).ink(.primary) }
            Text("At start: \(start)").ink(.secondary)
            if run.peakSource != run.startContext?.source, let source = run.peakSource {
                Text("Peak source: \(source.title)").ink(.secondary)
            }
            Text("Observed \(Format.duration(run.observedSeconds)) · Power measured \(Format.duration(run.powerSeconds))").ink(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}
