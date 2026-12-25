// What every shader here shares: the picture's settings, chance, and noise.
#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

constant float PI = 3.14159265358979f;

/// One picture. Only float4 and uint, so that Swift and Metal agree on the layout.
struct Frame {
    float4 eye;         // where the camera is; radius of the lens
    float4 right;       // half the width of the view at distance one; distance in focus
    float4 up;          // half its height; seconds since the clip began
    float4 forward;     // where it looks; brightest value one sample may have
    float4 sun;         // towards the sun or the moon; angular radius
    float4 sunlight;    // how much its light is scaled; how bright the stars are
    float4 air;         // molecules, particles (1 is a clear day); height of level zero in km; share of light that goes on forwards
    float4 mist;        // extinction per metre at its foot; how fast it thins with height; its foot; patchiness
    float4 mistColour;  // what it does not swallow; how much of the light of the sky it gets
    float4 cloud;       // foot, top, extinction per metre, cover
    float4 cloudShape;  // size of the billows, drift x and z, kind: 0 heaps, 1 a sea of cloud
    float4 cirrus;      // cover, size, stretch, direction
    float4 ambient;     // mean light of the sky; unused
    float4 water;       // level, width of the wave tile, strength of the waves, roughness
    float4 waterSwallows; // absorption per metre; how much light it gives back
    float4 waterColour; // colour of deep water; foam
    float4 extra[4];    // whatever a scene needs
    uint4 size;         // width, height, this sample, seed
    uint4 counts;       // lights, bounces, flags, unused
};

constant uint HAS_CLOUD = 1, HAS_STARS = 2, HAS_VEIL = 4, HAS_MIST = 8, HAS_AIR = 16,
              HAS_CAUSTICS = 32, ROUND_LENS = 64, NO_SUN = 128, BLACK_SKY = 256;

// MARK: Chance

inline uint scramble(uint v) {
    v = v * 747796405u + 2891336453u;
    uint w = ((v >> ((v >> 28u) + 4u)) ^ v) * 277803737u;
    return (w >> 22u) ^ w;
}

/// The first few numbers of every sample are spread evenly over the picture's
/// samples, the rest are plain chance.
struct Chance {
    uint state, index, turn;
    Chance(uint2 pixel, uint index_, uint seed) {
        state = scramble(pixel.x + scramble(pixel.y + scramble(seed)));
        index = index_;
        turn = 0;
    }
    float one() {
        state = scramble(state + index * 7919u + turn++);
        return float(state >> 8) * (1.0f / 16777216.0f);
    }
    float2 two() { return float2(one(), one()); }
};

/// Evenly spread pairs: a lattice that is moved for every pixel.
inline float2 spread(uint2 pixel, uint index, uint slot, uint seed) {
    uint h = scramble(pixel.x + scramble(pixel.y + scramble(slot * 31u + seed)));
    float2 shift = float2(float(h >> 16), float(h & 0xffffu)) / 65536.0f;
    float2 step = float2(0.7548776662466927f, 0.5698402909980532f);
    return fract(shift + step * float(index & 0xffffu) + 0.5f);
}

// MARK: Noise

inline float hash1(float3 p) {
    uint3 q = uint3(int3(floor(p)));
    uint h = scramble(q.x + scramble(q.y + scramble(q.z)));
    return float(h >> 8) * (1.0f / 16777216.0f);
}
inline float hash1(float2 p) { return hash1(float3(p, 17.0f)); }
inline float3 hash3(float3 p) {
    uint3 q = uint3(int3(floor(p)));
    uint h = scramble(q.x + scramble(q.y + scramble(q.z)));
    uint i = scramble(h + 1u), j = scramble(h + 2u);
    return float3(float(h >> 8), float(i >> 8), float(j >> 8)) * (1.0f / 16777216.0f);
}

