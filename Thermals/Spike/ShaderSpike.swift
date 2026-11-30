// Feasibility spike for #91. Not product code.
import SwiftUI

enum ShaderSpike {
    static let size = CGSize(width: 400, height: 780)

    static func sources(_ count: Int) -> [Float] {
        (0..<count).flatMap { index -> [Float] in
            let t = Float(index)
            return [0.5 + 0.42 * sin(t * 1.7), 0.5 + 0.45 * cos(t * 2.3), 0.05 + 0.01 * Float(index % 5), 0.35 + 0.05 * Float(index % 4)]
        }
    }

    static func rects(_ count: Int) -> [Float] {
        (0..<count).flatMap { index -> [Float] in [16, 24 + 52 * Float(index), 368, 36] }
    }

    static func descending(_ count: Int) -> [Float] {
        (0..<count).map { 1 - Float($0) / Float(count - 1) }
    }
}

struct ShaderProbeView: View {
    var count = 128
    var size = CGSize(width: 128, height: 64)

    var body: some View {
        Rectangle()
            .colorEffect(ShaderLibrary.probe(.float2(size), .floatArray(ShaderSpike.descending(count))))
            .frame(width: size.width, height: size.height)
    }
}

struct ShaderFieldBackground: View {
    var time: Double
    var sourceCount = 32
    var rectCount = 14
    var size = ShaderSpike.size
    var dithers: Bool?

    var body: some View {
        Rectangle().colorEffect(shader).frame(width: size.width, height: size.height)
    }

    private var shader: Shader {
        var shader = ShaderLibrary.field(
            .float2(size), .float(time),
            .floatArray(ShaderSpike.sources(sourceCount)), .floatArray(ShaderSpike.rects(rectCount)))
        if let dithers { shader.dithersColor = dithers }
        return shader
    }
}

struct ShaderRows: View {
    var count = 14

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(0..<count, id: \.self) { index in
                Text("ROW \(index) 71.4")
                    .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 368, height: 36, alignment: .leading)
                    .offset(x: 16, y: 24 + 52 * CGFloat(index))
            }
        }
        .frame(width: ShaderSpike.size.width, height: ShaderSpike.size.height)
    }
}

struct ShaderFieldView: View {
    var time: Double

    var body: some View {
        ZStack {
            ShaderFieldBackground(time: time)
            ShaderRows()
        }
    }
}

struct ShaderTextView: View {
    enum Effect { case none, layer, distortion }
    var effect: Effect

    var body: some View {
        let text = Text("THERMALS 88").font(.system(size: 28, weight: .bold)).foregroundStyle(Color(red: 1, green: 0, blue: 0))
        Group {
            switch effect {
            case .none: text
            case .layer: text.layerEffect(ShaderLibrary.swapChannels(.float(0)), maxSampleOffset: CGSize(width: 4, height: 0))
            case .distortion: text.distortionEffect(ShaderLibrary.shift(.float2(CGSize(width: 12, height: 0))), maxSampleOffset: CGSize(width: 12, height: 0))
            }
        }
        .frame(width: 240, height: 48)
        .background(.black)
    }
}

@MainActor final class ShaderSpikeCounter {
    var ticks = 0
}

struct AnimatedShaderFieldView: View {
    enum Content { case fieldAndText, fieldBehindStaticText, plainFillBehindStaticText }
    var framesPerSecond: Double
    var paused: Bool
    var counter: ShaderSpikeCounter
    var start = Date.now
    var content = Content.fieldAndText

    var body: some View {
        let schedule = AnimationTimelineSchedule(minimumInterval: 1.0 / framesPerSecond, paused: paused)
        switch content {
        case .fieldAndText:
            TimelineView(schedule) { context in
                let _ = counter.ticks += 1
                ShaderFieldView(time: context.date.timeIntervalSince(start))
            }
        case .fieldBehindStaticText:
            ZStack {
                TimelineView(schedule) { context in
                    let _ = counter.ticks += 1
                    ShaderFieldBackground(time: context.date.timeIntervalSince(start))
                }
                ShaderRows()
            }
        case .plainFillBehindStaticText:
            ZStack {
                TimelineView(schedule) { context in
                    let _ = counter.ticks += 1
                    let time = context.date.timeIntervalSince(start)
                    Rectangle().fill(Color(hue: (time / 4).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.4))
                        .frame(width: ShaderSpike.size.width, height: ShaderSpike.size.height)
                }
                ShaderRows()
            }
        }
    }
}
