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
    float gain = (0.62 + 0.38 * vigor) * (1.0 - 0.62 * smoothstep(0.9, 0.985, rise)) * calm(local, zones, zoneCount);
    float columns = envelope(p, size, vigor, time, sources, sourceCount);
    float3 lit = ground + hot * columns * (threads(p, size, vigor, time) * 1.5 + 0.035) * gain;
    return finish(lit, ground, dim, saturation, local, time);
}

// Straight runs between kinks, the way a discharge channel breaks.
static float angularNoise(float x, float seed, float t) {
    float i = floor(x);
    return mix(valueNoise(float2(i * 1.31 + seed, t)), valueNoise(float2((i + 1.0) * 1.31 + seed, t)), fract(x)) - 0.5;
}

static float kink(float x, float seed, float t) {
    return angularNoise(x / 26.0, seed, t) * 26.0 + angularNoise(x / 9.0, seed + 17.0, t * 1.7) * 10.0
        + angularNoise(x / 3.5, seed + 31.0, t * 2.3) * 3.2;
}

// CPU: a bolt climbs from every core, they join into one channel and strike the reading.
// `churn` and `travel` are `seconds` weighted by vigor and by each core's load, added up as time passes.
// Where the spec multiplies time by a speed, these take its place, so a new reading never makes the bolts jump.
[[ stitchable ]] half4 updraftStorm(float2 position, half4 color, float4 bounds, float seconds, float churn, float vigor,
                                    float dim, float saturation, float3 ground, float strike, float fan,
                                    device const float *stops, int stopCount,
                                    device const float *sources, int sourceCount,
                                    device const float *travel, int travelCount,
                                    device const float *zones, int zoneCount) {
    float2 size = bounds.zw;
    float2 local = position - bounds.xy;
    float2 p = float2(local.x, size.y - local.y);
    float axis = size.x * 0.5;
    float crawl = 0.7 * seconds + 2.8 * churn;
    float below = 1.0 - smoothstep(strike - 7.0, strike + 3.0, p.y);
    float3 charge = ramp(vigor, stops, stopCount);
    float3 corona = ramp(0, stops, stopCount);
    float3 lit = float3(0);

    if (below > 0.0 && sourceCount >= 4) {
        float trunk = kink(p.y, 71.0, crawl) * 1.05;
        float cores = float(sourceCount / 4);
        for (int i = 0; i + 3 < sourceCount; i += 4) {
            float index = float(i / 4);
            float2 origin = float2(sources[i], sources[i + 1]);
            float dy = p.y - origin.y;
            if (sources[i + 3] <= 0.0 || dy < 0.0) { continue; }
            float load = saturate(sources[i + 3]);
            float rise = dy / fan;
            float joined = smoothstep(0.0, 0.82, rise);
            float path = mix(origin.x, axis, joined);
            // A bolt strays about 20 points from its path and its light is gone 50 points out.
            if (abs(p.x - path) > 80.0) { continue; }
            float own = rise < 0.82 ? kink(p.y, index * 13.0 + 5.0, crawl * 1.2) * 0.6 * smoothstep(0.0, 0.1, rise) : 0.0;
            float x = path + mix(own, trunk, smoothstep(0.4, 0.82, rise));
            float d = abs(p.x - x);
            // Current surges up the channel, faster from busier cores.
            float carried = i / 4 < travelCount ? travel[i / 4] : 0.0;
            float surge = pow(0.5 + 0.5 * sin(dy * 0.05 - (3.0 * seconds + 7.0 * carried) + index * 1.9), 6.0);
            float flicker = (0.8 + 0.2 * valueNoise(float2(seconds * 8.0, index * 3.0))) * (1.0 + 1.1 * surge);
            // Joined, the channel carries the same total whatever the core count. The spec leaves its glow out of that,
            // so `halo` holds the glow at what the spec draws for twelve cores.
            float share = 1.0 - (1.0 - 2.16 / max(1.0, cores)) * joined;
            float halo = 0.05 * 12.0 / max(1.0, cores) * joined;
            // A twig splits off each bolt and dies away.
            float beat = seconds * 1.4 + index * 0.37;
            float split = floor(beat);
            float age = 1.0 - fract(beat);
            float along = p.y - (origin.y + (0.2 + 0.55 * hash21(float2(split, index))) * fan);
            float reach = 14.0 + 20.0 * hash21(float2(split * 1.7, index + 3.0));
            float twig = 0.0;
            if (along > 0.0 && along < reach) {
                float side = hash21(float2(split, index + 9.0)) > 0.5 ? 1.0 : -1.0;
                float offset = abs(p.x - (x + side * along * 0.6 + angularNoise(p.y / 4.0, index + split, crawl) * 2.0));
                twig = exp(-offset * offset * 3.0) * (1.0 - along / reach) * age * age * 0.55 * load;
            }
            float channel = share * exp(-d * d * (2.6 - 1.4 * load - 0.8 * joined)) * (0.4 + 0.9 * load);
            float glow = exp(-d * 0.18) * load * (0.22 * share + halo);
            lit += (ramp(load, stops, stopCount) * (channel + twig) + corona * glow) * flicker * below;
            lit += exp(-d * d * 6.5) * 0.42 * load * share * below * flicker;
        }
        // Forks leave the main channel and die away.
        float foot = sources[1] + fan;
        for (int k = 0; k < 3; k++) {
            float fork = float(k);
            float beat = 1.2 * seconds + 1.6 * churn + fork * 0.41;
            float split = floor(beat);
            float age = 1.0 - fract(beat);
            float along = p.y - (foot + (0.1 + 0.6 * hash21(float2(split, fork + 2.0))) * (strike - foot));
            float reach = 34.0 + 56.0 * hash21(float2(split * 1.3, fork));
            if (along < 0.0 || along > reach) { continue; }
            float side = hash21(float2(split, fork + 9.0)) > 0.5 ? 1.0 : -1.0;
            float d = abs(p.x - (axis + trunk + side * along * 0.6 + angularNoise(p.y / 6.0, split + fork * 7.0, crawl) * 5.0));
            lit += charge * (exp(-d * d * 2.6) + exp(-d * 0.5) * 0.1) * (1.0 - along / reach) * age * age * 0.8 * smoothstep(0.15, 0.6, vigor) * below;
        }
    }
    // Where it lands.
    float2 q = (p - float2(axis + kink(strike, 71.0, crawl) * 1.05, strike)) * float2(1.0, 1.5);
    float r = length(q);
    lit += charge * (exp(-r * r * 0.02) * 0.4 + exp(-r * 0.22) * 0.3) * (0.3 + 0.9 * vigor) + exp(-r * r * 0.14) * 0.55 * vigor;
    return finish(ground + lit * calm(local, zones, zoneCount), ground, dim, saturation, local, seconds);
}

