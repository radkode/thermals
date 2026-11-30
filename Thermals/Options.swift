import Foundation

protocol FlapTabOption: CaseIterable, Hashable where AllCases: RandomAccessCollection {
    var title: String { get }
}

enum BoardKind: String, FlapTabOption {
    case heat, cpu, ram

    var title: String {
        switch self {
        case .heat: "HEAT"
        case .cpu: "CPU"
        case .ram: "RAM"
        }
    }
}

/// What the menu bar item shows.
enum MenuBarItem: String, FlapTabOption {
    case temperature, load, both

    var title: String {
        switch self {
        case .temperature: "TEMP"
        case .load: "LOAD"
        case .both: "BOTH"
        }
    }
}

/// How often readings refresh.
enum SampleRate: String, FlapTabOption {
    case three, six, ten

    var seconds: TimeInterval {
        switch self {
        case .three: 3
        case .six: 6
        case .ten: 10
        }
    }

    var title: String { "\(Int(seconds)) S" }
}

/// How temperatures are shown. Readings, bands and colors stay in Celsius; only the displayed number converts.
enum TemperatureUnit: String, FlapTabOption {
    case celsius, fahrenheit

    static var system: TemperatureUnit { Locale.current.measurementSystem == .us ? .fahrenheit : .celsius }

    var title: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }

    func value(_ celsius: Double) -> Double {
        switch self {
        case .celsius: celsius
        case .fahrenheit: celsius * 9 / 5 + 32
        }
    }
}
