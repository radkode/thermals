import Foundation

struct SessionComparison {
    let previous: ThermalSession
    let latest: ThermalSession

    enum Metric: String, CaseIterable {
        case elapsed = "Elapsed"
        case peak = "Peak"
        case pressure = "Serious/critical"
        case energy = "System energy"

        func value(in run: ThermalSession, unit: TemperatureUnit) -> Double? {
            switch self {
            case .elapsed: run.duration
            case .peak: run.peak.map(unit.value)
            case .pressure: run.observedSeconds > 0 ? run.pressureSeconds : nil
            case .energy: run.powerSeconds > 0 ? run.energyWh : nil
            }
        }

        func format(_ value: Double, unit: TemperatureUnit) -> String {
            switch self {
            case .elapsed, .pressure: Format.duration(value)
            case .peak: "\(Int(value.rounded()))\(unit.title)"
            case .energy: String(format: "%.2f Wh", value)
            }
        }
    }

    func limitation(for metric: Metric) -> String? {
        let runs = [previous, latest]
        if runs.contains(where: \.interrupted) { return "A recording was interrupted." }
        if runs.contains(where: { $0.duration <= 0 }) { return "A recording has no elapsed time." }
        if metric == .elapsed { return nil }
        if runs.contains(where: { $0.observedSeconds / $0.duration < 0.9 }) {
            return "Less than 90% of a session was observed."
        }
        switch metric {
        case .peak:
            if runs.contains(where: { $0.startContext?.consistentTemperature != true })
                || previous.peakSource == nil || previous.peakSource != latest.peakSource {
                return "Peak change needs the same temperature source throughout both runs."
            }
        case .energy:
            if runs.contains(where: { $0.powerSeconds / $0.duration < 0.9 }) {
                return "Energy change needs power readings for 90% of each run."
            }
        case .pressure, .elapsed: break
        }
        return nil
    }

    private func delta(for metric: Metric, unit: TemperatureUnit = .celsius) -> Double? {
        guard limitation(for: metric) == nil, let before = metric.value(in: previous, unit: unit),
              let after = metric.value(in: latest, unit: unit) else { return nil }
        let scale = metric == .energy ? 100.0 : 1.0
        return ((after - before) * scale).rounded() / scale
    }

    func change(for metric: Metric, unit: TemperatureUnit) -> String? {
        guard let change = delta(for: metric, unit: unit) else { return nil }
        let sign = change > 0 ? "+" : change < 0 ? "−" : ""
        return sign + metric.format(abs(change), unit: unit)
    }

    var summary: String? {
        guard let elapsed = delta(for: .elapsed), let pressure = delta(for: .pressure) else {
            return limitation(for: .pressure)
        }
        if elapsed == 0 && pressure == 0 {
            return "Elapsed time and time under serious or critical pressure were unchanged to the nearest second."
        }
        func difference(_ seconds: Double) -> String {
            if seconds == 0 { return "about the same time" }
            return "\(Format.duration(abs(seconds))) \(seconds < 0 ? "less" : "more")"
        }
        let conjunction = elapsed * pressure < 0 ? "but" : "and"
        return "The latest run took \(difference(elapsed)) \(conjunction) logged \(difference(pressure)) under serious or critical pressure."
    }
}
