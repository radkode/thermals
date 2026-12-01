import Foundation
import Testing
@testable import Thermals

/// DESIGN.md and its sidecar restate the app's colors, so they are checked against the source.
@MainActor
struct DesignDocumentTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private static func hex(_ rgb: Updraft.RGB) -> String {
        let channels: [Int] = [rgb.red, rgb.green, rgb.blue].map { Int(($0 * 255).rounded()) }
        return "#" + channels.map { String(format: "%02X", $0) }.joined()
    }

    private static func hex(_ rgb: (Double, Double, Double)) -> String { hex(Updraft.RGB(rgb.0, rgb.1, rgb.2)) }

    /// Every color token and the value the app draws with.
    private static var tokens: [String: String] {
        let steps = ["cool", "warm", "warm-high", "hot", "burn-edge", "max"]
        var tokens = [
            "ground": hex(Updraft.ground), "ink": hex(Updraft.Ink.primary.rgb), "on-fill": hex(Updraft.Ink.onFill.rgb),
            "unlit": hex(Updraft.unlit), "water-reading": hex(Updraft.waterReading), "water-deep": hex(Updraft.waterDeep),
            "water-lit": hex(Updraft.waterLit), "pressure-warn": hex(Updraft.pressureWarn), "pressure-critical": hex(Updraft.pressureCritical),
        ]
        for (index, step) in steps.enumerated() {
            tokens["heat-\(step)"] = hex(Updraft.heat.stops[index].rgb)
            tokens["menubar-dark-\(step)"] = hex(Board.darkHeatStops[index].rgb)
            tokens["menubar-light-\(step)"] = hex(Board.lightHeatStops[index].rgb)
        }
        for (index, step) in ["idle", "mid", "full"].enumerated() {
            tokens["volt-\(step)"] = hex(Updraft.volt.stops[index].rgb)
            tokens["volt-field-\(step)"] = hex(Updraft.voltField.stops[index].rgb)
        }
        for (index, step) in ["low", "high"].enumerated() { tokens["water-\(step)"] = hex(Updraft.water.stops[index].rgb) }
        return tokens
    }

    @Test func designDocumentColorsMatchTheApp() throws {
        let text = try String(contentsOf: Self.root.appendingPathComponent("DESIGN.md"), encoding: .utf8)
        let header = try #require(text.components(separatedBy: "\ntypography:").first)
        var documented: [String: String] = [:]
        for match in header.matches(of: /\n  ([a-z-]+): "(#[0-9A-F]{6})"/) { documented[String(match.1)] = String(match.2) }
        #expect(documented == Self.tokens)
    }

    @Test func designSidecarColorsMatchTheApp() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent(".impeccable/design.json"))
        let sidecar = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let extensions = try #require(sidecar["extensions"] as? [String: Any])
        let colors = try #require(extensions["colorMeta"] as? [String: [String: Any]])
        #expect(colors.mapValues { $0["canonical"] as? String ?? "" } == Self.tokens)
        let gradient = try #require(extensions["heatGradient"] as? [String: Any])
        #expect(gradient["popover"] as? [String] == Updraft.heat.stops.map { Self.hex($0.rgb) })
        #expect(gradient["dark"] as? [String] == Board.darkHeatStops.map { Self.hex($0.rgb) })
        #expect(gradient["light"] as? [String] == Board.lightHeatStops.map { Self.hex($0.rgb) })
    }
}
