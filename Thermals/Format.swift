import Foundation

enum Format {
    static func duration(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }

    static func degrees(_ celsius: Double, unit: TemperatureUnit = .celsius) -> String {
        "\(Int(unit.value(celsius).rounded()))°"
    }

    static func temperature(_ celsius: Double, unit: TemperatureUnit) -> String {
        "\(Int(unit.value(celsius).rounded()))\(unit.title)"
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    static func watts(_ watts: Double) -> String {
        "\(Int(watts.rounded()))W"
    }

    /// Binary gigabytes, as Activity Monitor counts them: one decimal under 100.
    static func gigabytes(_ bytes: UInt64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return value < 99.95 ? String(format: "%.1f", value) : "\(Int(value.rounded()))"
    }

    /// 24-hour local time, as departure boards show it; a 12-hour clock with AM/PM wouldn't fit five cells.
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