// How far the tank's surface stands from its level at `x`: a slow swell, and the slosh after a change.
// The tank and the number in it both use this, so the tint follows the surface.
static float swellAt(float x, float width, float seconds, float slosh) {
    return sin(x * 0.022 + seconds * 0.9) * 1.5 + sin(x * 0.051 - seconds * 1.4 + 1.3) * 0.8 + slosh * cos(M_PI_F * x / width);
}

static float ridge(float2 q) { return 1.0 - abs(2.0 * valueNoise(q) - 1.0); }

// Where one of the eleven bubble streams stands, how fast it climbs and whether this pressure starts it.
struct BubbleStream {
    float x;
    float spacing;
    float speed;
    float active;
};

static BubbleStream bubbleStream(int i, float width, float pressure) {
    float index = float(i);
    float h = hash21(float2(index, 1.7));
    float h2 = hash21(float2(index, 5.1));
    float threshold = i < 2 ? -1.0 : (i < 7 ? h2 * 0.42 : 0.62 + 0.3 * h2);
    BubbleStream stream;
    stream.x = width * (0.37 + 0.38 * fract(h + index * 0.618));
    stream.spacing = 24.0 + 18.0 * hash21(float2(index, 9.3));
    stream.speed = 32.0 + 36.0 * h;
    stream.active = smoothstep(threshold, threshold + 0.1, pressure);
    return stream;
}

static float bubbleIsThere(float j, float index, float pressure) {
    return step(hash21(float2(j, index * 3.1)), mix(0.22, 0.45 + 0.5 * pressure, smoothstep(0.0, 0.3, pressure)));
}

