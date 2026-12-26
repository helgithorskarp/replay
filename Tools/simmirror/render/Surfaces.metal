// What things are made of. Every material is drawn here from noise; there are
// no pictures to wrap around anything.

struct Material {
    float4 colour; // how much it gives back; how rough it is
    float4 more;   // shine, how much light comes through, size and height of its bumps
    float4 glow;   // light of its own; whatever the material wants
    uint4 kind;
};
struct Instance {
    float4 x, y, z, at; // the axes of the thing in the world, and where it stands
    float4 tint;
    uint4 first;        // index, vertex, triangle, seed
};
struct Light { float4 at; float4 colour; float4 across; float4 along; }; // ball: radius in at.w; pane: at.w < 0

enum Kind : uint {
    PLAIN = 0, MOUNTAIN, SNOW, SAND, WATER, LEAF, BARK, PLANK, FABRIC, FACADE, ASPHALT, SEABED,
    TILES, GLASS, WOOD, LITTER, TUFF, FLAME, STREAK, PANE, FOAMSHORE, CREAM, COFFEE, CANDLE, PAVING, SMOKE
};

struct Surface {
    float3 p, face, n, colour, glow;
    float rough, shine, metal, through;
    uint kind;
    bool lamp; // the list of lamps has it too
};

inline float3 bumped(float3 n, float3 slope, float amount) {
    return normalize(n - amount * (slope - n * dot(slope, n)));
}

/// Rock that weather has worked on, and snow wherever it can lie.
inline void mountain(thread Surface& s, constant Material& m, float dist) {
    float3 p = s.p;
    float size = m.more.z;
    float4 broad = layered(p / (95 * size), 5, 0.55f);
    float4 fine = layered(p / (7 * size) + 31, 4, 0.55f);
    float near = exp(-dist / (9000 * size));
    float3 slope = broad.yzw * 0.62f + fine.yzw * 0.42f * near;
    float layer = dot(p, normalize(float3(0.22f, 1, 0.13f))) / size + 26 * broad.x;
    float bands = 0.6f * noise(float3(layer / 21, 0.3f, 7)) + 0.4f * noise(float3(layer / 6, 1.3f, 9));
    float3 rock = m.colour.rgb * (0.78f + 0.34f * bands + 0.30f * fine.x * near + 0.2f * broad.x);
    rock = mix(rock, rock * float3(1.18f, 0.98f, 0.80f), ramp(broad.x, 0.0f, 0.5f));
    float3 rockN = bumped(s.n, slope, m.more.w);
    float lies = s.n.y + 0.20f * broad.x + 0.10f * fine.x + 0.13f * bands
        + clamp((p.y - m.glow.x) / m.glow.y, -1.2f, 0.45f) * 0.55f;
    float snow = ramp(lies, m.glow.z, m.glow.z + 0.07f);
    float3 snowN = bumped(s.n, broad.yzw * 0.10f + fine.yzw * 0.06f * near, 1);
    s.n = normalize(mix(rockN, snowN, snow));
    s.colour = mix(rock, float3(0.88f, 0.91f, 0.95f) * (0.97f + 0.05f * fine.x), snow);
    if (m.glow.w > 0) { // woods and meadows below the snow
        float green = ramp(s.n.y + 0.15f * broad.x, 0.62f, 0.8f) * (1 - snow)
            * (1 - ramp(p.y + 160 * broad.x, m.glow.w - 150, m.glow.w + 120));
        float wood = ramp(broad.x + 0.5f * noise(p / 210), -0.25f, 0.1f);
        float3 meadow = float3(0.085f, 0.105f, 0.035f) * (1 + 0.4f * fine.x);
        s.colour = mix(s.colour, mix(meadow, float3(0.018f, 0.033f, 0.016f), wood), green);
    }
    s.rough = mix(0.9f, 0.7f, snow);
}

