// The camera: follows light backwards through the scene, one sample at a time.

struct World {
    instance_acceleration_structure tree;
    const device Instance* instances;
    const device packed_float3* positions;
    const device packed_float3* normals;
    const device packed_float2* places;
    const device uint* indices;
    const device ushort* materialOf;
    constant Material* materials;
    constant Light* lights;
    constant float4* sunAt;
    texture2d<float> sky, veil, waves, caustics;
    texture3d<float> billows;
};

constant uint SEEN = 1, CASTS = 2, SURFACE_OF_WATER = 4;

inline float3 sunlightAt(thread const World& w, constant Frame& f, float height) {
    float x = clamp(height / 1000.0f, 0.0f, 9.0f) / 9 * 63;
    uint i = min(uint(x), 62u);
    return mix(w.sunAt[i].rgb, w.sunAt[i + 1].rgb, x - i);
}

inline bool blocked(thread const World& w, float3 from, float3 dir, float far) {
    ray r(from, dir, 0.0f, far);
    intersector<triangle_data, instancing> look;
    look.accept_any_intersection(true);
    look.assume_geometry_type(geometry_type::triangle);
    look.force_opacity(forced_opacity::opaque);
    return look.intersect(r, w.tree, CASTS).type != intersection_type::none;
}

// MARK: Clouds and mist

inline float cloudAt(float3 p, thread const World& w, constant Frame& f, bool rough) {
    float h = (p.y - f.cloud.x) / (f.cloud.y - f.cloud.x);
    if (h <= 0 || h >= 1) return 0;
    constexpr sampler wrap(filter::linear, address::repeat);
    float3 q = (p + float3(f.cloudShape.y, 0, f.cloudShape.z)) / f.cloudShape.x;
    float4 broad = w.billows.sample(wrap, q * 0.21f, level(0));
    float4 big = w.billows.sample(wrap, q, level(0));
    float shape;
    if (f.cloudShape.w > 0.5f) { // a sea: solid below, heaped on top
        // Read a second time across the grain, or the pattern would show where it repeats.
        float3 other = TURN * q;
        float big2 = w.billows.sample(wrap, other * 0.61f, level(0)).w;
        float heap = 0.6f * w.billows.sample(wrap, q * 3.1f, level(0)).w + 0.4f * w.billows.sample(wrap, other * 7.3f, level(0)).w;
        float much = f.cloud.w + 0.85f * (broad.x - 0.5f) + 0.35f * (big.w + big2 - 1.0f);
        much -= 0.9f * (1 - ramp(much, 0.30f, 0.75f)); // no small tufts on their own
        // However much there is of it, the top stays heaped.
        float reach = min(much, 0.72f + 0.10f * (much - 0.72f))
            + (0.45f * (big.w - 0.5f) + 0.35f * (big2 - 0.5f) + 0.30f * (heap - 0.5f)) * ramp(much, 0.35f, 0.75f);
        shape = saturate((reach - h) * 6.0f);
    } else {
        float cover = saturate(f.cloud.w + 0.9f * (broad.z - 0.5f));
        float body = ramp(h, 0.0f, 0.10f) * (1 - ramp(h, 0.35f, 1.0f));
        shape = saturate((big.x * body - (1 - cover)) / max(cover, 0.05f));
    }
    if (shape <= 0) return 0;
    if (!rough) {
        float crumbs = w.billows.sample(wrap, q * 5.3f, level(0)).y * 0.7f
            + w.billows.sample(wrap, q * 17.0f, level(0)).y * 0.3f;
        if (f.cloudShape.w > 0.5f) { // frayed where it is thin
            crumbs = crumbs * 0.75f + 0.25f * w.billows.sample(wrap, q * 41.0f, level(0)).y;
            shape = saturate((shape - crumbs * 0.95f * (1 - shape)) / 0.55f);
        } else {
            shape = saturate((shape - crumbs * 0.42f * (1 - shape)) / 0.75f);
        }
    }
    return shape * f.cloud.z;
}

inline float throughCloud(float3 p, float3 dir, thread const World& w, constant Frame& f, float jitter) {
    if (!(f.counts.z & HAS_CLOUD)) return 1;
    float a = (f.cloud.x - p.y) / dir.y, b = (f.cloud.y - p.y) / dir.y;
    float near = max(0.0f, min(a, b)), far = max(a, b);
    if (far <= 0 || abs(dir.y) < 1e-3f) return 1;
    far = min(far, near + 6000);
    float depth = 0, step = (far - near) / 10;
    for (int n = 0; n < 10; n++) depth += cloudAt(p + dir * (near + (n + jitter) * step), w, f, true) * step;
    return exp(-depth) * 0.96f + 0.04f * exp(-depth * 0.08f);
}

struct Veil { float3 light; float3 through; float depth; };

