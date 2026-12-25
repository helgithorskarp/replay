// The air above: molecules, dust and ozone around a round earth, lit by the sun.
// Three tables are made once for a picture, then the sky is a lookup.

constant float GROUND = 6360.0f, TOP = 6460.0f; // kilometres

struct AirHere { float3 molecules; float dust; float3 extinction; };

inline AirHere airAt(float height, float4 amount) {
    float thin = exp(-height / 8.0f) * amount.x, low = exp(-height / 1.2f) * amount.y;
    float ozone = max(0.0f, 1 - abs(height - 25) / 15);
    AirHere here;
    here.molecules = float3(5.802f, 13.558f, 33.1f) * 1e-3f * thin;
    here.dust = 3.996e-3f * low;
    here.extinction = here.molecules + 4.44e-3f * low
        + float3(0.650f, 1.881f, 0.085f) * 1e-3f * ozone;
    return here;
}

/// Distance to a sphere around the middle of the earth, or -1.
inline float toSphere(float r, float mu, float radius, bool nearSide) {
    float d = r * r * (mu * mu - 1) + radius * radius;
    if (d < 0) return -1;
    float s = sqrt(d);
    return nearSide ? -r * mu - s : -r * mu + s;
}

inline float2 throughPlace(float r, float mu) {
    float h = sqrt(TOP * TOP - GROUND * GROUND), rho = sqrt(max(0.0f, r * r - GROUND * GROUND));
    float d = max(0.0f, toSphere(r, mu, TOP, false));
    float least = TOP - r, most = rho + h;
    return float2((d - least) / max(1e-4f, most - least), rho / h);
}

kernel void throughTable(texture2d<float, access::write> out [[texture(0)]],
                         constant Frame& f [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float2 uv = (float2(id) + 0.5f) / float2(out.get_width(), out.get_height());
    float h = sqrt(TOP * TOP - GROUND * GROUND), rho = h * uv.y;
    float r = sqrt(rho * rho + GROUND * GROUND), least = TOP - r, most = rho + h;
    float d = least + uv.x * (most - least);
    float mu = d == 0 ? 1.0f : clamp((h * h - rho * rho - d * d) / (2 * r * d), -1.0f, 1.0f);
    float3 depth = 0;
    const int steps = 64;
    for (int n = 0; n < steps; n++) {
        float t = (n + 0.5f) / steps * d;
        float height = sqrt(r * r + t * t + 2 * r * mu * t) - GROUND;
        depth += airAt(height, f.air).extinction * d / steps;
    }
    out.write(float4(exp(-depth), 1), id);
}

inline float3 sunThrough(texture2d<float> table, float r, float mu) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float dip = -sqrt(max(0.0f, 1 - square(GROUND / r)));
    float seen = smoothstep(dip - 0.0046f, dip + 0.0046f, mu);
    return table.sample(smooth, throughPlace(r, max(mu, dip + 1e-4f)), level(0)).rgb * seen;
}