/// `pixel` is how wide a pixel is there: what is smaller than that cannot be seen and would only flicker.
inline void sand(thread Surface& s, constant Material& m, float dist, float pixel, float3 wind) {
    float3 p = s.p;
    // The wind draws lines across itself; on the steep side the sand only slides.
    float lee = ramp(s.n.y, 0.80f, 0.88f);
    float2 across = normalize(wind.xz);
    float along = dot(p.xz, across) + 0.42f * noise(p * 0.30f) + 0.035f * noise(p * 1.7f);
    float side = dot(p.xz, float2(-across.y, across.x));
    float wave = 0.125f * m.more.z, a = along / wave * 2 * PI + 1.3f * noise(float3(side * 0.9f, along * 0.5f, 1));
    float fade = exp(-square(pixel / (0.30f * wave))) * (0.35f + 0.65f * exp(-dist / 60));
    fade *= 0.55f + 0.45f * ramp(noise(p / 9.0f), -0.5f, 0.2f);
    float ripple = cos(a) + 0.35f * cos(2 * a + 0.8f);
    float3 slope = float3(across.x, 0, across.y) * ripple * 0.30f * lee * fade * m.more.w;
    float4 broad = layered(p / 13, 5, 0.55f);
    float4 grain = noised(p * 90);
    // Longer, flatter waves lie under the ripples and still show from further off.
    float b = dot(p.xz, across) / 1.9f + 1.6f * noise(float3(side * 0.13f, along * 0.07f, 4)) + 0.5f * noise(p * 0.35f);
    slope += float3(across.x, 0, across.y) * cos(b * 2 * PI) * 0.045f * lee * exp(-square(pixel / 0.6f));
    slope += broad.yzw * 0.030f + grain.yzw * 0.10f * exp(-dist / 7);
    s.n = bumped(s.n, slope, 1);
    s.colour = m.colour.rgb * (1 + 0.05f * broad.x + 0.12f * grain.x * exp(-dist / 7)
                               - 0.07f * fade * lee * sin(a));
    s.rough = 0.9f;
}

/// Boards of a wall, one above the other, painted once and since left to the weather.
inline void plank(thread Surface& s, constant Material& m, float2 uv, uint seed) {
    float width = m.more.z, row = uv.y / width, at = fract(row), board = floor(row);
    float groove = ramp(at, 0.0f, 0.07f) * (1 - ramp(at, 0.95f, 1.0f));
    float tone = hash1(float3(board, seed, 3));
    float grain = noise(float3(uv.x * 2.5f + tone * 50, uv.y * 60, tone * 9));
    s.colour = m.colour.rgb * (0.80f + 0.30f * tone + 0.14f * grain) * mix(0.25f, 1.0f, groove);
    s.n = normalize(s.n + float3(0, (at - 0.5f) * 0.22f + (1 - groove) * 0.3f, 0));
    s.rough = 0.65f;
}

inline void wood(thread Surface& s, constant Material& m, float3 p) {
    float3 q = p / m.more.z;
    float board = floor(q.z / 0.14f), edge = fract(q.z / 0.14f);
    float shift = hash1(float2(board, 3)) * 40;
    float rings = noise(float3(q.x * 0.9f + shift, q.y * 3, q.z * 13 + shift)) * 3
        + 0.7f * noise(float3(q.x * 3 + shift, 1, q.z * 70)) + 0.35f * noise(float3(q.x * 9 + shift, 2, q.z * 190));
    float line = 0.5f + 0.5f * sin(rings * 6 + q.z * 40);
    float pores = noise(float3(q.x * 12 + shift, q.y * 60, q.z * 420)) - 1.1f * ramp(noise(float3(q.x * 26 + shift, q.y * 60, q.z * 640)), 0.25f, 0.6f);
    float gap = ramp(edge, 0.0f, 0.012f) * (1 - ramp(edge, 0.988f, 1.0f));
    s.colour = m.colour.rgb * (0.72f + 0.34f * line + 0.10f * pores + 0.22f * (hash1(float2(board, 8)) - 0.5f));
    s.colour *= mix(0.2f, 1.0f, gap);
    s.n = normalize(s.n + float3(0, 0, 0.05f * pores + (edge < 0.012f ? -0.5f : 0.0f) + (edge > 0.988f ? 0.5f : 0.0f)));
    s.rough = clamp(m.colour.a + 0.10f * pores - 0.05f * line, 0.05f, 1.0f);
}

