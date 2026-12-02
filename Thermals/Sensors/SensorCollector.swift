import Foundation

struct SensorSample: Sendable {
    let date: Date
    var sensors: [SensorReading] = []
    var thermalState = ProcessInfo.ThermalState.nominal
    var memory: MemoryReading?
    var fans: [FanReading]?
    var systemPower: Double?
    var powerSource: PowerSourceReading?
    var gpuPower: Double?
    var ticks: [CPUTicks]?
    var cores: [CoreInfo] = []
    var elapsed: TimeInterval?

    var observationSeconds: TimeInterval { elapsed ?? date.timeIntervalSinceReferenceDate }

    private static let origin = ContinuousClock.now
    static var elapsedNow: TimeInterval {
        let duration = origin.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }
}

actor SensorCollector {
    private lazy var temperatures = HIDTemperatureReader()
    private lazy var smc = SMCReader()
    private lazy var gpu = GPUPowerReader()
    private lazy var cores = CoreLayout.read()
    private var gpuMeter = GPUPowerMeter()

    func sample() -> SensorSample {
        let trace = PerformanceTrace.signpost.beginInterval("Collect sensors")
        defer { PerformanceTrace.signpost.endInterval("Collect sensors", trace) }
        let date = Date.now
        let elapsed = SensorSample.elapsedNow
        let sensors = TemperatureSensors.byName(TemperatureSensors.usable(temperatures?.read() ?? []))
        let thermalState = ProcessInfo.processInfo.thermalState
        let memory = MemoryStats.read()
        let fans = smc?.fans()
        let systemPower = smc?.systemPower()
        let powerSource = PowerSourceReading.read()
        let gpuPower = gpu?.sample().flatMap { gpuMeter.watts($0) }
        return SensorSample(date: date, sensors: sensors, thermalState: thermalState, memory: memory,
                            fans: fans, systemPower: systemPower, powerSource: powerSource,
                            gpuPower: gpuPower, ticks: CPULoad.sample(), cores: cores, elapsed: elapsed)
    }
}
