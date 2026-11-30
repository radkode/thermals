// The Updraft fields, ported from the fragment shader in docs/redesign/updraft.html.
// SwiftUI gives `position` in points with y down; the figures are written with y up, as the spec is.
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
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), u.x), mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), u.x), u.y);
}

static float fbm3(float2 p) {
    float amplitude = 0.55;
    float sum = 0;
    for (int octave = 0; octave < 3; octave++) {
        sum += amplitude * valueNoise(p);
        p = p * 1.9 + float2(11.3, 4.7);
        amplitude *= 0.45;
    }
    return sum;
}

static float2 warpAt(float2 p, float tm) {
    float2 q = float2(p.x * 0.0105, p.y * 0.0085 - tm * 0.42);
    return float2(fbm3(q * 1.3 + float2(0, tm * 0.08)), fbm3(q * 1.3 + float2(5.2, 1.3 - tm * 0.06))) - 0.5;
}

// Any ramp in the tokens. stops: position, red, green, blue each.
static float3 ramp(float t, device const float *stops, int count) {
    if (count < 4) { return float3(0); }
    t = saturate(t);
    float lowAt = stops[0];
    float3 low = float3(stops[1], stops[2], stops[3]);
    for (int i = 4; i + 3 < count; i += 4) {
        float3 high = float3(stops[i + 1], stops[i + 2], stops[i + 3]);
        if (t <= stops[i]) { return mix(low, high, saturate((t - lowAt) / max(stops[i] - lowAt, 1e-5))); }
        lowAt = stops[i];
        low = high;
    }
    return low;
}

// How much of the field is left at a point. zones: minX, minY, maxX, maxY, strength each, y down.
static float calm(float2 position, device const float *zones, int count) {
    float remaining = 1;
    for (int i = 0; i + 4 < count; i += 5) {
        float2 low = float2(zones[i], zones[i + 1]);
        float2 high = float2(zones[i + 2], zones[i + 3]);
        if (high.x <= low.x) { continue; }
        float2 q = abs(position - (low + high) * 0.5) - (high - low) * 0.5;
        float distance = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
        remaining *= mix(1.0, zones[i + 4], 1.0 - smoothstep(-4.0, 26.0, distance));
    }
    return remaining;
}

// Every figure ends the same way: dim, drain, compress, grain.
static half4 finish(float3 color, float3 ground, float dim, float saturation, float2 position, float time) {
    float3 luma = float3(0.3, 0.5, 0.2);
    color = mix(ground, color, dim);
    color = mix(float3(dot(color, luma)), color, saturation);
    color = color / (1.0 + 0.55 * dot(color, luma));
    color += (hash21(position * 2.0 + fract(time) * 61.0) - 0.5) * 0.012;
    return half4(half3(saturate(color)), 1);
}

// The columns that rise from each source and lean into the axis. sources: x, y, half width, weight each.
static float envelope(float2 p, float2 size, float vigor, float tm, device const float *sources, int count) {
    float axis = size.x * 0.5;
    float total = 0;
    for (int i = 0; i + 3 < count; i += 4) {
        float2 origin = float2(sources[i], sources[i + 1]);
        float weight = sources[i + 3];
        float dy = p.y - origin.y;
        if (weight <= 0 || dy < 0) { continue; }
        float h = dy / max(1.0, size.y - origin.y);
        float sway = (valueNoise(float2(h * 2.4 - tm * 0.32, float(i / 4) * 7.3 + 2.0)) - 0.5) * (26.0 + 96.0 * vigor) * smoothstep(0.0, 0.75, h);
        float center = mix(origin.x, axis, smoothstep(0.0, 0.5, h)) + sway;
        float width = sources[i + 2] * (1.0 - 0.32 * smoothstep(0.0, 0.07, h)) + (16.0 + 78.0 * vigor) * pow(h, 0.85) + 4.0;
        float dx = (p.x - center) / width;
        total += exp(-dx * dx * 1.7) * smoothstep(0.0, 20.0, dy) * weight * (1.0 - 0.5 * h);
    }
    return total;
}

static float threads(float2 p, float2 size, float vigor, float tm) {
    float2 warp = warpAt(p, tm);
    float bend = (8.0 + 74.0 * vigor) * smoothstep(0.12, 0.7, p.y / size.y);
    float2 q = float2((p.x + warp.x * bend) * 0.15, p.y * 0.0058 - tm * 0.9 + warp.y * 0.5);
    float first = 1.0 - abs(2.0 * valueNoise(q) - 1.0);
    float second = 1.0 - abs(2.0 * valueNoise(q * 2.3 + 7.1) - 1.0);
    return pow(first, 9.0) + 0.55 * pow(second, 13.0);
}

// HEAT: warm threads rise from the sources. `time` is the field clock, already scaled by vigor.
[[ stitchable ]] half4 updraftHeat(float2 position, half4 color, float4 bounds, float time, float level, float vigor,
                                   float dim, float saturation, float3 ground,
                                   device const float *stops, int stopCount,
                                   device const float *sources, int sourceCount,
                                   device const float *zones, int zoneCount) {
    float2 size = bounds.zw;
    float2 local = position - bounds.xy;
    float2 p = float2(local.x, size.y - local.y);
    float rise = p.y / size.y;
    float3 hot = ramp(level - 0.26 * rise, stops, stopCount);
    float gain = (0.34 + 0.66 * vigor) * (1.0 - 0.62 * smoothstep(0.9, 0.985, rise)) * calm(local, zones, zoneCount);
    float columns = envelope(p, size, vigor, time, sources, sourceCount);
    float3 lit = ground + hot * columns * (threads(p, size, vigor, time) * 1.5 + 0.035) * gain;
    return finish(lit, ground, dim, saturation, local, time);
}