/// The cloth of a balloon: sixteen or more gores in the colours of its owner.
inline void fabric(thread Surface& s, constant Material& m, float2 uv, float4 tint, uint seed) {
    float gores = 24, g = uv.x * gores, gore = floor(g), v = uv.y;
    float3 a = tint.rgb, b = m.colour.rgb;
    float3 c = hash3(float3(seed, 4, 1));
    float3 second = c.x < 0.35f ? float3(0.92f, 0.88f, 0.78f) : (c.x < 0.7f ? float3(0.95f, 0.62f, 0.05f) : float3(0.05f, 0.09f, 0.28f));
    float which;
    uint style = seed % 6;
    if (style == 0) which = fmod(gore, 2);
    else if (style == 1) which = fmod(gore + floor(v * 14), 2) * step(0.2f, v) * step(v, 0.85f);
    else if (style == 2) which = step(0.42f, v) * step(v, 0.60f);
    else if (style == 3) which = fmod(gore + floor(v * 18), 6) < 2 ? 1 : 0;
    else if (style == 4) which = abs(fract(g / 4) - 0.5f) * 1.1f + 0.18f > abs(v - 0.55f) * 2.2f ? 1 : 0;
    else which = fmod(floor(v * 9), 2);
    float3 colour = mix(a, second, which) * b;
    if (v > 0.93f) colour = second * 0.9f;
    float seam = min(fract(g), 1 - fract(g)) * min(1.0f, 3 * sin(PI * clamp(v, 0.02f, 0.98f)));
    float panel = min(fract(v * 26), 1 - fract(v * 26));
    colour *= mix(0.72f, 1.0f, ramp(seam, 0.0f, 0.05f)) * mix(0.9f, 1.0f, ramp(panel, 0.0f, 0.06f));
    s.colour = colour;
    s.through = 0.42f;
    s.rough = 0.55f;
    float3 wrinkle = noised(float3(gore, v * 60, fract(g) * 3)).yzw;
    s.n = normalize(s.n + 0.035f * wrinkle);
}

/// A wall of windows in the evening: rooms with the light on, rooms without.
inline void facade(thread Surface& s, constant Material& m, float2 uv, float4 tint, uint seed) {
    float2 cell = float2(m.more.z, m.more.w) * (0.8f + 0.5f * hash1(float2(seed, 1)));
    float2 at = uv / cell, i = floor(at), w = fract(at);
    float3 h = hash3(float3(i, seed));
    float floorOn = hash1(float3(i.y, seed, 5));
    float strip = step(0.55f, hash1(float2(seed, 9)));
    float2 frame = mix(float2(0.18f, 0.24f), float2(0.03f, 0.30f), strip);
    float open = step(frame.x, w.x) * step(w.x, 1 - frame.x) * step(frame.y, w.y) * step(w.y, 0.88f);
    float block = hash1(float3(floor(i.x / (2 + 4 * strip)), i.y, seed + 77));
    float on = step(1 - tint.a * (0.45f + 0.9f * floorOn), mix(h.x, block, 0.65f * strip + 0.2f));
    float3 warm = mix(float3(1.0f, 0.55f, 0.22f), float3(1.0f, 0.82f, 0.58f), h.y);
    warm = mix(warm, float3(0.75f, 0.9f, 1.0f), step(0.8f, block));
    float inside = (0.35f + 0.65f * h.z) * mix(0.55f, 1.0f, w.y) * (0.75f + 0.5f * hash1(float3(at * 6, seed)));
    s.glow = m.glow.rgb * warm * open * on * inside;
    s.colour = mix(tint.rgb, float3(0.03f), open);
    s.shine = mix(0.04f, 0.10f, open);
    s.rough = mix(0.8f, 0.06f, open);
}

inline void bark(thread Surface& s, constant Material& m, float2 uv, uint seed) {
    float4 rough = layered(float3(uv.x * 9, uv.y * m.more.z, seed), 5, 0.6f);
    float ridge = abs(rough.x);
    s.colour = m.colour.rgb * (0.55f + 1.1f * ridge);
    float moss = ramp(noise(s.p * 1.1f) + 0.5f * s.n.x + 0.25f * s.n.y, 0.35f, 0.8f) * m.more.w;
    s.colour = mix(s.colour, float3(0.06f, 0.085f, 0.02f), moss);
    s.n = bumped(s.n, float3(rough.y, rough.z * 0.3f, rough.w), 0.5f);
    s.rough = 0.9f;
}

