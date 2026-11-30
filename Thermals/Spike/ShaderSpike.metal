// Feasibility spike for #91. Not product code.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1));
    float d = hash21(i + float2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static float fbm(float2 p) {
    float sum = 0;
    float amplitude = 0.5;
    for (int octave = 0; octave < 4; octave++) {
        sum += amplitude * valueNoise(p);
        p = p * 2.03 + float2(17.1, 9.2);
        amplitude *= 0.5;
    }
    return sum;
}

// Red rises with x, green with y, blue reads the float array along x.
[[ stitchable ]] half4 probe(float2 position, half4 color, float2 size, device const float *values, int count) {
    float2 uv = position / size;
    int index = clamp(int(uv.x * float(count)), 0, count - 1);
    return half4(half(uv.x), half(uv.y), half(values[index]), 1);
}

// sources: (x, y, radius, strength) in unit space. rects: (x, y, width, height) in points.
[[ stitchable ]] half4 field(float2 position, half4 color, float2 size, float time,
                             device const float *sources, int sourceCount, device const float *rects, int rectCount) {
    float2 uv = position / size;
    float aspect = size.y / size.x;
    float n = fbm(uv * float2(4, 4 * aspect) + float2(0, -time * 0.25));
    float heat = 0;
    for (int i = 0; i + 3 < sourceCount; i += 4) {
        float2 delta = (uv - float2(sources[i], sources[i + 1])) * float2(1, aspect);
        float radius = sources[i + 2];
        heat += sources[i + 3] * exp(-dot(delta, delta) / (radius * radius));
    }
    float shade = 1;
    for (int i = 0; i + 3 < rectCount; i += 4) {
        float2 low = float2(rects[i], rects[i + 1]);
        float2 high = low + float2(rects[i + 2], rects[i + 3]);
        if (all(position >= low) && all(position <= high)) { shade = 0.35; }
    }
    float v = saturate(heat * (0.5 + n));
    half3 cold = half3(0.04, 0.07, 0.18);
    half3 hot = half3(1.0, 0.45, 0.10);
    return half4(mix(cold, hot, half(v)) * half(shade), 1);
}

// Swaps red and blue and shears rows, so shaded red text reads blue.
[[ stitchable ]] half4 swapChannels(float2 position, SwiftUI::Layer layer, float time) {
    float2 offset = float2(sin(position.y / 6.0 + time) * 2.0, 0);
    return layer.sample(position + offset).bgra;
}

[[ stitchable ]] float2 shift(float2 position, float2 offset) {
    return position - offset;
}
