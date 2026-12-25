// From light to a picture: glare of the lens, exposure, the curve, grain.

struct Look {
    float4 light;   // exposure, warmth, tint, saturation
    float4 curve;   // contrast, how far shadows are lifted, black, how much highlights fade to white
    float4 lens;    // glare, falloff to the corners, grain, sharpening
    float4 more;    // glow near bright things, seed, colour fringe, how much grain is taken out
};

kernel void shrink(texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],
                   uint2 id [[thread_position_in_grid]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 size = float2(to.get_width(), to.get_height()), uv = (float2(id) + 0.5f) / size, d = 0.5f / size;
    float4 sum = from.sample(smooth, uv) * 4;
    sum += from.sample(smooth, uv + float2(d.x, d.y)) + from.sample(smooth, uv + float2(-d.x, d.y));
    sum += from.sample(smooth, uv + float2(d.x, -d.y)) + from.sample(smooth, uv + float2(-d.x, -d.y));
    to.write(sum / 8, id);
}
kernel void grow(texture2d<float> from [[texture(0)]], texture2d<float> own [[texture(1)]],
                 texture2d<float, access::write> to [[texture(2)]], constant float& keep [[buffer(0)]],
                 uint2 id [[thread_position_in_grid]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 uv = (float2(id) + 0.5f) / float2(to.get_width(), to.get_height());
    float2 d = 1.0f / float2(from.get_width(), from.get_height());
    float4 sum = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++)
        sum += from.sample(smooth, uv + float2(x, y) * d) * (x == 0 ? 2.0f : 1.0f) * (y == 0 ? 2.0f : 1.0f);
    to.write(mix(own.sample(smooth, uv), sum / 16, keep), id);
}
kernel void unfold(const device float4* film [[buffer(0)]], constant uint2& size [[buffer(1)]],
                   texture2d<float, access::write> to [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
    float4 c = film[id.y * size.x + id.x];
    to.write(float4(c.rgb / max(c.a, 1.0f), 1), id);
}

/// Takes grain out where the neighbours look alike, as a phone does in the dark. `calm.x` is how much
/// two places may differ, `calm.y` the exposure.
kernel void quieten(texture2d<float> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],
                    constant float2& calm [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    int2 last = int2(from.get_width(), from.get_height()) - 1, here = int2(id);
    float3 marks[49];
    for (int y = 0; y < 7; y++) for (int x = 0; x < 7; x++) {
        float3 c = from.read(uint2(clamp(here + int2(x, y) - 3, int2(0), last))).rgb;
        marks[y * 7 + x] = log2(c * calm.y + 0.03f);
    }
    float3 sum = 0;
    float all = 0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float apart = 0;
        for (int b = -1; b <= 1; b++) for (int a = -1; a <= 1; a++) {
            float3 d = marks[(y + b + 3) * 7 + x + a + 3] - marks[(b + 3) * 7 + a + 3];
            apart += dot(d, d);
        }
        float w = exp(-apart / 27 / (calm.x * calm.x)) * exp(-float(x * x + y * y) / 6);
        sum += from.read(uint2(clamp(here + int2(x, y), int2(0), last))).rgb * w;
        all += w;
    }
    to.write(float4(sum / all, 1), id);
}

inline float curve(float x, float contrast) {
    // A soft S over the logarithm of light, as film and phones have it.
    float stops = log2(max(x, 1e-6f) / 0.18f);
    return 1 / (1 + exp(0.36f - stops * contrast * 0.68f));
}

kernel void develop(texture2d<float> film [[texture(0)]], texture2d<float> glare [[texture(1)]],
                    texture2d<float> soft [[texture(2)]], texture2d<float, access::write> out [[texture(3)]],
                    constant Look& look [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 size = float2(out.get_width(), out.get_height()), uv = (float2(id) + 0.5f) / size;
    float2 middle = (uv - 0.5f) * size / max(size.x, size.y);
    float r2 = dot(middle, middle);
    float2 px = 1 / float2(film.get_width(), film.get_height());
    float2 fringe = middle * look.more.z * r2;
    float3 c = float3(film.sample(smooth, uv + fringe).r, film.sample(smooth, uv).g, film.sample(smooth, uv - fringe).b);
    // What a phone does to edges, a little.
    float3 blur = (film.sample(smooth, uv + float2(1.2f, 0) * px).rgb + film.sample(smooth, uv - float2(1.2f, 0) * px).rgb
        + film.sample(smooth, uv + float2(0, 1.2f) * px).rgb + film.sample(smooth, uv - float2(0, 1.2f) * px).rgb) / 4;
    float lb = grey(blur), lc = grey(c);
    float edge = clamp((lc - lb) / max(lb + lc, 1e-6f), -0.25f, 0.25f);
    c *= 1 + look.lens.w * edge;
    float3 wide = glare.sample(smooth, uv).rgb, close = soft.sample(smooth, uv).rgb;
    c = mix(c, wide, look.lens.x);
    c = mix(c, close, look.more.x);
    c *= 1 - look.lens.y * r2 * 2;
    // The phone lifts what is dark next to what is bright.
    float around_ = max(grey(wide) * look.light.x, 1e-4f);
    c *= look.light.x * pow(clamp(around_ / 0.18f, 0.02f, 50.0f), -look.curve.y);
    float w = look.light.y, t = look.light.z;
    c *= float3(1 + w, 1 - 0.12f * abs(w) - t, 1 - w * 0.95f);
    c = max(c, 0.0f);
    // Bright colours lose their colour before they lose their light.
    float g = grey(c);
    c = mix(c, float3(g), 0.06f);
    float peak = max(max(c.r, c.g), c.b);
    c = mix(c, float3(peak), look.curve.w * ramp(log2(max(peak, 1e-5f)), 0.3f, 6.0f));
    float3 s = float3(curve(c.r, look.curve.x), curve(c.g, look.curve.x), curve(c.b, look.curve.x));
    float lowest = curve(0.0008f, look.curve.x);
    s = saturate((s - lowest * look.curve.z) / (0.985f - lowest * look.curve.z));
    float gs = grey(s);
    s = saturate(mix(float3(gs), s, look.light.w));
    // Grain: more of it in the dark, never in white.
    uint seed = uint(look.more.y);
    float3 h = hash3(float3(id.x, id.y, seed)), k = hash3(float3(id.x / 2, id.y / 2, seed + 9));
    float bell = (h.x + h.y + h.z - 1.5f) + 0.6f * (k.x + k.y + k.z - 1.5f);
    float3 tone = (h - 0.5f) * 0.35f;
    s += (bell * 0.6f + tone) * look.lens.z * (1 - 0.7f * gs) * (0.35f + 0.65f * ramp(gs, 0.0f, 0.12f));
    s += (hash3(float3(id.y, id.x, seed + 5)) - 0.5f) / 255;
    out.write(float4(saturate(s), 1), id);
}