/// Dead leaves on the ground, moss and needles between them.
inline void litter(thread Surface& s, constant Material& m) {
    float2 q = s.p.xz * 13;
    float3 a = cells(q), b = cells(q * 1.7f + 9.1f);
    float tone = mix(a.z, b.z, 0.4f);
    float4 broad = layered(s.p * 0.7f, 4);
    float3 leaf = mix(float3(0.13f, 0.068f, 0.030f), float3(0.36f, 0.20f, 0.070f), tone);
    leaf *= 0.62f + 0.42f * ramp(a.y - a.x, 0.02f, 0.4f) + 0.22f * broad.x;
    float3 moss = float3(0.05f, 0.075f, 0.018f);
    s.colour = mix(leaf, moss, 0.6f * ramp(broad.x + 0.5f * tone, 0.30f, 0.90f)) * m.colour.rgb;
    float3 lean = (hash3(float3(a.z * 91, b.z * 37, 1)) - 0.5f);
    s.n = normalize(s.n + lean * 0.9f + broad.yzw * -0.2f);
    s.rough = 0.65f;
}

/// Round bushes seen from above: xy is the way their side faces, z how much of the point they cover.
inline float3 bushes(float2 p, float apart, float many) {
    float2 q = p / apart, i = floor(q), f = q - i;
    float3 found = 0;
    for (int b = -1; b <= 1; b++) for (int a = -1; a <= 1; a++) {
        float3 h = hash3(float3(i + float2(a, b), 11.0f));
        if (h.z > many) continue;
        float2 r = f - float2(a, b) - h.xy;
        float wide = 0.14f + 0.26f * fract(h.z * 91.7f);
        float d = length(r) / (wide * (0.85f + 0.35f * noise(float3(q * 5.0f, h.z * 9))));
        float cover = 1 - ramp(d, 0.75f, 1.0f);
        if (cover > found.z) found = float3(r / wide, cover);
    }
    return found;
}

/// Soft volcanic stone: pale, streaked by rain, with dry grass, bushes and tracks on the flat parts.
inline void tuff(thread Surface& s, constant Material& m, float dist) {
    float3 p = s.p;
    float4 broad = layered(p / 24, 5, 0.55f), fine = layered(p / 2.2f, 4, 0.55f);
    float near = exp(-dist / 900);
    float layer = p.y + 4 * broad.x;
    float bands = 0.6f * noise(float3(layer / 7, 0.4f, 3)) + 0.4f * noise(float3(layer / 1.9f, 0.8f, 5));
    float3 stone = mix(m.colour.rgb, m.colour.rgb * float3(1.05f, 0.84f, 0.74f), ramp(bands, -0.1f, 0.6f));
    stone *= 0.85f + 0.25f * fine.x * near + 0.22f * broad.x;
    float flat_ = ramp(s.n.y + 0.10f * broad.x, 0.80f, 0.93f);
    float moist = noise(p / 60) + 0.5f * noise(p / 17);
    float3 grass = mix(float3(0.36f, 0.29f, 0.18f), float3(0.20f, 0.19f, 0.095f), ramp(moist + 0.4f * fine.x, -0.3f, 0.7f));
    float2 bend = p.xz + 9 * noise(p / 31);
    float track = 1 - ramp(abs(noise(float3(bend / 170, 2)) + 0.12f), 0.006f, 0.013f);
    grass = mix(grass, float3(0.50f, 0.42f, 0.31f), track * 0.8f);
    // Small fields between the paths: ploughed, fallow, green, each with its furrows and a rough edge.
    float3 plot = cells((bend + 14 * noise(p / 44)) / 58);
    float edge = ramp(plot.y - plot.x, 0.03f, 0.09f);
    float3 crop = plot.z < 0.35f ? float3(0.30f, 0.21f, 0.13f) : (plot.z < 0.7f ? float3(0.44f, 0.36f, 0.21f) : float3(0.17f, 0.19f, 0.075f));
    float a = plot.z * 40, furrow = sin((cos(a) * bend.x + sin(a) * bend.y) * 3.6f);
    crop *= 1 + 0.13f * furrow * near + 0.25f * fine.x;
    grass = mix(grass, crop, edge * 0.75f * (1 - track) * ramp(plot.z * 7 - floor(plot.z * 7), 0.25f, 0.35f));
    float3 bush = bushes(p.xz, 2.3f, saturate(0.35f + 0.70f * moist) * 0.6f) * (1 - track) * flat_ * m.more.y * 0.6f;
    float3 leaves = mix(float3(0.075f, 0.082f, 0.036f), float3(0.14f, 0.125f, 0.06f), noise(p / 2.7f) * 0.5f + 0.5f);
    s.colour = mix(mix(stone, grass, flat_ * m.more.y), leaves, bush.z);
    s.n = bumped(s.n, broad.yzw * 0.42f + fine.yzw * 0.40f * near, m.more.w);
    s.n = normalize(s.n + float3(bush.x, 0, bush.y) * 0.9f * bush.z);
    s.rough = 0.95f;
}