inline Veil clouds(float3 from, float3 dir, float far, bool lands, thread const World& w, constant Frame& f,
                   thread Chance& chance) {
    Veil v = { float3(0), float3(1), far };
    float a = (f.cloud.x - from.y) / dir.y, b = (f.cloud.y - from.y) / dir.y;
    float t0 = min(a, b), t1 = max(a, b);
    if (from.y > f.cloud.x && from.y < f.cloud.y) t0 = 0;
    t0 = max(t0, 0.0f); t1 = min(min(t1, far), 90000.0f);
    if (t1 <= t0) return v;
    float3 sun = f.sun.xyz;
    float cosine = dot(dir, sun), through = 1, sum = 0, weight = 0;
    float3 light = 0;
    const int steps = 90;
    float jitter = chance.one();
    float ratio = max(1.0f, t1 / max(t0, 60.0f));
    for (int n = 0; n < steps && through > 0.004f; n++) {
        // Steps grow with distance, as the picture of a cloud shrinks with it.
        float s0 = float(n) / steps, s1 = float(n + 1) / steps;
        float g0 = mix(s0, (pow(ratio, s0) - 1) / max(ratio - 1, 1e-4f), 0.7f);
        float g1 = mix(s1, (pow(ratio, s1) - 1) / max(ratio - 1, 1e-4f), 0.7f);
        float step = (g1 - g0) * (t1 - t0), t = t0 + mix(g0, g1, jitter) * (t1 - t0);
        float3 p = from + dir * t;
        float dense = cloudAt(p, w, f, false);
        // Against a slope it thins out and does not end like cut paper.
        if (lands) dense *= ramp(far - t, 0.0f, 420.0f);
        if (dense <= 0) continue;
        float depth = 0, reach = (f.cloud.y - f.cloud.x) * 0.045f, along = 0;
        for (int k = 0; k < 6; k++) {
            float3 q = p + sun * (along + reach * chance.one());
            depth += cloudAt(q, w, f, k > 1) * reach;
            along += reach; reach *= 1.9f;
        }
        float3 lit = 0;
        float s = 1, e = 1, g = 1;
        for (int k = 0; k < 5; k++) {
            float ph = mix(phase(cosine, 0.82f * g), phase(cosine, -0.25f * g), 0.35f);
            lit += s * ph * exp(-depth * e);
            s *= 0.62f; e *= 0.36f; g *= 0.55f;
        }
        float h = saturate((p.y - f.cloud.x) / (f.cloud.y - f.cloud.x));
        bool shade = false;
        if (n % 3 == 0 && f.cloudShape.w > 0.5f) shade = blocked(w, p, sun, 60000);
        float3 here = sunlightAt(w, f, p.y) * lit * (shade ? 0.0f : 1.0f)
            + f.ambient.rgb * mix(0.35f, 1.25f, h) * 0.95f;
        float passed = exp(-dense * step), part = through * (1 - passed);
        light += part * here;
        sum += part * t; weight += part;
        through *= passed;
    }
    v.light = light; v.through = through;
    if (weight > 0) v.depth = sum / weight;
    return v;
}

inline float below(float height, float slope, float t, float k) {
    float x = slope * k * t, start = exp(clamp(-height * k, -30.0f, 6.0f));
    return abs(x) < 1e-4f ? start * t : start * (1 - exp(clamp(-x, -30.0f, 30.0f))) / (slope * k);
}

/// What the air between two points adds and takes away: molecules, dust, mist.
inline Veil haze(float3 from, float3 dir, float near, float far, thread const World& w, constant Frame& f,
                 thread Chance& chance, int samples) {
    Veil v = { float3(0), float3(1), far };
    uint flags = f.counts.z;
    float ground = f.air.z * 1000 ; // the scene's zero is this high above the sea
    far = min(far, 120000.0f);
    if (far <= near) return v;
    float3 start = from + dir * near;
    float length = far - near;
    float3 molecules = flags & HAS_AIR ? float3(5.802f, 13.558f, 33.1f) * 1e-6f * f.air.x * exp(-ground / 8000) : float3(0);
    float dust = flags & HAS_AIR ? 4.4e-6f * f.air.y * exp(-ground / 1200) : 0;
    float mist = flags & HAS_MIST ? f.mist.x : 0;
    float3 depth = molecules * below(start.y, dir.y, length, 1.0f / 8000)
        + dust * below(start.y, dir.y, length, 1.0f / 1200)
        + mist * below(start.y - f.mist.z, dir.y, length, f.mist.y);
    v.through = exp(-depth);
    float3 thin = float3(grey(molecules), dust, mist);
    float all = grey(depth), whole = 1 - exp(-all);
    if (whole < 1e-7f) return v;
    float cosine = dot(dir, f.sun.xyz);
    for (int n = 0; n < samples; n++) {
        // Look where the light is taken away: the depth is known, the place is found by halving.
        float wanted = -log(1 - (n + chance.one()) / samples * whole);
        float lo = 0, hi = length;
        for (int k = 0; k < 14; k++) {
            float t = 0.5f * (lo + hi);
            float d = thin.x * below(start.y, dir.y, t, 1.0f / 8000) + thin.y * below(start.y, dir.y, t, 1.0f / 1200)
                + thin.z * below(start.y - f.mist.z, dir.y, t, f.mist.y);
            if (d < wanted) lo = t; else hi = t;
        }
        float t = 0.5f * (lo + hi), y = start.y + dir.y * t;
        float dense = thin.x * exp(clamp(-y / 8000, -30.0f, 6.0f)) + thin.y * exp(clamp(-y / 1200, -30.0f, 6.0f))
            + thin.z * exp(clamp(-(y - f.mist.z) * f.mist.y, -30.0f, 6.0f));
        float chanceOf = max(dense * exp(-wanted) / whole, 1e-12f);
        float3 p = start + dir * t;
        float3 sm = molecules * exp(clamp(-p.y / 8000, -30.0f, 6.0f));
        float sd = dust * exp(clamp(-p.y / 1200, -30.0f, 6.0f));
        float si = mist * exp(clamp(-(p.y - f.mist.z) * f.mist.y, -30.0f, 6.0f));
        if (f.mist.w > 0 && si > 0) {
            float4 b = layered(p * f.extra[3].w + float3(f.up.w * 0.02f, 0, 0), 3);
            si *= max(0.0f, 1 + f.mist.w * 2.2f * b.x);
        }
        float3 passed = exp(-(molecules * below(start.y, dir.y, t, 1.0f / 8000)
            + dust * below(start.y, dir.y, t, 1.0f / 1200) + mist * below(start.y - f.mist.z, dir.y, t, f.mist.y)));
        float3 light = f.ambient.rgb * (sm + sd + si * f.mistColour.rgb * f.mistColour.w);
        if (!(flags & NO_SUN) && f.sun.y > -0.03f) {
            float3 towards = around(f.sun.xyz, 1 - chance.one() * (1 - cos(f.sun.w)), 2 * PI * chance.one());
            if (!blocked(w, p, towards, 80000)) {
                float3 sent = sm * 3 / (16 * PI) * (1 + cosine * cosine)
                    + sd * phase(cosine, 0.76f)
                    + si * f.mistColour.rgb * mix(phase(cosine, f.air.w), phase(cosine, 0.1f), 0.3f);
                light += sent * sunlightAt(w, f, p.y) * throughCloud(p, f.sun.xyz, w, f, chance.one());
            }
        }
        for (uint l = 0; l < f.counts.x; l++) { // lamps in the mist
            constant Light& lamp = w.lights[l];
            if (si <= 0 || lamp.at.w < 0) continue;
            float3 to = lamp.at.xyz - p;
            float d2 = max(dot(to, to), square(lamp.at.w));
            float3 way = to / sqrt(d2);
            light += si * f.mistColour.rgb * phase(dot(dir, way), 0.55f) * lamp.colour.rgb / d2
                * (blocked(w, p, way, sqrt(d2) - lamp.at.w * 1.2f) ? 0.0f : 1.0f);
        }
        v.light += passed * light / (chanceOf * samples);
    }
    return v;
}