/// Light that has been scattered twice and more, as Hillaire (2020) sums it up.
kernel void againTable(texture2d<float, access::write> out [[texture(0)]],
                       texture2d<float> table [[texture(1)]],
                       constant Frame& f [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float2 uv = (float2(id) + 0.5f) / float2(out.get_width(), out.get_height());
    float muSun = uv.x * 2 - 1, r = GROUND + 0.01f + uv.y * (TOP - GROUND - 0.02f);
    float3 sun = float3(sqrt(1 - muSun * muSun), muSun, 0);
    float3 light = 0, share = 0;
    const int turns = 64, steps = 20;
    for (int k = 0; k < turns; k++) {
        float y = 1 - 2 * (k + 0.5f) / turns, a = k * 2.399963f, s = sqrt(1 - y * y);
        float3 dir = float3(s * cos(a), y, s * sin(a));
        float ground = toSphere(r, dir.y, GROUND, true);
        bool hits = ground > 0;
        float far = hits ? ground : toSphere(r, dir.y, TOP, false);
        float3 through = 1;
        for (int n = 0; n < steps; n++) {
            float step = far / steps, t = (n + 0.5f) * step;
            float3 p = float3(0, r, 0) + dir * t;
            float rp = length(p);
            AirHere here = airAt(rp - GROUND, f.air);
            float3 scatter = here.molecules + here.dust;
            float3 passed = exp(-here.extinction * step);
            float3 kept = (scatter - scatter * passed) / max(here.extinction, 1e-7f);
            light += through * kept * sunThrough(table, rp, dot(p / rp, sun)) / (4 * PI) / turns;
            share += through * kept / turns;
            through *= passed;
        }
        if (hits) {
            float3 p = normalize(float3(0, r, 0) + dir * far);
            light += through * 0.25f / PI * max(0.0f, dot(p, sun))
                * sunThrough(table, GROUND + 0.01f, dot(p, sun)) / turns;
        }
    }
    out.write(float4(light / (1 - min(share, 0.98f)), 1), id);
}

inline float2 skyPlace(float3 d) {
    float up = asin(clamp(d.y, -1.0f, 1.0f)) / (PI / 2);
    return float2(atan2(d.z, d.x) / (2 * PI) + 0.5f, 0.5f + 0.5f * sign(up) * sqrt(abs(up)));
}
inline float3 skyWay(float2 uv) {
    float s = uv.y * 2 - 1, up = sign(s) * s * s * PI / 2, a = (uv.x - 0.5f) * 2 * PI;
    return float3(cos(up) * cos(a), sin(up), cos(up) * sin(a));
}

kernel void skyTable(texture2d<float, access::write> out [[texture(0)]],
                     texture2d<float> table [[texture(1)]], texture2d<float> again [[texture(2)]],
                     constant Frame& f [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 uv = (float2(id) + 0.5f) / float2(out.get_width(), out.get_height());
    float3 dir = skyWay(uv), sun = f.sun.xyz;
    float r = GROUND + max(0.002f, f.air.z);
    float ground = toSphere(r, dir.y, GROUND, true);
    bool hits = ground > 0;
    float far = hits ? ground : toSphere(r, dir.y, TOP, false);
    float cosine = dot(dir, sun);
    float3 light = 0, through = 1;
    const int steps = 48;
    float before = 0;
    for (int n = 0; n < steps; n++) {
        float after = far * square((n + 1.0f) / steps), step = after - before;
        float3 p = float3(0, r, 0) + dir * (before + step * 0.5f);
        before = after;
        float rp = length(p), muSun = dot(p / rp, sun);
        AirHere here = airAt(rp - GROUND, f.air);
        float3 passed = exp(-here.extinction * step);
        float3 direct = sunThrough(table, rp, muSun)
            * (here.molecules * 3 / (16 * PI) * (1 + cosine * cosine)
               + here.dust * phase(cosine, 0.78f));
        float2 place = float2(muSun * 0.5f + 0.5f, (rp - GROUND) / (TOP - GROUND));
        float3 rest = again.sample(smooth, place, level(0)).rgb * (here.molecules + here.dust);
        light += through * (direct + rest) * (1 - passed) / max(here.extinction, 1e-7f);
        through *= passed;
    }
    if (hits) {
        float3 p = normalize(float3(0, r, 0) + dir * far);
        light += through * 0.12f / PI * max(0.0f, dot(p, sun)) * sunThrough(table, GROUND + 0.01f, dot(p, sun));
    }
    out.write(float4(light * f.sunlight.x, 1), id);
}

/// The colour of sunlight at 64 heights up to nine kilometres.
kernel void sunTable(device float4* out [[buffer(1)]], texture2d<float> table [[texture(1)]],
                     constant Frame& f [[buffer(0)]], uint id [[thread_position_in_grid]]) {
    float r = GROUND + max(0.002f, f.air.z) + id / 63.0f * 9.0f;
    out[id] = float4(sunThrough(table, r, f.sun.y) * f.sunlight.x, 1);
}

// MARK: Billows

/// A block of noise that repeats: soft shapes in red, crumbs in green.
inline float wrapped(float3 x, float size, uint seed) {
    float3 i = floor(x), w = x - i, u = w * w * w * (w * (w * 6 - 15) + 10);
    float sum = 0;
    for (int n = 0; n < 8; n++) {
        float3 c = float3(n & 1, (n >> 1) & 1, n >> 2);
        float3 g = hash3(fmod(i + c, size) + float(seed) * 64) * 2 - 1;
        float3 weight = mix(1 - u, u, c);
        sum += dot(g, w - c) * weight.x * weight.y * weight.z;
    }
    return sum;
}
inline float wrappedCells(float3 x, float size, uint seed) {
    float3 i = floor(x), w = x - i;
    float near = 4;
    for (int c = -1; c <= 1; c++) for (int b = -1; b <= 1; b++) for (int a = -1; a <= 1; a++) {
        float3 g = float3(a, b, c);
        float3 r = g + hash3(fmod(i + g + size, size) + float(seed) * 64) - w;
        near = min(near, dot(r, r));
    }
    return 1 - saturate(sqrt(near));
}
kernel void billows(texture3d<float, access::write> out [[texture(0)]],
                    constant uint4& slab [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    uint3 at = id + uint3(0, 0, slab.x);
    float3 p = (float3(at) + 0.5f) / float(out.get_width());
    float soft = 0, height = 1, total = 0, size = 4;
    for (int n = 0; n < 5; n++) {
        soft += height * wrapped(p * size, size, n);
        total += height; height *= 0.5f; size *= 2;
    }
    soft = saturate(soft / total * 1.1f + 0.5f);
    float round = wrappedCells(p * 4, 4, 9) * 0.625f + wrappedCells(p * 8, 8, 10) * 0.25f
        + wrappedCells(p * 16, 16, 11) * 0.125f;
    float crumbs = wrappedCells(p * 8, 8, 12) * 0.625f + wrappedCells(p * 16, 16, 13) * 0.25f
        + wrappedCells(p * 32, 32, 14) * 0.125f;
    float puffs = saturate(mix(round, 1.0f, soft) - (1 - soft) * 0.25f);
    out.write(float4(puffs, crumbs, soft, round), at);
}

// MARK: Northern lights

/// Curtains of light 100 to 300 kilometres up, as they stand over the camera.
kernel void curtains(texture2d<float, access::write> out [[texture(0)]],
                     constant Frame& f [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float2 uv = (float2(id) + 0.5f) / float2(out.get_width(), out.get_height());
    float3 dir = skyWay(uv);
    if (dir.y < 0.015f) { out.write(float4(0), id); return; }
    float time = f.up.w, seed = f.extra[3].x, strength = f.extra[3].y, wide = f.extra[3].z;
    float3 sum = 0;
    const int steps = 110;
    float jitter = hash1(float2(id) + 0.5f);
    for (int n = 0; n < steps; n++) {
        float share = (n + jitter) / steps, height = 96 + 210 * share * share;
        float t = height / (dir.y + 0.03f);
        float2 p = dir.xz * t / 100.0f; // in hundreds of kilometres
        // Bands that run across the sky and fold; each one a thin sheet.
        float2 q = p + 0.55f * float2(noise(float3(p * 0.55f, seed + time * 0.012f)),
                                      noise(float3(p * 0.55f, seed + 40 + time * 0.012f)));
        q += 0.10f * float2(noise(float3(p * 2.7f, seed + 7 + time * 0.05f)),
                            noise(float3(p * 2.7f, seed + 47 + time * 0.05f)));
        float glow = 0;
        for (int band = 0; band < 4; band++) {
            float middle = f.extra[2].x + band * f.extra[2].y;
            float off = q.y - middle + 0.22f * noise(float3(q.x * 0.9f, band * 9.1f + seed, time * 0.02f));
            float sheet = off > 0 ? exp(-off * wide * 0.35f) : exp(off * wide * 2.2f);
            // Rays along the field, that wander sideways.
            float rays = 0.5f + 0.5f * noise(float3(q.x * 9 + time * 0.22f * (band % 2 ? 1 : -1), band * 3 + seed, time * 0.13f));
            float fine = 0.5f + 0.5f * noise(float3(q.x * 31 - time * 0.3f, band * 5 + seed, time * 0.3f));
            float patch = ramp(noise(float3(q.x * 0.7f + band, seed * 1.3f + band * 2, time * 0.03f)), -0.45f, 0.5f);
            glow += sheet * (0.25f + 0.75f * rays * (0.45f + 0.55f * fine)) * patch * (band == 0 ? 1.0f : 0.55f);
        }
        float above = height - 100;
        float green = ramp(above, -4, 5) * exp(-max(above, 0.0f) / 34);
        float red = ramp(above, 25, 120) * exp(-max(above - 90, 0.0f) / 90) * 0.13f;
        float pink = ramp(above, -5, -1) * (1 - ramp(above, 0, 7)) * 0.55f;
        float dt = 420 * share / steps * (1 / (dir.y + 0.03f)) * 0.01f;
        sum += glow * dt * (float3(0.10f, 1.0f, 0.36f) * green + float3(0.85f, 0.10f, 0.42f) * red
                            + float3(0.9f, 0.25f, 0.55f) * pink);
    }
    float low = 1 - exp(-dir.y * 9); // the air near the horizon swallows it
    out.write(float4(sum * strength * low, 1), id);
}
