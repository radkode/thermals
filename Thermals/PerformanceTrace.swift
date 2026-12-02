import os

enum PerformanceTrace {
    static let signpost = OSSignposter(subsystem: "com.radkode.thermals", category: "Performance")
}
