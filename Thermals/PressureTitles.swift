import Foundation

extension ProcessInfo.ThermalState {
    var boardTitle: String {
        switch self {
        case .nominal: "NOMINAL"
        case .fair: "FAIR"
        case .serious: "SERIOUS"
        case .critical: "CRITICAL"
        @unknown default: "UNKNOWN"
        }
    }
}

extension MemoryPressure {
    var boardTitle: String {
        switch self {
        case .normal: "NORMAL"
        case .warn: "WARN"
        case .critical: "CRITICAL"
        }
    }
}
