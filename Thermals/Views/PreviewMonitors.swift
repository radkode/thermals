import SwiftUI

/// Synthetic readings for previews and snapshot renders; never shown to users.
@MainActor
enum PreviewMonitors {
    static func initialCPU() -> Monitor {
        let monitor = Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], processState: .loading)
        monitor.updateCPU(ticks: [.zero], at: referenceDate)
        return monitor
    }

    static func emptyProcesses() -> Monitor {
        Monitor(sensors: [], cpuLoad: 0, thermalState: .nominal, history: [], sampledAt: referenceDate)
    }

    static let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)
    static func cool() -> Monitor { make(peak: 47, load: 0.18, state: .nominal, memoryUsed: 0.52, pressure: .normal) }
    static func hot() -> Monitor { make(peak: 93, load: 0.96, state: .serious, memoryUsed: 0.93, pressure: .critical) }
    static func noSensors() -> Monitor {
        Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], sampledAt: referenceDate, processState: .failed, appMemoryState: .failed, fanState: .unavailable)
    }

    static func recordedHeat(armed: Bool = false) -> Monitor {
        let source = hot()
        var episodes = HeatEpisodeRecorder()
        for seconds in stride(from: -120.0, through: 0, by: 10) {
            episodes.observe(at: referenceDate.addingTimeInterval(seconds), celsius: 93, pressure: .serious,
                             systemWatts: 56, gpuWatts: 22,
                             activity: HeatActivity(process: ProcessLoad(name: "Xcode", percent: 340), date: referenceDate.addingTimeInterval(seconds)))
        }
        var hour = TemperatureHour()
        for second in stride(from: -3600, through: 0, by: 3) {
            let t = Double(second)
            let load = max(0, sin((t + 200) / 230))
            let temperature = second > -120 ? 93 : 50 + 38 * load + 3 * cos(t / 28)
            let reading = CPUTemperature(celsius: temperature, source: .die)
            hour.observe((-2100 ... -1800).contains(second) ? nil : reading,
                         at: referenceDate.addingTimeInterval(t), segment: 0, interval: 3)
        }
        var reminder = CooldownReminder()
        if armed, let episode = episodes.current { reminder.arm(for: episode.id, in: episodes) }
        return Monitor(sensors: source.sensors, cpuLoad: source.cpuLoad, thermalState: .serious,
                       history: source.history, temperatureHour: hour, processes: source.processes,
                       fans: source.fans, systemPower: 56, gpuPower: 22,
                       dailyPeak: source.dailyPeak, heatActivity: source.heatActivity, episodes: episodes, cooldown: reminder,
                       powerSource: PowerSourceReading(state: .charging, adapterWatts: 96), sampledAt: referenceDate)
    }

    static func sessionReceipt(recording: Bool = false, comparison: Bool = false, history: Bool = false) -> Monitor {
        let source = recordedHeat()
        var sessions = ThermalSessions()
        if history {
            let names = ["Archive release", "Export 4K video", "Run unit tests", "Index workspace",
                         "Build with 2 jobs", "", "Render preview", "Clean build"]
            for (index, name) in names.enumerated() {
                let start = referenceDate.addingTimeInterval(-Double(names.count - index) * 3_600)
                sessions.start(at: start)
                for step in 0...12 {
                    sessions.observe(at: start.addingTimeInterval(Double(step * (index + 9))),
                                     celsius: name.isEmpty ? nil : Double(50 + index + step * 3),
                                     pressure: .nominal, watts: 34, source: .die, power: .battery)
                }
                sessions.finish(interrupted: index == 6)
                sessions.labelLast(name)
            }
        }
        if comparison || history {
            sessions.start(at: referenceDate.addingTimeInterval(-600))
            for seconds in stride(from: -600.0, through: -450, by: 10) {
                sessions.observe(at: referenceDate.addingTimeInterval(seconds), celsius: seconds == -600 ? 52 : 85,
                                 pressure: .nominal, watts: 32, source: .die, power: .battery)
            }
            sessions.finish()
            sessions.labelLast("Build with 4 jobs")
        }
        sessions.start(at: referenceDate.addingTimeInterval(-120))
        for seconds in stride(from: -120.0, through: 0, by: 10) {
            sessions.observe(at: referenceDate.addingTimeInterval(seconds), celsius: seconds == -120 ? 54 : 93,
                             pressure: seconds < -60 ? .serious : .nominal, watts: 45, source: .die, power: .charging)
        }
        if !recording { sessions.finish() }
        if comparison || history { sessions.labelLast("Build with 8 jobs") }
        return Monitor(sensors: source.sensors, cpuLoad: source.cpuLoad, thermalState: .nominal,
                       history: source.history, fans: source.fans, systemPower: 45, gpuPower: 10,
                       dailyPeak: source.dailyPeak, heatActivity: source.heatActivity, episodes: source.episodes,
                       powerSource: source.powerSource, sessions: sessions, sampledAt: referenceDate)
    }

    /// The redesign spec's "Burning" sample, read `age` seconds ago; `sampled` false leaves the process list unsampled.
    static func burning(age: TimeInterval = 0, sampled: Bool = true, recording: Bool = false) -> Monitor {
        let read = referenceDate.addingTimeInterval(-age)
        let history = (0..<30).map { index -> TimedValue in
            let t = Double(index) / 29
            let eased: Double = t * t * (3 - 2 * t)
            let value: Double = index == 29 ? 97 : 66 + 31 * eased + sin(Double(index) * 1.9)
            return TimedValue(date: read.addingTimeInterval(Double(index - 29) * 6), value: value)
        }
        let offsets: [(String, Double)] = [
            ("gas gauge battery", 58), ("PMU tdie2", 84), ("PMU tdie3", 93), ("PMU tdie5", 79), ("PMU tdie6", 97),
            ("PMU tdie9", 88), ("PMU tdev1", 75), ("SOC MTR Temp Sensor0", 70), ("NAND CH0 temp", 65),
        ]
        let processes = [("Xcode", 298.0), ("swift-frontend", 230), ("Google Chrome", 86), ("Music", 43), ("Slack", 19)]
            .map { ProcessLoad(name: $0.0, percent: $0.1) }
        var episodes = HeatEpisodeRecorder()
        for seconds in stride(from: -360.0, through: 0, by: 10) {
            episodes.observe(at: read.addingTimeInterval(seconds), celsius: seconds == -180 ? 99 : 95, pressure: .serious,
                             systemWatts: 52, gpuWatts: 12, activity: HeatActivity(process: processes[0], date: read.addingTimeInterval(seconds)))
        }
        var sessions = ThermalSessions()
        sessions.start(at: read.addingTimeInterval(-1_080))
        for seconds in stride(from: -1_080.0, through: 0, by: 10) {
            sessions.observe(at: read.addingTimeInterval(seconds), celsius: 99, pressure: .serious, watts: 45)
        }
        if !recording { sessions.finish() }
        return Monitor(
            sensors: offsets.enumerated().map { SensorReading(id: $0.offset, name: $0.element.0, celsius: $0.element.1) },
            cpuLoad: 0.97, thermalState: .serious, history: history, processes: sampled ? processes : [],
            fans: [FanReading(id: 1, rpm: 5600, minimum: 1350, maximum: 5900), FanReading(id: 2, rpm: 5800, minimum: 1350, maximum: 5900)],
            systemPower: 52, gpuPower: 12,
            dailyPeak: DailyPeak(celsius: 99, date: read.addingTimeInterval(-180), culprit: "Xcode"),
            episodes: episodes, powerSource: PowerSourceReading(state: .charging, adapterWatts: 96), sessions: sessions,
            sampledAt: read, processState: sampled ? nil : .loading)
    }

    /// The redesign spec's "Building" sample on a Mac with this many cores, read `age` seconds ago.
    /// Without clusters the cores are named CPU1 and up, as on a Mac that does not report them.
    static func building(performance: Int = 6, efficiency: Int = 6, clusters: Bool = true, age: TimeInterval = 0, sampled: Bool = true) -> Monitor {
        let read = referenceDate.addingTimeInterval(-age)
        // The spec stretches its twelve sample loads over other core counts the same way.
        func stretched(_ loads: [Double], to count: Int) -> [Double] {
            (0..<count).map { index in
                let place: Double = count == 1 ? 0 : Double(index) / Double(count - 1) * Double(loads.count - 1)
                let low = Int(place), high = min(loads.count - 1, low + 1)
                return (loads[low] + (loads[high] - loads[low]) * (place - Double(low))).rounded() / 100
            }
        }
        let usage = stretched([96, 94, 91, 90, 88, 86], to: performance) + stretched([84, 82, 80, 78, 74, 70], to: efficiency)
        let cores = usage.enumerated().map { index, usage -> CoreLoad in
            let fast = index < performance
            let name = clusters ? (fast ? "P\(index + 1)" : "E\(index - performance + 1)") : "CPU\(index + 1)"
            return CoreLoad(name: name, cluster: clusters ? (fast ? .performance : .efficiency) : nil, usage: usage)
        }
        let total: Double = usage.reduce(0, +)
        let scale: Double = Double(usage.count) / 12
        let processes = [("Xcode", 262.0), ("swift-frontend", 214), ("Google Chrome", 71), ("Music", 12), ("Slack", 9)]
            .map { ProcessLoad(name: $0.0, percent: ($0.1 * scale).rounded()) }
        let listed: Double = processes.map(\.percent).reduce(0, +)
        let load: Double = total / Double(usage.count)
        let history = (0..<30).map { index -> TimedValue in
            let t = Double(index) / 29
            let eased: Double = t * t * (3 - 2 * t)
            let value: Double = index == 29 ? load * 100 : load * 100 - 36 + 36 * eased + 2 * sin(Double(index) * 1.9)
            return TimedValue(date: read.addingTimeInterval(Double(index - 29) * 6), value: value)
        }
        return Monitor(
            sensors: [SensorReading(id: 0, name: "PMU tdie6", celsius: 84)], cpuLoad: load, thermalState: .fair, history: [],
            coreLoads: cores, loadHistory: history, processes: sampled ? processes : [],
            hiddenLoad: sampled ? max(0, total * 100 - listed) : nil,
            sampledAt: read, processState: sampled ? nil : .loading)
    }

    /// The redesign spec's memory sample: 36 GB installed, 31.4 in use at warn. `used` sets another level, and `apps` how many are listed.
    static func tank(used: Double? = nil, pressure: MemoryPressure = .warn, installed: Double = 36, apps: Int = 10,
                     age: TimeInterval = 0, appState: ReadingState? = nil) -> Monitor {
        let gigabyte = 1_073_741_824.0
        func bytes(_ gigabytes: Double) -> UInt64 { UInt64(max(0, gigabytes) * gigabyte) }
        let read = referenceDate.addingTimeInterval(-age)
        let inUse: Double = used ?? 31.4 * installed / 36
        let part: Double = inUse / 31.4
        let cached: Double = min(3.1 * installed / 36, installed - inUse)
        let memory = MemoryReading(total: bytes(installed), app: bytes(19.8 * part), wired: bytes(4.6 * part), compressed: bytes(7 * part),
                                   cached: bytes(cached), free: bytes(installed - inUse - cached), swapUsed: bytes(3.4), pressure: pressure)
        let percent: Double = inUse / installed * 100
        let history = (0..<30).map { index -> TimedValue in
            let t = Double(index) / 29
            let eased: Double = t * t * (3 - 2 * t)
            return TimedValue(date: read.addingTimeInterval(Double(index - 29) * 6), value: max(0, percent - 7 + 7 * eased))
        }
        let sample: [(String, Double)] = [("Xcode", 6.8), ("Google Chrome", 5.9), ("Simulator", 3.2), ("Slack", 1.9), ("Figma", 1.7),
                                          ("Docker", 1.6), ("Music", 0.9), ("Mail", 0.7), ("Safari", 0.6), ("Finder", 0.4)]
        let listed = sample.prefix(apps).map { AppMemory(name: $0.0, bytes: bytes($0.1 * installed / 36)) }
        return Monitor(sensors: [], cpuLoad: 0.4, thermalState: .nominal, history: [], memory: memory, memoryHistory: history,
                       appMemory: listed, sampledAt: read, appMemoryState: appState)
    }

    static func firstReading() -> Monitor {
        Monitor(sensors: [], cpuLoad: nil, thermalState: .nominal, history: [], sampledAt: referenceDate,
                temperatureState: .loading, memoryState: .loading, processState: .loading, appMemoryState: .loading, fanState: .loading)
    }

    /// Everything but the temperature, which is `state`.
    static func withoutTemperature(_ state: ReadingState) -> Monitor {
        let source = burning()
        return Monitor(sensors: source.sensors.filter { !$0.name.hasPrefix("PMU") }, cpuLoad: source.cpuLoad, thermalState: .fair, history: [],
                       processes: source.processes, fans: source.fans, systemPower: 52, gpuPower: 12,
                       powerSource: source.powerSource, sampledAt: referenceDate, temperatureState: state)
    }

    static func lowTemperatureCritical() -> Monitor { make(peak: 45, load: 0.2, state: .critical, memoryUsed: 0.93, pressure: .normal) }

    static func missingTemperatureCritical() -> Monitor {
        Monitor(sensors: [], cpuLoad: 0.1, thermalState: .critical, history: [], sampledAt: referenceDate)
    }

    static func stale() -> Monitor {
        let old = referenceDate.addingTimeInterval(-240)
        return Monitor(sensors: [SensorReading(id: 0, name: "PMU tdie1", celsius: 60)], cpuLoad: 0.4, thermalState: .nominal, history: [TimedValue(date: old, value: 60)], sampledAt: old)
    }

    static func largeMachine() -> Monitor {
        let cores = (1...32).map { CoreLoad(name: "P\($0)", cluster: .performance, usage: 0.5) }
            + (1...16).map { CoreLoad(name: "E\($0)", cluster: .efficiency, usage: 0.5) }
        return Monitor(sensors: [SensorReading(id: 0, name: "An unknown sensor with a long name", celsius: 40)], cpuLoad: 0.5, thermalState: .nominal, history: [], coreLoads: cores,
                       processes: [ProcessLoad(name: "A long application name sharing prefix Alpha", percent: 250), ProcessLoad(name: "A long application name sharing prefix Beta", percent: 125)],
                       fans: [FanReading(id: 1, rpm: 10_000, minimum: 0, maximum: 20_000)],
                       dailyPeak: DailyPeak(celsius: 104, date: referenceDate.addingTimeInterval(-600), culprit: "swift-frontend-with-a-long-name"), sampledAt: referenceDate)
    }

    static func make(peak: Double, load: Double, state: ProcessInfo.ThermalState, memoryUsed: Double, pressure: MemoryPressure) -> Monitor {
        let names = ["PMU tdie6", "PMU tdie3", "PMU tdie9", "PMU tdie2", "PMU tdie5", "PMU tdev1", "SOC MTR Temp Sensor0", "NAND CH0 temp", "gas gauge battery"]
        let sensors = names.enumerated().map { index, name in
            SensorReading(id: index, name: name, celsius: peak - Double(index) * (peak > 80 ? 4.5 : 1.4))
        }
        let now = referenceDate
        let count = 30
        let step = Monitor.historyWindow / Double(count)
        let curve = (0..<count).map { index -> Double in
            let t = Double(index) / Double(count)
            return (1 - t) * (1 - t)
        }
        let dates = (0..<count).map { now.addingTimeInterval(Double($0 - count + 1) * step) }
        let history = (0..<count).map { index in
            TimedValue(date: dates[index], value: peak - 28 * curve[index] + 1.5 * sin(Double(index)))
        }
        let loadHistory = (0..<count).map { index in
            TimedValue(date: dates[index], value: max(0, min(100, load * 100 - 60 * load * curve[index] + 6 * sin(Double(index) * 1.7))))
        }
        let coreLoads = (1...6).map { CoreLoad(name: "P\($0)", cluster: .performance, usage: min(1, max(0, load + 0.015 * (3.5 - Double($0))))) }
            + (1...6).map { CoreLoad(name: "E\($0)", cluster: .efficiency, usage: min(1, max(0, load + 0.015 * (3.5 - Double($0))))) }
        let totalLoad = coreLoads.map(\.usage).reduce(0, +) / Double(coreLoads.count)
        let processes = [("Xcode", 3.1), ("swift-frontend", 2.4), ("Google Chrome", 0.9), ("Music", 0.45), ("Slack", 0.2), ("Finder", 0.04)]
            .map { ProcessLoad(name: $0.0, percent: $0.1 * totalLoad * 100) }
        let gigabyte = 1_073_741_824.0
        let total = UInt64(16 * gigabyte)
        let used = 16 * memoryUsed
        let memory = MemoryReading(
            total: total,
            app: UInt64(used * 0.62 * gigabyte),
            wired: UInt64(used * 0.22 * gigabyte),
            compressed: UInt64(used * 0.16 * gigabyte),
            cached: UInt64((16 - used) * 0.7 * gigabyte),
            free: UInt64((16 - used) * 0.3 * gigabyte),
            swapUsed: memoryUsed > 0.9 ? UInt64(6.2 * gigabyte) : 0,
            pressure: pressure
        )
        let memoryHistory = (0..<count).map { index in
            TimedValue(date: dates[index], value: memoryUsed * 100 - 9 * memoryUsed * curve[index] + 0.8 * sin(Double(index) * 0.9))
        }
        let appMemory = [("Xcode", 0.21), ("Google Chrome", 0.16), ("Simulator", 0.09), ("Slack", 0.05), ("Music", 0.02), ("Finder", 0.01)]
            .map { AppMemory(name: $0.0, bytes: UInt64($0.1 * memoryUsed * 1.6 * 16 * gigabyte)) }
        // Typed steps: older Swift compilers time out type-checking this inline in the Monitor call.
        let fanSpecs: [(id: Int, low: Double, high: Double)] = [(1, 1350, 5349), (2, 1458, 5777)]
        let fans: [FanReading] = fanSpecs.map { spec in
            let fraction: Double = load > 0.5 ? 0.9 - Double(spec.id) * 0.05 : 0.02
            return FanReading(id: spec.id, rpm: spec.low + (spec.high - spec.low) * fraction, minimum: spec.low, maximum: spec.high)
        }
        let hiddenLoad = max(0, totalLoad * 12 * 100 - processes.map(\.percent).reduce(0, +))
        return Monitor(
            sensors: sensors,
            cpuLoad: totalLoad,
            thermalState: state,
            history: history,
            coreLoads: coreLoads,
            loadHistory: loadHistory,
            processes: processes,
            hiddenLoad: hiddenLoad,
            memory: memory,
            memoryHistory: memoryHistory,
            appMemory: appMemory,
            fans: fans,
            systemPower: 6 + 52 * load,
            gpuPower: 1.5 + 21 * load,
            dailyPeak: DailyPeak(celsius: peak + 3, date: now.addingTimeInterval(-5_400), culprit: load > 0.5 ? "xcodebuild" : "Google Chrome"),
            heatActivity: HeatActivity(process: processes.first, date: now)
        )
    }
}

#Preview("Heat, cool") { PopoverView(monitor: PreviewMonitors.cool(), pinnedBoard: .heat) }
#Preview("Heat, hot") { PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: .heat) }
#Preview("Heat, burning") { PopoverView(monitor: PreviewMonitors.burning(), pinnedBoard: .heat) }
#Preview("CPU, cool") { PopoverView(monitor: PreviewMonitors.cool(), pinnedBoard: .cpu) }
#Preview("CPU, hot") { PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: .cpu) }
#Preview("RAM, cool") { PopoverView(monitor: PreviewMonitors.cool(), pinnedBoard: .ram) }
#Preview("RAM, hot") { PopoverView(monitor: PreviewMonitors.hot(), pinnedBoard: .ram) }
#Preview("No sensors") { PopoverView(monitor: PreviewMonitors.noSensors(), pinnedBoard: .heat) }
#Preview("Update available") { PopoverView(monitor: PreviewMonitors.cool(), updater: Updater(previewing: "0.3.0"), pinnedBoard: .heat) }
