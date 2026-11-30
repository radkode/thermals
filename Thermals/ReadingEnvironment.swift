import SwiftUI

extension EnvironmentValues {
    /// Set by offscreen renders, where scroll views draw blank.
    @Entry var snapshotRendering = false
    @Entry var temperatureUnit = TemperatureUnit.celsius
    @Entry var readingDate = Date.now
    @Entry var sampleInterval: TimeInterval = 6
}
