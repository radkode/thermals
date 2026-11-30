import SwiftUI

struct HeatEpisodeRow: View {
    let recorder: HeatEpisodeRecorder
    @Environment(\.temperatureUnit) private var unit

    var body: some View {
        if let episode = recorder.current ?? recorder.recent.first {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(([recorder.current].compactMap { $0 } + recorder.recent)) { item in
                        BoardNote(item.summary(unit: unit))
                    }
                    BoardNote(HeatEpisode.summaryNote)
                }.padding(.top, 6)
            } label: {
                HStack(spacing: 6) {
                    ColumnLabel(recorder.current == nil ? "LAST HEAT" : "HEAT NOW")
                    Spacer(minLength: 0)
                    FlapText(text: Format.clock(episode.startedAt), cells: 5, ink: Board.steelLight)
                    FlapText(text: episode.duration < 60 ? "\(Int(episode.duration))S" : "\(Int(episode.duration / 60))M", cells: 4, ink: Board.steelLight, alignment: .trailing)
                    FlapText(text: episode.peak.map { Format.degrees($0, unit: unit) } ?? "--", cells: 4, alignment: .trailing)
                }
            }
            .tint(Board.steelLight)
            .help(HeatEpisode.help)
        }
    }
}

extension HeatEpisode {
    static let help = "Inspect recent heat episodes. Starts at 85°C or serious pressure; ends after 30 seconds below 75°C without serious pressure. Up to eight completed episodes are kept on this Mac."
    static let summaryNote = "Pressure time counts intervals observed as serious or critical at both ends. Activity is not proof of heat causation."

    func summary(unit: TemperatureUnit) -> String {
        let power = systemWatts.map { " Peak system \(Format.watts($0))." } ?? ""
        let gpu = gpuWatts.map { " Peak GPU \(Format.watts($0))." } ?? ""
        let activity = topCPU.map { " Top CPU sampled: \($0)." } ?? ""
        return "\(Format.clock(startedAt)) · \(Format.duration(duration)) observed · peak \(peak.map { Format.degrees($0, unit: unit) } ?? "unavailable"). Serious/critical pressure: \(Format.duration(pressureSeconds)).\(power)\(gpu)\(activity)\(interrupted ? " Recording interrupted; unobserved time excluded." : "")"
    }
}
