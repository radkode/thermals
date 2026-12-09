import Foundation
import Testing
@testable import Thermals

@MainActor
struct SessionComparisonHardwareTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SESSION_COMPARISON_OUTPUT"] != nil))
    func repeatAnUnchangedWorkload() async throws {
        let output = try #require(ProcessInfo.processInfo.environment["SESSION_COMPARISON_OUTPUT"])
        let domain = "Thermals.ComparisonProbe.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let monitor = Monitor(defaults: defaults)
        for _ in 0..<2 {
            try await Task.sleep(for: .seconds(3))
            await monitor.startSession()
            for _ in 0..<4 {
                try await Task.sleep(for: .seconds(2))
                await monitor.refresh()
            }
            await monitor.stopSession()
        }
        let restored = Monitor(defaults: defaults)
        let first = try #require(restored.sessions.previous)
        let second = try #require(restored.sessions.last)
        #expect(first.duration >= 8 && second.duration >= 8)
        #expect(first.observedSeconds > 0 && second.observedSeconds > 0)
        let pair = SessionComparison(previous: first, latest: second)
        let changes = SessionComparison.Metric.allCases.map {
            "\($0.rawValue): \(pair.change(for: $0, unit: .celsius) ?? pair.limitation(for: $0) ?? "unavailable")"
        }
        let report = [first.receipt(unit: .celsius), second.receipt(unit: .celsius)] + changes
        try report.joined(separator: "\n\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
