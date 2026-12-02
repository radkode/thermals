import Foundation
import IOKit
import Metal

@main struct GPUProbe {
    static func main() throws {
        if CommandLine.arguments.contains("--load") {
            try load()
            return
        }

        let gpu = GPUPowerReader()
        let hid = HIDTemperatureReader()
        var power = GPUPowerMeter()
        let accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        defer { if accelerator != 0 { IOObjectRelease(accelerator) } }
        let keys = ["Device Utilization %", "Renderer Utilization %", "Tiler Utilization %", "GPU Activity(%)"]
        for _ in 0..<22 {
            let watts = gpu?.sample().flatMap { power.watts($0) }
            let statistics = accelerator == 0 ? nil : IORegistryEntryCreateCFProperty(
                accelerator, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? [String: Any]
            let utilization = keys.compactMap { key in (statistics?[key] as? Int).map { "\(key)=\($0)" } }
            let temperatures = TemperatureSensors.usable(hid?.read() ?? []).filter {
                $0.name.localizedCaseInsensitiveContains("GPU")
            }.map { "\($0.name)=\(String(format: "%.1f", $0.celsius))°C" }
            let measuredWatts = watts.map { String(format: "%.3f", $0) } ?? "unavailable"
            print("\(Int(Date.now.timeIntervalSince1970)) watts=\(measuredWatts) \(utilization.joined(separator: ", ")) GPU HID=\(temperatures.joined(separator: ", "))")
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private static func load() throws {
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void loadGPU(device float *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {
            float x = float(i + 1);
            for (uint j = 0; j < 256; ++j) { x = cos(x * 0.99f + float(j)); }
            out[i] = x;
        }
        """
        let count = 262144
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let output = device.makeBuffer(length: count * MemoryLayout<Float>.stride),
              let kernel = try device.makeLibrary(source: source, options: nil).makeFunction(name: "loadGPU")
        else { throw CocoaError(.featureUnsupported) }
        let pipeline = try device.makeComputePipelineState(function: kernel)
        let end = ContinuousClock.now + .seconds(14)
        var completed = 0
        while ContinuousClock.now < end && ProcessInfo.processInfo.thermalState == .nominal {
            guard let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder()
            else { throw CocoaError(.featureUnsupported) }
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(output, offset: 0, index: 0)
            encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            if let error = command.error { throw error }
            completed += 1
        }
        print("Completed GPU dispatches: \(completed)")
    }
}