inline void snow(thread Surface& s, constant Material& m, float dist) {
    float4 broad = layered(s.p * float3(0.35f, 0.35f, 0.7f), 4), fine = layered(s.p * 6, 3);
    s.n = bumped(s.n, broad.yzw * 0.16f + fine.yzw * 0.03f * exp(-dist / 25), m.more.w);
    s.colour = m.colour.rgb;
    s.rough = 0.6f;
}

/// The bottom of a warm shallow sea: sand in ripples, weed and coral in patches.
inline void seabed(thread Surface& s, constant Material& m) {
    float3 p = s.p;
    float4 broad = layered(float3(p.x, 0, p.z) / 17, 5, 0.55f), fine = layered(float3(p.x, 0, p.z) / 1.3f, 5, 0.6f);
    float a = p.x * 5 + 2.4f * noise(p * 0.8f) + p.z * 2;
    float3 bright = m.colour.rgb * (1 + 0.07f * sin(a) + 0.10f * fine.x + 0.08f * broad.x);
    float lies = broad.x * 1.2f + 0.34f * fine.x + 0.10f * noise(p * 3.4f);
    float weed = 0.45f * ramp(lies, m.more.z - 0.12f, m.more.z + 0.16f) + 0.55f * ramp(lies, m.more.z + 0.02f, m.more.z + 0.34f);
    // Coral and weed: brown on top, green in the hollows, sand showing between them.
    float3 dark = mix(float3(0.20f, 0.165f, 0.085f), float3(0.060f, 0.090f, 0.045f), saturate(0.5f + 0.7f * fine.x + 0.4f * noise(p * 0.7f)));
    dark *= 0.75f + 0.5f * ramp(cells(p.xz * 1.6f).x, 0.05f, 0.5f);
    s.colour = mix(bright, dark, weed);
    s.n = bumped(s.n, fine.yzw * 0.12f * (1 + 3 * weed), 1);
    s.rough = 1;
}

inline void tiles(thread Surface& s, constant Material& m, float2 uv) {
    float2 at = uv / m.more.z, i = floor(at), w = fract(at);
    float2 d = min(w, 1 - w);
    float joint = ramp(min(d.x, d.y), 0.025f, 0.06f);
    float3 h = hash3(float3(i, 3));
    float3 colour = m.colour.rgb * (1 - m.colour.a * (0.5f - h.x)) * mix(float3(1), float3(0.85f, 1.02f, 1.1f), h.y * m.colour.a * 2);
    s.colour = mix(mix(m.colour.rgb, float3(0.62f), 0.7f), colour, joint);
    s.n = normalize(s.n + (h - 0.5f) * 0.03f * joint);
    s.rough = mix(0.9f, m.more.z > 0.4f ? 0.55f : 0.18f, joint);
}