// RAM: a tank holding the installed memory, filled to what is in use. `boil` is the bubbles' own time, added up as it passes.
// `tank`, `level` and `mistTop` are heights above the foot. palette: deep, lit, then bubbles at normal, warn and critical.
[[ stitchable ]] half4 updraftTank(float2 position, half4 color, float4 bounds, float seconds, float boil, float slosh,
                                   float tank, float level, float mistTop, float pressure,
                                   float dim, float saturation, float3 ground,
                                   device const float *palette, int paletteCount,
                                   device const float *zones, int zoneCount) {
    float2 size = bounds.zw;
    float2 local = position - bounds.xy;
    float2 p = float2(local.x, size.y - local.y);
    float quiet = calm(local, zones, zoneCount);
    if (paletteCount < 15 || tank <= 0.0) { return finish(ground, ground, dim, saturation, local, seconds); }
    float3 deep = float3(palette[0], palette[1], palette[2]);
    float3 lit = float3(palette[3], palette[4], palette[5]);
    float3 clear = float3(palette[6], palette[7], palette[8]);
    float3 amber = float3(palette[9], palette[10], palette[11]);
    float3 red = float3(palette[12], palette[13], palette[14]);
    float3 ink = mix(mix(clear, amber, smoothstep(0.1, 0.4, pressure)), red, smoothstep(0.55, 1.0, pressure));
    float3 light = float3(0);

    // The surface only says how full. Besides its swell, it rings wherever a bubble breaks.
    float swell = swellAt(p.x, size.x, seconds, slosh);
    float above = p.y - (level + swell);
    float pops = 0.0;
    float rings = 0.0;
    if (abs(above) < 40.0) {
        for (int i = 0; i < 11; i++) {
            BubbleStream stream = bubbleStream(i, size.x, pressure);
            if (stream.active <= 0.0) { continue; }
            float turn = (level - boil * stream.speed) / stream.spacing;
            float j = ceil(turn);
            float fresh = j - turn;
            float there = bubbleIsThere(j, float(i), pressure) * stream.active;
            float dx = abs(p.x - stream.x);
            pops += there * exp(-fresh * 3.2) * cos(dx * 0.3 - fresh * 9.0) * exp(-dx / (8.0 + 46.0 * fresh)) * (2.6 + 3.6 * pressure);
            float e = length(float2(dx, (above - 6.0) * 4.5)) - fresh * 70.0;
            rings += there * exp(-e * e * 0.03) * exp(-fresh * 2.6);
        }
    }
    float depth = level + swell + pops - p.y;
    if (depth > 0.0) {
        float fall = exp(-depth / 120.0);
        // Light from the surface: a net of caustics near the top, shafts reaching down.
        float2 warp = warpAt(p * 1.4, seconds * 0.6);
        float first = ridge(float2(p.x * 0.021 + seconds * 0.05, p.y * 0.034 + seconds * 0.03) + warp * 0.9);
        float second = ridge(float2(p.x * 0.034 - seconds * 0.04, p.y * 0.055 - seconds * 0.02) + warp * 0.6 + 7.0);
        float caustics = pow(first * second, 2.6);
        float ray = pow(valueNoise(float2((p.x + depth * 0.42) * 0.026 + seconds * 0.06, 2.0)), 3.0) * exp(-depth / 260.0);
        light += deep * (0.35 + 0.95 * fall) * mix(0.7, 1.0, quiet) + lit * (caustics * (0.1 + 0.85 * fall) + ray * 0.55) * quiet;
        // What drives the boil glows up from the floor of the tank.
        light += ink * exp(-p.y / 120.0) * pressure * pressure * 0.34 * mix(0.5, 1.0, quiet) * (0.8 + 0.2 * valueNoise(float2(p.x * 0.02, seconds * 1.5)));
        for (int i = 0; i < 11; i++) {
            float index = float(i);
            BubbleStream stream = bubbleStream(i, size.x, pressure);
            if (stream.active <= 0.0 || abs(p.x - stream.x) > 40.0) { continue; }
            float j = floor((p.y - boil * stream.speed) / stream.spacing + 0.5);
            float y = j * stream.spacing + boil * stream.speed;
            if (y > level || y < 0.0) { continue; }
            float there = bubbleIsThere(j, index, pressure) * stream.active;
            if (there <= 0.0) { continue; }
            float rise = y / max(level, 1.0);
            float scale = hash21(float2(j * 1.3, index + 2.0));
            // A bubble swells as it climbs, zigzags, and is never round for long.
            float radius = (1.6 + 4.6 * scale * scale) * (1.0 + 0.5 * pressure) * (0.65 + 0.6 * rise);
            float2 q = p - float2(stream.x + sin(y * 0.085 + j * 1.7) * (5.0 + 8.0 * pressure) * smoothstep(0.0, 50.0, y), y);
            float wobble = 0.16 * sin(seconds * (8.0 + 6.0 * scale) + j * 2.3) * smoothstep(2.0, 5.0, radius);
            q *= float2(1.0 - wobble, 1.0 + wobble);
            float r = length(q);
            if (r > radius + 3.0) { continue; }
            float alpha = there * smoothstep(0.0, 24.0, y) * (1.0 - smoothstep(level - radius - 3.0, level - radius + 1.0, y));
            // Glass: clear in the middle, a soft rim that catches the light, one small glint.
            float t = r / radius;
            float rim = smoothstep(0.45, 1.0, t) * (1.0 - smoothstep(1.0, 1.0 + 1.6 / radius, t));
            float2 glint = q - float2(-radius * 0.4, radius * 0.42);
            float2 low = q - float2(radius * 0.35, -radius * 0.4);
            float3 glass = mix(ink, float3(1), 0.15 + 0.75 * rise);
            light += alpha * quiet * (glass * (rim * rim * 0.3 + (1.0 - smoothstep(0.9, 1.05, t)) * 0.03 + exp(-dot(low, low) * 5.0 / (radius * radius)) * 0.1)
                + exp(-dot(glint, glint) * 6.0 / (radius * radius)) * 0.34);
        }
        // Fizz: a fine, fast stream of small bubbles between the big ones.
        for (int i = 0; i < 9; i++) {
            float index = float(i);
            float h = hash21(float2(index, 21.7));
            float threshold = 0.12 + 0.5 * hash21(float2(index, 25.1));
            float active = smoothstep(threshold, threshold + 0.18, pressure);
            if (active <= 0.0) { continue; }
            float spacing = 11.0 + 8.0 * hash21(float2(index, 29.3));
            float climbed = boil * (70.0 + 60.0 * h);
            float j = floor((p.y - climbed) / spacing + 0.5);
            float y = j * spacing + climbed;
            if (y > level - 2.0 || y < 0.0 || hash21(float2(j, index * 4.3)) > 0.35 + 0.5 * pressure) { continue; }
            float x = size.x * (0.36 + 0.4 * fract(h + index * 0.618)) + sin(y * 0.11 + j * 2.1) * (2.0 + 4.0 * pressure) + (hash21(float2(j, index)) - 0.5) * 8.0;
            float radius = 0.8 + 1.1 * hash21(float2(j * 1.7, index));
            float r = length(p - float2(x, y));
            float edge = r - radius;
            light += quiet * active * mix(ink, float3(1), 0.2 + 0.7 * y / max(level, 1.0)) * smoothstep(0.0, 20.0, y)
                * (exp(-edge * edge * 3.0) * 0.2 + exp(-r * r * 1.2) * 0.05);
        }
    } else {
        float up = -depth;
        float band = 11.0;
        // The surface, seen from just above: glints, and the rings bubbles leave.
        if (up < band + 3.0) {
            float glints = pow(ridge(float2(p.x * 0.03 + seconds * 0.25, up * 0.45 - seconds * 0.2)), 5.0);
            float near = 1.0 - smoothstep(band - 1.0, band + 1.0, up);
            light += quiet * (lit * near * (0.14 + 0.45 * glints) + mix(ink, float3(1), 0.5) * rings * 0.9 * near);
            float far = up - band;
            light += quiet * float3(0.7, 0.82, 1.0) * exp(-far * far * 0.9) * 0.24;
        }
        // Cached memory hangs above the surface as mist: there until something needs the room.
        float mist = mistTop - level;
        float cloud = fbm3(float2(p.x * 0.014 - seconds * 0.05, p.y * 0.11 - seconds * 0.05));
        float wisp = pow(ridge(float2(p.x * 0.02 + cloud * 2.4, p.y * 0.03 - seconds * 0.04)), 7.0);
        light += quiet * lit * wisp * step(band, up) * (1.0 - smoothstep(mist - 14.0, mist + 2.0, up)) * (0.07 + 0.14 * exp(-up / 30.0));
    }
    // The spec leaves this line at full strength, but it can cross any row of text. It thins with the rest of the field behind
    // the large number, and almost vanishes behind small text.
    float d = abs(depth);
    light += (lit * exp(-d * 0.2) * 0.42 + exp(-d * d * 0.5) * 0.95) * quiet * smoothstep(0.0, 0.4, quiet);
    // Graduations on the tank's wall, every tenth of what is installed.
    float share = p.y / tank;
    if (share > 0.02 && share < 1.01) {
        float tick = abs(fract(share * 10.0 + 0.5) - 0.5) / 10.0 * tank;
        float reach = abs(fract(share * 2.0 + 0.5) - 0.5) < 0.02 ? 11.0 : 6.0;
        float wall = step(size.x - reach, p.x) + step(p.x, reach);
        light += float3(0.62, 0.68, 0.78) * exp(-tick * tick * 1.6) * 0.34 * wall;
    }
    return finish(ground + light, ground, dim, saturation, local, seconds);
}

// The large number where it stands in the water: tinted and bent by it. `waterline` is the level in the number's own space, y down.
// `left` and `width` place that space in the field.
[[ stitchable ]] half4 updraftSubmerged(float2 position, SwiftUI::Layer layer, float waterline, float left, float width,
                                        float seconds, float slosh, float bend, half4 tint) {
    if (position.y < waterline - swellAt(position.x - left, width, seconds, slosh)) { return layer.sample(position); }
    float2 q = float2(position.x * 0.008, position.y * (0.05 + 0.008 * sin(seconds * 1.3)));
    // The browser's turbulence stays near its midpoint, so the spec's bend moves the glyphs by about a point.
    float2 shift = (float2(valueNoise(q + 3.0), valueNoise(q + 11.0)) - 0.5) * 0.35;
    half4 glyph = layer.sample(position + shift * bend);
    return tint * glyph.a;
}