// MARK: The sky as the camera sees it

inline float3 stars(float3 dir, constant Frame& f) {
    float3 sum = 0;
    float bright = f.sunlight.y;
    for (int layer = 0; layer < 3; layer++) {
        float many = 90 + 85 * layer;
        float3 q = dir * many, i = floor(q);
        for (int c = 0; c < 2; c++) for (int b = 0; b < 2; b++) for (int a = 0; a < 2; a++) {
            float3 cell = i + float3(a, b, c) * sign(fract(q) - 0.5f);
            float3 h = hash3(cell + layer * 311.0f);
            if (h.x > 0.030f) continue;
            float3 star = normalize(cell + 0.25f + 0.5f * hash3(cell + 71));
            float d2 = 2 * (1 - dot(star, dir));
            float power = 0.006f / (h.y * h.y + 0.0010f);
            float size = f.extra[2].w;
            float3 tint = mix(float3(1.0f, 0.80f, 0.60f), float3(0.72f, 0.84f, 1.0f), h.z);
            sum += tint * power * exp(-d2 / (size * size));
        }
    }
    // The Milky Way: star clouds along a great circle, warm and wide towards its middle, split by dust.
    float turn = f.extra[1].y, much = f.extra[1].w;
    float3 d = float3(cos(turn) * dir.x + sin(turn) * dir.z, dir.y, -sin(turn) * dir.x + cos(turn) * dir.z);
    float3 pole = normalize(float3(0.62f, 0.33f, -0.55f));
    float3 middle = normalize(cross(pole, cross(float3(-0.66f, 0.30f, -0.74f), pole)));
    float off = dot(d, pole), along = atan2(dot(d, cross(pole, middle)), dot(d, middle));
    if (much > 1 && abs(off) < 0.5f) {
        float core = exp(-square(along / 0.42f));
        float wide = mix(0.085f, 0.150f, core);
        float bend = off + 0.035f * noise(d * 2.1f);
        float4 rough = layered(d * 5.5f + 3, 7, 0.58f), torn = layered(d * 9.0f + 21, 6, 0.6f);
        float band = exp(-square(bend / wide)) * (0.42f + 1.25f * core) + 0.10f * exp(-square(bend / 0.30f));
        band *= max(0.15f, 0.95f + 1.25f * rough.x);
        // Dust lies in the middle plane and reaches out of it in threads.
        float lane = ramp(0.62f - abs(bend + 0.012f) / 0.050f + 2.1f * torn.x, 0.0f, 0.9f)
            * exp(-square(bend / 0.11f));
        float thread_ = ramp(0.16f - abs(rough.x - 0.05f), 0.0f, 0.16f) * exp(-square(bend / 0.15f));
        float dark = max(lane, 0.55f * thread_);
        float3 tint = mix(float3(0.66f, 0.78f, 1.0f), float3(1.0f, 0.80f, 0.60f), saturate(core * 0.9f));
        float3 passed = exp(-dark * float3(1.35f, 1.75f, 2.2f));
        // So many faint stars that they are a mist, and some that are not.
        for (int layer = 0; layer < 2; layer++) {
            float3 q = d * (layer ? 520.0f : 300.0f), i = floor(q);
            for (int c = 0; c < 2; c++) for (int b = 0; b < 2; b++) for (int a = 0; a < 2; a++) {
                float3 cell = i + float3(a, b, c) * sign(fract(q) - 0.5f), h = hash3(cell + 977.0f + layer * 50);
                if (h.x > 0.34f * band) continue;
                float3 star = normalize(cell + 0.25f + 0.5f * hash3(cell + 71));
                sum += tint * passed * (0.05f + 0.55f * pow(h.y, 7.0f)) * exp(-2 * (1 - dot(star, d)) / square(f.extra[2].w));
            }
        }
        sum += tint * passed * band * 0.030f * much;
    }
    return sum * bright * ramp(dir.y, 0.0f, 0.35f);
}