/// Slabs of sandstone around a pool, `m.more.zw` in size, laid in rows. It is wet along the water, whose
/// half sizes are in `m.glow.xy`, and all over where `m.glow.z` is one: that is what a wet foot leaves.
inline void paving(thread Surface& s, constant Material& m) {
    float2 p = s.p.xz, slab = m.more.zw;
    float row = floor(p.y / slab.y);
    p.x += hash1(float3(row, 1, 2)) * slab.x;
    float2 i = float2(floor(p.x / slab.x), row), w = (p / slab - i) * slab;
    float2 d = min(w, slab - w);
    float chipped = 0.0022f * noise(s.p * 21) + 0.0014f * noise(s.p * 70);
    float joint = ramp(min(d.x, d.y) + chipped, 0.0030f, 0.0065f);
    float3 h = hash3(float3(i, 3));
    float turn = h.z > 0.5f ? 1.0f : 0.25f;
    float4 vein = layered(float3(p.x * 1.3f * turn + h.x * 40, h.y * 9, p.y * 7 / turn), 5, 0.6f);
    float4 fine = layered(s.p * 60, 3, 0.7f);
    float cloudy = noise(s.p * 0.55f + 3) + 0.5f * noise(s.p * 1.7f);
    float3 stone = m.colour.rgb * (0.82f + 0.26f * h.x) * mix(float3(1.03f, 0.99f, 0.92f), float3(0.98f, 1.0f, 1.03f), h.y);
    stone *= 1 + 0.17f * vein.x + 0.07f * fine.x - 0.09f * ramp(cloudy, 0.1f, 0.8f);
    float pit = ramp(noise(float3(p.x * 34 + 0.9f * noise(s.p * 47), h.x * 9 + p.x * 11, p.y * 85 + 1.6f * noise(s.p * 39))), 0.52f, 0.68f) * ramp(vein.x, -0.1f, 0.4f);
    stone *= 1 - 0.42f * pit;
    float out = max(abs(s.p.x) - m.glow.x, abs(s.p.z) - m.glow.y);
    float splash = 0.36f + 0.42f * noise(s.p * 0.9f) + 0.20f * noise(s.p * 3.1f) + 0.05f * noise(s.p * 14);
    float wet = max(1 - ramp(out, splash - 0.05f, splash + 0.03f), m.glow.z) * (0.80f + 0.2f * ramp(cloudy, -0.6f, 0.2f));
    s.colour = mix(float3(0.30f, 0.27f, 0.23f) * (1 + 0.3f * fine.x), stone, joint) * mix(1.0f, 0.56f, wet);
    s.n = bumped(s.n, fine.yzw * 0.10f * (1 - 0.8f * wet) + vein.yzw * 0.02f, 1);
    s.n = normalize(s.n + (h - 0.5f) * 0.018f);
    s.rough = mix(0.75f, 0.16f, wet * joint);
    s.shine = 0.03f;
}

inline void asphalt(thread Surface& s, constant Material& m) {
    float3 p = s.p;
    float4 broad = layered(float3(p.x, 0, p.z) * 0.45f, 4), fine = layered(p * 55, 3, 0.7f);
    float puddle = ramp(broad.x, m.more.z - 0.10f, m.more.z + 0.06f);
    s.colour = m.colour.rgb * (0.8f + 0.5f * fine.x) * mix(1.0f, 0.55f, puddle);
    s.n = bumped(s.n, fine.yzw * mix(0.20f, 0.0f, puddle) + float3(noise(p * 9), 0, noise(p * 9 + 5)) * 0.008f, 1);
    s.rough = mix(m.colour.a, 0.03f, puddle);
    s.shine = 0.03f;
}

/// Foam as it is left behind: a net that thins out until only its threads remain.
inline float lace(float2 p, float much) {
    float2 bend = 0.24f * float2(noise(float3(p * 0.9f, 1)), noise(float3(p * 0.9f, 5))) + 0.09f * float2(noise(float3(p * 3.1f, 2)), noise(float3(p * 3.1f, 6)));
    float3 a = cells((p + bend) * 1.35f), b = cells((p + bend * 1.4f) * 3.3f + 7), c = cells((p + bend) * 8.5f + 3);
    float ragged = 0.5f + 0.5f * noise(float3(p * 1.7f, 8));
    float wide = much * (0.55f + 0.9f * ragged);
    float net = 1 - ramp(a.y - a.x, wide * 0.10f, wide * 0.42f);
    net = max(net, (1 - ramp(b.y - b.x, wide * 0.08f, wide * 0.42f)) * ramp(much, 0.10f, 0.55f));
    net = max(net, (1 - ramp(c.y - c.x, 0.05f, wide * 0.7f)) * ramp(much, 0.45f, 0.95f));
    return saturate(net * ramp(much, 0.05f, 0.60f) + ramp(much, 0.85f, 1.25f));
}