/// Smooth noise from -1 to 1 and how it changes along each axis.
inline float4 noised(float3 x) {
    float3 i = floor(x), w = fract(x);
    float3 u = w * w * w * (w * (w * 6.0f - 15.0f) + 10.0f);
    float3 du = 30.0f * w * w * (w * (w - 2.0f) + 1.0f);
    float a = hash1(i), b = hash1(i + float3(1, 0, 0));
    float c = hash1(i + float3(0, 1, 0)), d = hash1(i + float3(1, 1, 0));
    float e = hash1(i + float3(0, 0, 1)), f = hash1(i + float3(1, 0, 1));
    float g = hash1(i + float3(0, 1, 1)), h = hash1(i + float3(1, 1, 1));
    float k0 = a, k1 = b - a, k2 = c - a, k3 = e - a;
    float k4 = a - b - c + d, k5 = a - c - e + g, k6 = a - b - e + f;
    float k7 = -a + b + c - d + e - f - g + h;
    float value = k0 + k1 * u.x + k2 * u.y + k3 * u.z + k4 * u.x * u.y + k5 * u.y * u.z
        + k6 * u.z * u.x + k7 * u.x * u.y * u.z;
    float3 change = du * float3(
        k1 + k4 * u.y + k6 * u.z + k7 * u.y * u.z,
        k2 + k5 * u.z + k4 * u.x + k7 * u.z * u.x,
        k3 + k6 * u.x + k5 * u.y + k7 * u.x * u.y);
    return float4(value * 2.0f - 1.0f, change * 2.0f);
}
inline float noise(float3 x) { return noised(x).x; }
inline float noise(float2 x) { return noised(float3(x, 3.7f)).x; }

constant float3x3 TURN = float3x3(
    float3(0.00f, 0.80f, 0.60f), float3(-0.80f, 0.36f, -0.48f), float3(-0.60f, -0.48f, 0.64f));

/// Noise on noise, each layer finer and weaker, with its slope.
inline float4 layered(float3 x, int layers, float weaker = 0.5f) {
    float value = 0, height = 1, total = 0, finer = 1;
    float3 slope = 0;
    float3x3 back = float3x3(1.0f);
    for (int n = 0; n < layers; n++) {
        float4 one = noised(x);
        value += height * one.x;
        slope += height * finer * (back * one.yzw);
        total += height;
        height *= weaker;
        finer *= 2.03f;
        x = TURN * x * 2.03f;
        back = back * transpose(TURN);
    }
    return float4(value, slope) / total;
}

/// Distance to the nearest and the second nearest of points strewn one to a cell.
inline float3 cells(float2 x) {
    float2 i = floor(x), f = fract(x);
    float near = 8, next = 8, name = 0;
    for (int b = -1; b <= 1; b++) for (int a = -1; a <= 1; a++) {
        float2 g = float2(a, b);
        float3 h = hash3(float3(i + g, 5.0f));
        float2 r = g + h.xy - f;
        float d = dot(r, r);
        if (d < near) { next = near; near = d; name = h.z; } else if (d < next) { next = d; }
    }
    return float3(sqrt(near), sqrt(next), name);
}

// MARK: Small helpers

inline float grey(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }
inline float square(float x) { return x * x; }
inline float ramp(float x, float a, float b) { return smoothstep(a, b, x); }

inline void axes(float3 n, thread float3& a, thread float3& b) {
    float s = n.z >= 0 ? 1.0f : -1.0f, p = -1.0f / (s + n.z), q = n.x * n.y * p;
    a = float3(1 + s * n.x * n.x * p, s * q, -s * n.x);
    b = float3(q, s + n.y * n.y * p, -n.y);
}
inline float3 around(float3 n, float cosine, float turn) {
    float3 a, b;
    axes(n, a, b);
    float s = sqrt(max(0.0f, 1 - cosine * cosine));
    return normalize(a * (s * cos(turn)) + b * (s * sin(turn)) + n * cosine);
}
inline float3 cosineAround(float3 n, float2 u) {
    return around(n, sqrt(max(0.0f, 1 - u.x)), 2 * PI * u.y);
}
/// How much light a cloud of particles sends on at an angle.
inline float phase(float cosine, float g) {
    float d = 1 + g * g - 2 * g * cosine;
    return (1 - g * g) / (4 * PI * d * sqrt(d));
}