inline float3 cirrusOver(float3 from, float3 dir, float3 behind, thread const World& w, constant Frame& f) {
    if (f.cirrus.x <= 0 || dir.y < 0.01f) return behind;
    constexpr sampler wrap(filter::linear, address::repeat);
    float t = (8200 - from.y) / (dir.y + 0.025f);
    float2 p = (from.xz + dir.xz * t) / f.cirrus.y;
    float c = cos(f.cirrus.w), s = sin(f.cirrus.w);
    p = float2(c * p.x + s * p.y, (-s * p.x + c * p.y) * f.cirrus.z);
    float2 bend = 0.35f * float2(noise(float3(p * 0.6f, 1)), noise(float3(p * 0.6f, 9)));
    float a = w.billows.sample(wrap, float3((p + bend) * 0.11f, 0.13f), level(0)).z;
    float b = w.billows.sample(wrap, float3((p + bend * 1.7f) * float2(0.31f, 0.55f), 0.57f), level(0)).z;
    float d = w.billows.sample(wrap, float3((p + bend) * float2(1.1f, 2.3f), 0.31f), level(0)).z;
    float shape = ramp(a * 0.55f + b * 0.30f + d * 0.15f, 1 - f.cirrus.x, 1.25f - f.cirrus.x);
    float cosine = dot(dir, f.sun.xyz);
    float3 lit = sunlightAt(w, f, 8500) * (0.6f * phase(cosine, 0.7f) + 0.55f * phase(cosine, 0.0f)) * 1.5f + f.ambient.rgb * 0.8f;
    float cover = shape * 0.75f * saturate(dir.y * 9);
    return mix(behind, lit, cover);
}

