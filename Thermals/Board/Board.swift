import SwiftUI

/// The split-flap colors and font that the menu bar reading and the app icon keep. The popover uses `Updraft`.
enum Board {
    static let flapBlack = Color(red: 0x0B / 255, green: 0x0B / 255, blue: 0x0D / 255)
    static let lens = Color(red: 0x1E / 255, green: 0x1F / 255, blue: 0x23 / 255)
    static let steelFrame = Color(red: 0x2A / 255, green: 0x2D / 255, blue: 0x31 / 255)
    private static let amberRGB: (Double, Double, Double) = (0xFF, 0xB0, 0x00)
    private static let burnRedRGB: (Double, Double, Double) = (0xFF, 0x70, 0x73)

    static func flapFont(_ size: CGFloat) -> Font { .custom("BarlowCondensed-SemiBold", size: size) }

    /// The menu bar's heat gradient: steel blue (cool) → white (warm) → amber (hot) → red (burn). Stop positions match `HeatLevel`'s band edges; the light-scheme ramp keeps contrast on a light menu bar.
    static func heat(_ level: HeatLevel, scheme: ColorScheme = .dark) -> Color {
        let stops = scheme == .light ? lightHeatStops : darkHeatStops
        let t = level.position
        guard let upper = stops.firstIndex(where: { $0.position >= t }) else { return color(stops[stops.count - 1].rgb) }
        guard upper > 0 else { return color(stops[0].rgb) }
        let (low, high) = (stops[upper - 1], stops[upper])
        let f = (t - low.position) / (high.position - low.position)
        return color((
            low.rgb.0 + (high.rgb.0 - low.rgb.0) * f,
            low.rgb.1 + (high.rgb.1 - low.rgb.1) * f,
            low.rgb.2 + (high.rgb.2 - low.rgb.2) * f
        ))
    }

    typealias HeatStop = (position: Double, rgb: (Double, Double, Double))

    static let darkHeatStops: [HeatStop] = [
        (0, (0x6F, 0x9C, 0xC8)),
        (HeatLevel.warmStart, (0xDC, 0xE6, 0xEE)),
        (0.55, (0xFF, 0xE3, 0xA3)),
        (HeatLevel.hotStart, amberRGB),
        (HeatLevel.burnStart, (0xFF, 0x83, 0x55)),
        (1, burnRedRGB),
    ]

    static let lightHeatStops: [HeatStop] = [
        (0, (0x2E, 0x62, 0x99)),
        (HeatLevel.warmStart, (0x4A, 0x55, 0x60)),
        (0.55, (0x8A, 0x64, 0x00)),
        (HeatLevel.hotStart, (0xA0, 0x4A, 0x00)),
        (HeatLevel.burnStart, (0xB8, 0x36, 0x0F)),
        (1, (0xB3, 0x14, 0x1A)),
    ]

    private static func color(_ rgb: (Double, Double, Double)) -> Color {
        Color(red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255)
    }
}