/// Foam along a beach. `out` is the distance from the edge, `swell` how high the wave stands.
inline float shoreFoam(float2 p, float out, float swell, float time) {
    float edge = 0.35f + 0.45f * noise(float3(p.y * 0.35f, 1, time * 0.1f)) + 0.16f * noise(float3(p.y * 1.9f, 2, 0));
    float rim = exp(-square((out - edge) / 0.16f)) * 1.1f;
    float left = ramp(out, edge - 0.1f, edge + 0.1f) * exp(-max(out - edge, 0.0f) / 3.4f) * 0.95f;
    float old = exp(-square((out - 7.5f) / 3.2f)) * 0.42f + exp(-square((out - 17.0f) / 4.5f)) * 0.20f;
    float patches = 0.6f + 0.8f * noise(float3(p * 0.16f, 3));
    float breaking = ramp(swell, 0.72f, 0.97f) * exp(-square((out - 10.5f) / 5.0f)) * ramp(noise(float3(p * float2(0.1f, 0.13f), 4)) + 0.25f, 0.0f, 0.4f);
    // Foam is bubbles: it is full of small holes, and it breaks where it is thin.
    float holes = 0.62f + 0.38f * ramp(noise(float3(p * 7.0f, 3)) + 0.8f * noise(float3(p * 19.0f, 4)), -0.45f, 0.25f);
    float fine = ramp(noise(float3(p * 4.3f, 7)) + 0.6f * noise(float3(p * 11.0f, 8)), -0.5f, 0.3f);
    float net = max(lace(p * 1.45f, max(max(rim, left), old * patches)), 0.8f * lace(p * 2.6f + 9, max(rim, left) * 0.9f));
    return holes * saturate(net * mix(0.35f, 1.0f, max(fine, saturate(rim))) + 0.75f * breaking * lace(p * 1.9f, 0.62f) * (0.75f + 0.35f * noise(float3(p * 2.3f, 5))));
}

/// Dry sand with footprints and wind on it, and the dark shining band the waves reach.
inline void beach(thread Surface& s, constant Material& m, float out) {
    float3 p = s.p;
    float4 fine = layered(float3(p.x, 0, p.z) * 3.1f, 5, 0.62f), grain = noised(float3(p.x, 0, p.z) * 38);
    float2 warp = p.xz + 0.3f * fine.x;
    float3 prints = cells(warp * 1.55f);
    float walked = ramp(noise(float3(p.xz * 0.23f, 6)), -0.35f, 0.3f);
    float hole = (1 - ramp(prints.x, 0.10f, 0.30f)) * walked * step(0.35f, prints.z);
    // Waves of the last quarter of an hour reached up in long tongues, one over the other, and dry in turn.
    float wet = 0, damp = 0;
    for (int k = 0; k < 5; k++) {
        float reach = -0.75f - 0.62f * k + 1.15f * noise(float3(p.z * 0.085f + 7 * k, 2, k)) + 0.38f * noise(float3(p.z * 0.31f, 7, k)) + 0.05f * noise(float3(p.z * 2.1f, 3, k));
        float under_ = ramp(out, reach - 0.05f, reach + 0.05f);
        wet = max(wet, under_ * (1.0f - 0.21f * k));
        damp = max(damp, ramp(out, reach - 1.1f, reach) * 0.5f);
    }
    damp = max(damp, wet);
    float dry = 1 - wet;
    float3 slope = fine.yzw * 0.13f * dry + grain.yzw * 0.10f * dry;
    slope += float3(prints.x - 0.2f, 0, 0) * hole * 1.6f * dry;
    s.n = bumped(s.n, slope, 1);
    s.colour = m.colour.rgb * (1 + 0.09f * fine.x + 0.10f * grain.x * dry) * (1 - 0.22f * hole * dry);
    s.colour *= mix(1.0f, 0.80f, damp) * mix(float3(1), float3(0.56f, 0.52f, 0.50f), wet);
    s.rough = mix(0.95f, 0.22f, wet); s.shine = 0.03f * wet;
    float under = ramp(out, 0.3f, 3.6f);
    if (under > 0) { // under water: ripples, and weed further out
        float broad = layered(float3(p.x, 0, p.z) / 9, 5, 0.55f).x;
        float weed = ramp(broad * 1.2f + 0.3f * fine.x, m.more.z, m.more.z + 0.15f) * ramp(out, 6, 16);
        float3 bed = mix(m.colour.rgb * (0.92f + 0.10f * sin(p.x * 6 + 2 * noise(p * 0.8f)) + 0.08f * fine.x), float3(0.06f, 0.07f, 0.04f), weed);
        s.colour = mix(s.colour, bed, under);
        s.rough = mix(s.rough, 1.0f, under); s.shine *= 1 - under;
    }
}