inline float3 skyOf(float3 from, float3 dir, thread const World& w, constant Frame& f, bool sharp, bool disc) {
    constexpr sampler around_(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    float2 place = skyPlace(dir);
    if (f.counts.z & BLACK_SKY) return f.extra[0].rgb * mix(1.0f, f.extra[0].w, saturate(dir.y));
    float3 light = w.sky.sample(around_, place, level(0)).rgb;
    if ((f.counts.z & HAS_VEIL)) light += w.veil.sample(around_, place, level(0)).rgb;
    if (sharp && (f.counts.z & HAS_STARS)) light += stars(dir, f);
    if (disc && !(f.counts.z & NO_SUN)) {
        float c = dot(dir, f.sun.xyz), edge = cos(f.sun.w);
        if (c > edge) {
            float limb = sqrt(saturate((c - edge) / (1 - edge)));
            light += sunlightAt(w, f, from.y) / (PI * f.sun.w * f.sun.w) * (0.45f + 0.55f * limb);
        }
    }
    return cirrusOver(from, dir, light, w, f);
}

// MARK: Meeting a surface

struct Meeting { bool any; float t; Surface s; };

inline float4 wavesAt(float2 p, thread const World& w, constant Frame& f) {
    constexpr sampler wrap(filter::linear, address::repeat, mip_filter::linear);
    float2 a = p / f.water.y;
    float2 b = float2(0.829f * p.x - 0.559f * p.y, 0.559f * p.x + 0.829f * p.y) / (f.water.y * 0.377f);
    float4 one = w.waves.sample(wrap, a, level(0)), two = w.waves.sample(wrap, b, level(0));
    float2 slope = one.yz + 0.45f * float2(0.829f * two.y + 0.559f * two.z, -0.559f * two.y + 0.829f * two.z);
    return float4(one.x, slope * f.water.z, one.w);
}

inline Meeting meet(float3 from, float3 dir, uint mask, thread const World& w, constant Frame& f, float travelled) {
    Meeting m;
    ray r(from, dir, 0.0f, 300000.0f);
    intersector<triangle_data, instancing> look;
    look.assume_geometry_type(geometry_type::triangle);
    look.force_opacity(forced_opacity::opaque);
    auto hit = look.intersect(r, w.tree, mask);
    m.any = hit.type != intersection_type::none;
    m.t = hit.distance;
    if (!m.any) return m;
    const device Instance& thing = w.instances[hit.instance_id];
    uint at = thing.first.x + hit.primitive_id * 3;
    uint a = w.indices[at] + thing.first.y, b = w.indices[at + 1] + thing.first.y, c = w.indices[at + 2] + thing.first.y;
    float2 bc = hit.triangle_barycentric_coord;
    float3 weight = float3(1 - bc.x - bc.y, bc);
    float3x3 turn = float3x3(thing.x.xyz, thing.y.xyz, thing.z.xyz);
    float3x3 turnN = float3x3(cross(turn[1], turn[2]), cross(turn[2], turn[0]), cross(turn[0], turn[1]));
    float3 pa = w.positions[a], pb = w.positions[b], pc = w.positions[c];
    float3 local = pa * weight.x + pb * weight.y + pc * weight.z;
    float3 face = normalize(turnN * cross(pb - pa, pc - pa));
    float3 n = normalize(turnN * (float3(w.normals[a]) * weight.x + float3(w.normals[b]) * weight.y + float3(w.normals[c]) * weight.z));
    float2 uv = float2(w.places[a]) * weight.x + float2(w.places[b]) * weight.y + float2(w.places[c]) * weight.z;
    constant Material& what = w.materials[w.materialOf[thing.first.z + hit.primitive_id]];
    thread Surface& s = m.s;
    s.p = turn * local + thing.at.xyz;
    s.kind = what.kind.x;
    s.face = face; s.n = n;
    s.colour = what.colour.rgb; s.rough = what.colour.a;
    s.shine = what.more.x; s.through = what.more.y; s.metal = what.glow.w * float(s.kind == PLAIN);
    s.glow = s.kind == PLAIN ? what.glow.rgb : float3(0);
    s.lamp = what.kind.y != 0;
    uint seed = thing.first.w;
    float dist = travelled + m.t;
    switch (s.kind) {
    case PLAIN:
        s.colour *= thing.tint.rgb;
        if (what.more.w > 0) {
            float4 rough = layered(s.p / what.more.z, 4, 0.55f);
            s.n = bumped(n, rough.yzw, what.more.w);
            s.colour *= 1 + 0.35f * rough.x;
        }
        break;
    case MOUNTAIN: mountain(s, what, dist); break;
    case SNOW: snow(s, what, dist); break;
    case SAND: sand(s, what, dist, dist * 2 * length(f.up.xyz) / f.size.y, f.extra[0].xyz); break;
    case LEAF: {
        float tone = hash1(float3(hit.primitive_id / 2, seed, 1));
        s.colour *= thing.tint.rgb * (0.7f + 0.6f * tone);
        break;
    }
    case BARK: bark(s, what, uv, seed); break;
    case PLANK: s.colour *= thing.tint.rgb; plank(s, what, uv, seed); break;
    case FABRIC: fabric(s, what, uv, thing.tint, seed);
        s.glow = s.colour * what.glow.rgb * thing.tint.a * exp(-square(uv.y / 0.33f)); break;
    case FACADE: facade(s, what, uv, thing.tint, seed); break;
    case ASPHALT: asphalt(s, what); break;
    case SEABED: seabed(s, what); break;
    case FOAMSHORE: beach(s, what, uv.x); break;
    case TILES: tiles(s, what, uv); break;
    case PAVING: paving(s, what); break;
    case WOOD: wood(s, what, s.p); break;
    case LITTER: litter(s, what); break;
    case TUFF: tuff(s, what, dist); break;
    case FLAME: {
        // Hot and white above, blue and thin where it leaves the wick.
        float facing = abs(dot(n, dir));
        float3 body = mix(float3(1.0f, 0.42f, 0.09f), float3(1.0f, 0.70f, 0.32f), ramp(uv.y, 0.15f, 0.6f));
        float strong = ramp(uv.y, 0.02f, 0.42f) * (1 - 0.75f * ramp(uv.y, 0.62f, 1.0f));
        s.glow = what.glow.rgb * (body * strong * (0.06f + 1.15f * facing * sqrt(facing)) + float3(0.012f, 0.016f, 0.030f) * facing * (1 - ramp(uv.y, 0.0f, 0.38f)));
        s.colour = 0;
        break;
    }
    case SMOKE: { // a puff that hangs in the air, lit from inside: thin at its edge, torn by the wind
        float facing = abs(dot(n, dir));
        s.colour = 0; s.glow = 0;
        if (dot(s.face, dir) < 0) {
            float torn = layered(s.p / what.more.z, 4, 0.6f).x;
            s.glow = what.glow.rgb * thing.tint.rgb * facing * facing * facing * ramp(torn, -0.30f, 0.75f);
        }
        break;
    }
    case STREAK: s.glow = what.glow.rgb * thing.tint.rgb * uv.x; s.colour = 0; break;
    case PANE: {
        // A window at night with somebody at home: curtains, and a lamp somewhere behind.
        float lamp = exp(-3.5f * dot(uv - float2(0.35f + 0.3f * hash1(float2(seed, 2)), 0.62f), uv - float2(0.35f + 0.3f * hash1(float2(seed, 2)), 0.62f)));
        float curtain = 1 - 0.45f * ramp(abs(uv.x - 0.5f), 0.26f, 0.34f) * (0.8f + 0.2f * sin(uv.x * 90));
        s.glow = what.glow.rgb * (0.35f + 1.0f * lamp) * curtain;
        s.colour = 0.03f; s.rough = 0.05f; s.shine = 0.05f;
        break;
    }
    case CREAM: {
        float4 rough = layered(local / what.more.z, 3);
        s.n = bumped(n, rough.yzw, what.more.w);
        break;
    }
    case CANDLE: {
        // Light sinks into the wax below the flame and comes out again.
        s.glow = what.glow.rgb * s.colour * exp(-(1 - uv.y) * what.glow.w);
        float turnOf = fract(uv.x * 3 + uv.y * 4);
        s.colour = mix(s.colour, float3(0.92f), what.more.z * step(0.5f, turnOf));
        s.glow = mix(s.glow, what.glow.rgb * 0.9f * exp(-(1 - uv.y) * what.glow.w), what.more.z * step(0.5f, turnOf));
        break;
    }
    case COFFEE: {
        // Foam that was poured as a leaf.
        float2 q = uv;
        // A heart.
        float2 h = (q + 0.035f * float2(noise(float3(q * 3, 2)), noise(float3(q * 3, 6))) + 0.010f * float2(noise(float3(q * 14, 3)), noise(float3(q * 14, 7)))) / 0.62f;
        h.y = -h.y + 0.12f;
        float fold = h.y - 0.62f * pow(abs(h.x) + 0.02f, 0.72f) + 0.10f;
        float ring = length(float2(h.x * 0.95f, fold));
        // Poured in small swings: threads of crema lie between the rings of milk, finer towards the rim.
        float swing = 0.5f + 0.5f * sin(34 * pow(max(ring, 0.001f), 1.6f) + 2.6f * noise(float3(q * 4, 9)));
        float milk = 0.45f + 0.55f * ramp(swing + 0.35f * noise(float3(q * 8, 5)), 0.0f, 0.75f);
        float leaf = (1 - ramp(ring, 0.84f, 1.0f)) * mix(1.0f, milk, 0.85f * ramp(ring, 0.42f, 0.62f));
        leaf *= 0.94f + 0.06f * noise(float3(q * 26, 1));
        float bubbles = cells(q * 42).x;
        float3 crema = mix(float3(0.30f, 0.125f, 0.035f), float3(0.17f, 0.062f, 0.016f), ramp(length(q) + 0.2f * noise(float3(q * 7, 4)), 0.4f, 1.0f));
        s.colour = mix(crema * (0.9f + 0.2f * ramp(bubbles, 0.1f, 0.5f)), float3(0.80f, 0.66f, 0.46f), leaf);
        s.rough = 0.22f; s.shine = 0.03f;
        break;
    }
    case WATER: {
        float4 wave = wavesAt(s.p.xz, w, f);
        float3 surface = normalize(float3(-wave.y, 1, -wave.z));
        if (f.extra[1].z > 0) {
            // Far away only the sides of the waves that face us can be seen, and the wind lies on them in streaks.
            float gusts = noise(float3(s.p.xz / float2(140, 60), 3)) + 0.7f * noise(float3(s.p.xz / float2(900, 300), 5));
            float lean = f.extra[1].z * ramp(dist, 25, 230) * (1 + 0.55f * gusts);
            surface = normalize(surface - float3(dir.x, 0, dir.z) * lean);
        }
        s.n = normalize(surface + (n - float3(0, 1, 0)));
        s.colour = f.waterColour.rgb;
        s.rough = f.water.w;
        s.glow = 0;
        s.glow.x = f.extra[1].x > 0 ? max(wave.w * 0.3f, shoreFoam(s.p.xz, uv.x, uv.y, f.up.w)) : wave.w;
        break;
    }
    default: break;
    }
    return m;
}

// MARK: Light on a surface

inline float ggx(float nh, float a2) { float d = nh * nh * (a2 - 1) + 1; return a2 / (PI * d * d); }
inline float hidden(float nl, float nv, float a2) {
    float a = nl * sqrt(nv * nv * (1 - a2) + a2), b = nv * sqrt(nl * nl * (1 - a2) + a2);
    return 0.5f / max(a + b, 1e-6f);
}
inline float3 mirrorShare(float3 f0, float c) { return f0 + (1 - f0) * pow(saturate(1 - c), 5.0f); }

/// Light that arrives from `l` and leaves towards `v`, the slant of the surface included.
inline float3 sends(thread const Surface& s, float3 v, float3 l) {
    float nl = dot(s.n, l), nv = max(dot(s.n, v), 1e-3f);
    float3 f0 = mix(float3(s.shine), s.colour, s.metal);
    if (nl <= 0) return s.through > 0 ? s.colour * s.through / PI * -nl : float3(0);
    if (dot(s.face, l) <= 0 && s.through <= 0) return 0;
    float a2 = max(square(square(s.rough)), 1e-6f);
    float3 h = normalize(v + l);
    float3 share = mirrorShare(f0, dot(v, h));
    float3 gloss = s.shine > 0 || s.metal > 0
        ? share * ggx(saturate(dot(s.n, h)), a2) * hidden(nl, nv, a2) : float3(0);
    return (s.colour * (1 - s.metal) * (1 - s.through) / PI * (1 - grey(share)) + gloss) * nl;
}

/// A slope of a rough mirror that `v` can see.
inline float3 facet(float3 n, float3 v, float a, float2 u) {
    float3 x, y;
    axes(n, x, y);
    float3 e = normalize(float3(a * dot(v, x), a * dot(v, y), dot(v, n)));
    float l2 = e.x * e.x + e.y * e.y;
    float3 t1 = l2 > 0 ? float3(-e.y, e.x, 0) / sqrt(l2) : float3(1, 0, 0), t2 = cross(e, t1);
    float r = sqrt(u.x), turn = 2 * PI * u.y, p1 = r * cos(turn), p2 = r * sin(turn), s = 0.5f * (1 + e.z);
    p2 = (1 - s) * sqrt(max(0.0f, 1 - p1 * p1)) + s * p2;
    float3 h = p1 * t1 + p2 * t2 + sqrt(max(0.0f, 1 - p1 * p1 - p2 * p2)) * e;
    h = normalize(float3(a * h.x, a * h.y, max(0.0f, h.z)));
    return h.x * x + h.y * y + h.z * n;
}

inline float glassShare(float cosine, float eta) { // eta: from over to
    float s2 = eta * eta * (1 - cosine * cosine);
    if (s2 >= 1) return 1;
    float c2 = sqrt(1 - s2);
    float a = (eta * cosine - c2) / (eta * cosine + c2), b = (cosine - eta * c2) / (cosine + eta * c2);
    return 0.5f * (a * a + b * b);
}

inline float3 lamps(thread const Surface& s, float3 v, float3 from, thread const World& w, constant Frame& f,
                    thread Chance& chance) {
    uint count = f.counts.x;
    if (count == 0) return 0;
    // One lamp of all, more often the ones that matter here.
    float total = 0, kept = 0;
    uint pick = 0;
    for (uint n = 0; n < count; n++) {
        float3 to = w.lights[n].at.xyz - s.p;
        float weight = grey(w.lights[n].colour.rgb) / max(dot(to, to), 1e-4f);
        if (s.through <= 0 && dot(to, s.face) < -abs(w.lights[n].at.w)) weight = 0;
        total += weight;
        if (weight > 0 && chance.one() * total < weight) { pick = n; kept = weight; }
    }
    if (kept <= 0) return 0;
    constant Light& lamp = w.lights[pick];
    float3 q;
    float share = 1;
    if (lamp.at.w < 0) { // a pane
        float2 u = chance.two() * 2 - 1;
        q = lamp.at.xyz + lamp.across.xyz * u.x + lamp.along.xyz * u.y;
        float3 out = normalize(cross(lamp.across.xyz, lamp.along.xyz));
        share = abs(dot(out, normalize(q - s.p))) * 4 * length(lamp.across.xyz) * length(lamp.along.xyz);
    } else {
        float2 u = chance.two();
        q = lamp.at.xyz + lamp.at.w * around(normalize(s.p - lamp.at.xyz), u.x, 2 * PI * u.y);
    }
    float3 to = q - s.p;
    float d2 = max(dot(to, to), 1e-6f), d = sqrt(d2);
    float3 l = to / d, light = sends(s, v, l);
    if (all(light <= 0) || blocked(w, from, l, d * 0.999f - max(lamp.at.w, 0.0f) * 0.2f)) return 0;
    return light * lamp.colour.rgb * share / d2 * (total / kept);
}

// MARK: One sample

inline float3 sample(float3 from, float3 dir, thread const World& w, constant Frame& f,
                     uint2 pixel, thread Chance& chance, thread bool& plain) {
    float3 light = 0, carried = 1;
    bool sharp = true, counted = false, wet = false, straight = true;
    float travelled = 0;
    uint fires = 0;
    uint bounces = f.counts.y, index = f.size.z, flags = f.counts.z, seed = f.size.w;
    float3 drinks = f.waterSwallows.rgb;
    for (uint depth = 0; depth < bounces; depth++) {
        Meeting m = meet(from, dir, SEEN, w, f, travelled);
        float far = m.any ? m.t : 1e6f;
        if (wet) {
            // Water takes the red out and gives a little blue-green back.
            float3 passed = exp(-drinks * min(far, 400.0f));
            float3 given = f.waterColour.rgb * f.waterSwallows.w
                * (f.ambient.rgb * 2 * PI + sunlightAt(w, f, 0) * max(f.sun.y, 0.0f) * (flags & NO_SUN ? 0.0f : 1.0f));
            light += carried * given * (1 - passed) / PI;
            carried *= passed;
        } else if (straight && (flags & (HAS_AIR | HAS_MIST | HAS_CLOUD))) {
            Veil c = { float3(0), float3(1), far };
            if (flags & HAS_CLOUD) c = clouds(from, dir, far, m.any, w, f, chance);
            bool any = grey(c.through) < 0.999f;
            if (flags & (HAS_AIR | HAS_MIST)) {
                // The table of the sky has the air in it already.
                float end = any ? c.depth : (m.any ? far : (flags & HAS_MIST ? 6000.0f : 0.0f));
                Veil h = haze(from, dir, 0, end, w, f, chance, depth == 0 ? 2 : 1);
                light += carried * h.light;
                carried *= h.through;
                light += carried * c.light;
                carried *= c.through;
                if (any && m.any) {
                    Veil g = haze(from, dir, end, far, w, f, chance, 1);
                    light += carried * g.light;
                    carried *= g.through;
                }
            } else { light += carried * c.light; carried *= c.through; }
        }
        if (!m.any) {
            light += carried * skyOf(from, dir, w, f, sharp, sharp && !counted);
            plain = depth == 0;
            break;
        }
        thread Surface& s = m.s;
        travelled += m.t;
        float3 v = -dir;
        bool front = dot(s.face, v) > 0;
        float lift = max(1e-4f, 2e-6f * (length(s.p) + travelled));

        if (s.kind == FLAME || s.kind == STREAK || s.kind == SMOKE) {
            // Fire can be seen through.
            if (sharp) light += carried * s.glow;
            from = s.p + dir * lift;
            if (++fires > 60) break;
            depth--;
            continue;
        }
        if (s.kind == WATER || s.kind == GLASS) {
            float3 n = front ? s.n : -s.n;
            if (dot(n, v) < 0.02f) n = normalize(n + v * (0.03f - dot(n, v)));
            float a = s.rough;
            if (s.kind == WATER && front && !(flags & NO_SUN)) {
                Surface t = s; t.colour = 0; t.shine = 0.02f; t.through = 0; t.metal = 0; t.n = n; t.rough = sqrt(a);
                float2 u = chance.two();
                float3 l = around(f.sun.xyz, 1 - u.x * (1 - cos(f.sun.w)), 2 * PI * u.y);
                float3 got = sends(t, v, l);
                if (grey(got) > 1e-5f && !blocked(w, s.p + s.face * lift, l, 200000))
                    light += carried * got * sunlightAt(w, f, 0) * throughCloud(s.p, l, w, f, 0.5f);
            }
            float foam = s.kind == WATER ? s.glow.x * f.waterColour.a : 0;
            if (foam > 0 && chance.one() < foam) {
                s.kind = PLAIN; s.colour = 0.93f; s.glow = 0; s.rough = 0.9f; s.shine = 0; s.through = 0; s.metal = 0;
                s.n = n;
            } else {
                float3 h = a > 0 ? facet(n, v, a, chance.two()) : n;
                float eta = front ? 1 / 1.33f : 1.33f;
                if (s.kind == GLASS) eta = front ? 1 / s.shine : s.shine;
                float share = glassShare(abs(dot(v, h)), eta);
                if (chance.one() < share) {
                    dir = reflect(dir, h);
                    if (dot(dir, front ? s.face : -s.face) <= 0) dir = normalize(dir + 2 * (front ? s.face : -s.face) * 0.05f);
                    from = s.p + (front ? s.face : -s.face) * lift;
                    // The sun has been counted, since the water is not quite smooth.
                    if (s.kind == WATER) counted = true;
                    straight = true;
                } else {
                    if (s.kind == WATER && front && f.waterSwallows.w < 0) { // deep: whatever goes in comes back as its colour
                        light += carried * s.colour * (f.ambient.rgb * 2 * PI
                            + sunlightAt(w, f, 0) * max(f.sun.y, 0.0f) * (flags & NO_SUN ? 0.0f : 1.0f)) / PI;
                        break;
                    }
                    dir = normalize(refract(dir, h, eta));
                    from = s.p - (front ? s.face : -s.face) * lift;
                    if (s.kind == WATER) wet = front;
                    else carried *= s.colour;
                }
                continue;
            }
        }

        if (!front) { s.face = -s.face; }
        if (dot(s.n, s.face) < 0) s.n = -s.n;
        if (dot(s.n, v) < 0.01f) s.n = normalize(s.n + v * (0.02f - dot(s.n, v)));
        if (any(s.glow > 0)) light += carried * s.glow * (sharp || !s.lamp ? 1.0f : 0.0f);
        float3 start = s.p + s.face * lift;

        // The sun or the moon.
        if (!(flags & NO_SUN) && f.sun.y > -0.04f) {
            float2 u = depth == 0 ? spread(pixel, index, 2, seed) : chance.two();
            float3 l = around(f.sun.xyz, 1 - u.x * (1 - cos(f.sun.w)), 2 * PI * u.y);
            float3 got = sends(s, v, l);
            if (any(got > 0)) {
                float3 off = dot(s.face, l) > 0 ? start : s.p - s.face * lift;
                if (!blocked(w, off, l, 200000)) {
                    float3 arrives = sunlightAt(w, f, s.p.y) * throughCloud(s.p, l, w, f, chance.one());
                    if (wet || (flags & HAS_CAUSTICS && s.p.y < f.water.x)) {
                        constexpr sampler wrap(filter::linear, address::repeat);
                        float down = f.water.x - s.p.y;
                        float3 in = refract(-l, float3(0, 1, 0), 1 / 1.33f);
                        float2 top = s.p.xz - in.xz / in.y * -down;
                        float bright = w.caustics.sample(wrap, top / f.water.y, level(0)).r;
                        arrives *= exp(-drinks * down / max(0.3f, -in.y)) * 0.97f * bright;
                    }
                    light += carried * got * arrives;
                }
            }
        }
        light += carried * lamps(s, v, start, w, f, chance);

        // Onwards.
        if (depth + 1 >= bounces) break;
        float2 u = depth == 0 ? spread(pixel, index, 3, seed) : chance.two();
        float3 f0 = mix(float3(s.shine), s.colour, s.metal);
        float glossy = s.metal > 0.5f ? 1.0f
            : (s.shine > 0 ? clamp(grey(mirrorShare(f0, max(dot(s.n, v), 0.0f))) * (1 - 0.6f * s.rough), 0.03f, 0.95f) : 0.0f);
        if (chance.one() < glossy) {
            float a = max(square(s.rough), 1e-3f);
            float3 h = facet(s.n, v, a, u);
            dir = reflect(dir, h);
            float nl = dot(s.n, dir);
            if (nl <= 0 || dot(s.face, dir) <= 0) break;
            float a2 = a * a, nv = max(dot(s.n, v), 1e-3f);
            float g1 = 2 * nv / (nv + sqrt(a2 + (1 - a2) * nv * nv));
            float g2 = hidden(nl, nv, a2) * 4 * nl * nv;
            carried *= mirrorShare(f0, dot(v, h)) * g2 / max(g1, 1e-4f) / glossy;
            from = start;
            sharp = a < 0.02f && f.counts.x == 0; counted = true; straight = a < 0.05f && depth == 0;
        } else {
            carried *= s.colour * (1 - s.metal) / (1 - glossy);
            if (chance.one() < s.through) { dir = cosineAround(-s.n, u); from = s.p - s.face * lift; }
            else {
                dir = cosineAround(s.n, u); from = start;
                if (dot(dir, s.face) < 0) dir = reflect(dir, s.face);
            }
            sharp = false; straight = false;
        }
        if (depth > 1) {
            float stay = min(0.95f, max(max(carried.x, carried.y), carried.z));
            if (chance.one() > stay) break;
            carried /= stay;
        }
    }
    return light;
}

kernel void trace(constant Frame& f [[buffer(0)]], constant uint2* tiles [[buffer(1)]],
                  instance_acceleration_structure tree [[buffer(2)]],
                  const device Instance* instances [[buffer(3)]],
                  const device packed_float3* positions [[buffer(4)]],
                  const device packed_float3* normals [[buffer(5)]],
                  const device packed_float2* places [[buffer(6)]],
                  const device uint* indices [[buffer(7)]],
                  const device ushort* materialOf [[buffer(8)]],
                  constant Material* materials [[buffer(9)]],
                  constant Light* lights [[buffer(10)]],
                  constant float4* sunAt [[buffer(11)]],
                  device float4* film [[buffer(12)]],
                  texture2d<float> sky [[texture(0)]], texture2d<float> veil [[texture(1)]],
                  texture3d<float> billows [[texture(2)]], texture2d<float> waves [[texture(3)]],
                  texture2d<float> caustics [[texture(4)]],
                  uint3 id [[thread_position_in_grid]]) {
    uint2 pixel = id.xy + tiles[id.z];
    if (any(pixel >= f.size.xy)) return;
    World w = { tree, instances, positions, normals, places, indices, materialOf, materials, lights, sunAt,
                sky, veil, waves, caustics, billows };
    Chance chance(pixel, f.size.z, f.size.w);
    // Light from a little more than the pixel itself, as a lens gives it.
    float2 u = spread(pixel, f.size.z, 0, f.size.w);
    float2 tent = float2(u.x < 0.5f ? sqrt(2 * u.x) - 1 : 1 - sqrt(2 - 2 * u.x),
                         u.y < 0.5f ? sqrt(2 * u.y) - 1 : 1 - sqrt(2 - 2 * u.y));
    float2 at = (float2(pixel) + 0.5f + tent * 0.9f) / float2(f.size.xy) * 2 - 1;
    float3 dir = f.forward.xyz + f.right.xyz * at.x - f.up.xyz * at.y;
    float3 from = f.eye.xyz;
    if (f.eye.w > 0) {
        float3 sharp = from + dir * f.right.w;
        float2 l = spread(pixel, f.size.z, 1, f.size.w);
        float r = sqrt(l.x), a = 2 * PI * l.y;
        from += (normalize(f.right.xyz) * cos(a) + normalize(f.up.xyz) * sin(a)) * r * f.eye.w;
        dir = sharp - from;
    }
    bool plain = false; // nothing but sky: the sun may outshine everything else
    float3 light = sample(from, normalize(dir), w, f, pixel, chance, plain);
    if (!all(isfinite(light))) light = 0;
    float top = max(max(light.x, light.y), light.z);
    float most = f.forward.w * (plain ? 160 : 1);
    if (top > most) light *= most / top;
    uint where = pixel.y * f.size.x + pixel.x;
    float4 old = f.size.z == 0 ? float4(0) : film[where];
    film[where] = old + float4(light, 1);
}
