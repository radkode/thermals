import SwiftUI

/// Colors, type and field constants of the Updraft popover. Values come from `docs/redesign/updraft.html`.
enum Updraft {
    static let width: CGFloat = 400
    /// The tallest the popover may be on a screen with this much visible height.
    static func height(available: CGFloat) -> CGFloat { max(0, available - 32) }

    static let ground = RGB(0x06, 0x08, 0x0B)
    static let contentInsets = EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20)

    struct RGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double

        /// Channels as written in the spec, 0 to 255.
        init(_ red: Double, _ green: Double, _ blue: Double) {
            self.red = red / 255
            self.green = green / 255
            self.blue = blue / 255
        }

        /// Channels as the shader writes them, 0 to 1.
        init(unit red: Double, _ green: Double, _ blue: Double) {
            (self.red, self.green, self.blue) = (red, green, blue)
        }

        var color: Color { Color(red: red, green: green, blue: blue) }
        var floats: [Float] { [Float(red), Float(green), Float(blue)] }
    }

    /// Text and hairline ink: one color at four opacities, or a reading's own color.
    struct Ink: Equatable {
        var rgb = RGB(0xF4, 0xF5, 0xF6)
        var opacity = 1.0

        static let primary = Ink()
        static let secondary = Ink(opacity: 0.86)
        static let tertiary = Ink(opacity: 0.64)
        static let hairline = Ink(opacity: 0.12)
        static let pressed = Ink(opacity: 0.12)
        /// Behind a segmented control.
        static let track = Ink(opacity: 0.08)
        /// Text on a fill of primary ink.
        static let onFill = Ink(rgb: RGB(0x0B, 0x0C, 0x0E))
        static let outline = Ink(opacity: 0.28)
        static let outlineHover = Ink(opacity: 0.6)

        var color: Color { rgb.color.opacity(opacity) }
    }

    struct Ramp: Equatable {
        struct Stop: Equatable {
            let position: Double
            let rgb: RGB
        }

        let stops: [Stop]

        init(_ stops: [(Double, RGB)]) { self.stops = stops.map { Stop(position: $0.0, rgb: $0.1) } }

        func rgb(at position: Double) -> RGB {
            let t = min(1, max(0, position))
            guard let upper = stops.firstIndex(where: { $0.position >= t }) else { return stops[stops.count - 1].rgb }
            guard upper > 0 else { return stops[0].rgb }
            let (low, high) = (stops[upper - 1], stops[upper])
            let f = (t - low.position) / (high.position - low.position)
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * f }
            return RGB(unit: mix(low.rgb.red, high.rgb.red), mix(low.rgb.green, high.rgb.green), mix(low.rgb.blue, high.rgb.blue))
        }

        /// The shader's copy: position, red, green, blue per stop.
        var uniform: [Float] { stops.flatMap { [Float($0.position)] + $0.rgb.floats } }
    }

    /// Temperature. Stop positions are `HeatLevel`'s band edges, as on the menu bar's ramp.
    static let heat = Ramp([
        (0, RGB(111, 156, 200)),
        (HeatLevel.warmStart, RGB(220, 230, 238)),
        (0.55, RGB(255, 227, 163)),
        (HeatLevel.hotStart, RGB(255, 176, 0)),
        (HeatLevel.burnStart, RGB(255, 112, 48)),
        (1, RGB(255, 64, 56)),
    ])

    /// A bar whose figure is off.
    static let unlit = RGB(91, 94, 99)

    /// CPU load, as text ink and as the bolt's light.
    static let volt = Ramp([(0, RGB(150, 140, 255)), (0.5, RGB(200, 190, 255)), (1, RGB(245, 242, 255))])
    static let voltField = Ramp([(0, RGB(unit: 0.36, 0.30, 0.95)), (0.5, RGB(unit: 0.72, 0.66, 1)), (1, RGB(unit: 0.95, 0.93, 1))])

    /// Memory.
    static let water = Ramp([(0, RGB(120, 170, 235)), (1, RGB(205, 228, 255))])
    static let waterReading = RGB(0xA9, 0xCD, 0xF5)
    static let waterDeep = RGB(unit: 0.04, 0.11, 0.25)
    static let waterLit = RGB(unit: 0.33, 0.58, 0.92)
    /// Bubbles at normal, warn and critical pressure.
    static let bubbles = [RGB(unit: 0.72, 0.86, 1), RGB(unit: 1, 0.69, 0), RGB(unit: 1, 0.26, 0.22)]

    /// Pressure keeps its own inks on every board.
    static let pressureWarn = RGB(0xFF, 0xB0, 0x00)
    static let pressureCritical = RGB(0xFF, 0x70, 0x73)

    enum TypeSize: CGFloat {
        case hero = 138, title = 30, body = 13, caption = 12, label = 11, micro = 10, tiny = 9
    }

    /// SF with tabular digits. The hero and title sizes pick up SF's display cut on their own.
    static func font(_ size: TypeSize, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size.rawValue, weight: weight).monospacedDigit()
    }

    /// How bars and rows move to a new reading.
    static let settle = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.9)

    enum Field {
        static let framesPerSecond = 30.0
        /// How fast a live figure closes on a new reading, per second: about a second to arrive.
        static let easing = 4.0
        /// The spec's `?freeze=47`: the frame every snapshot holds.
        static let snapshotTime = 47.0
        /// The frame Reduce Motion holds.
        static let stillTime = 14.0
        static let maxCalmZones = 14
        /// More than the 48 cores of the largest Mac in the layout tests.
        static let maxSources = 64
        /// How far above the cores their bolts join, in points.
        static let fan = 100.0
        /// The coordinate space the field fills.
        static let space = "updraft.field"
        /// How far below the popover's top the tank's rim is: the top inset, the tabs and a gap.
        static let rim = 14 + tabsHeight + 8
        static let tabsHeight = 26.0

        static func tank(in height: CGFloat) -> Double { max(0, height - rim) }

        /// The lowest level whose surface can touch the large number, at its highest slosh, in the shortest popover.
        /// Below it the number does not need to follow the water.
        static let numberReach = 0.65
    }
}
