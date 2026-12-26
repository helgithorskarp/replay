/// The globe's shaders, compiled when the globe is first drawn.
///
/// Kept as source so the project builds with a stock Xcode: compiling a
/// `.metal` file needs a separate toolchain download, and these few functions
/// compile in a moment on the phone that draws them.
/// `GlobeShaderTests` compiles this text, so a typo fails a test, not a launch.
enum GlobeShader {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

// Three things are drawn, back to front, on black:
// the ground, one triangle over the stage in which every pixel works out for
// itself whether it is earth, the light around it or neither, so the outline
// is a circle at any size;
// the land, one disc for each dot, lying on the ground and so narrower the
// further it stands to the side;
// and the lights, one glow and one core for each place.

struct Frame {
    float4x4 modelView;
    float4x4 projection;
    float2   stage;      // pixels
    float    shift;      // pixels this part of the stage is moved down
    float    distance;   // of the camera, in radii
    float    alpha;
    float    halo;       // 1 when the earth is whole
    float    dotSize;    // pixels
    float    core;       // pixels across a light, from the smallest ...
    float    coreGrowth; // ... to what the heaviest place adds
    float    glow;
    float    glowGrowth;
    float    apart;      // pixels for one radius, on the ground in front
    float    point;      // pixels in a point
    float    icon;       // 1 as the icon, 0 as the earth by night
};

// Where the light comes from, on the screen: the upper left.
constant float2 lightSide = float2(-0.66, 0.75);

// The stage goes out into black above and below, for the times the ground
// runs past its edges.
static float inFrame(float y, float height) {
    float t = y / height;
    return smoothstep(0.0, 0.14, t) * smoothstep(0.0, 0.2, 1.0 - t);
}

// How much of the upper left there is in a direction from the earth's middle.
static float side(float2 direction, float from, float to) {
    float l = length(direction);
    return l < 1e-5 ? 0.0 : smoothstep(from, to, dot(direction / l, lightSide));
}

// How much of the icon is left on a place of the ground. Night falls over it
// from the lower right, and the side the light comes from is the last to go.
static float dusk(float3 at, float icon) {
    if (icon <= 0.0) return 0.0;
    const float soft = 0.30;
    float lit = 0.5 + 0.5 * dot(at, normalize(float3(-0.62, 0.70, 0.35)));
    float front = mix(1.0 + soft, -soft, icon);
    return smoothstep(front - soft, front + soft, lit);
}

// The ground.

vertex float4 globe_ground_vertex(uint vid [[vertex_id]]) {
    return float4(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0, 0.0, 1.0);
}

fragment float4 globe_ground_fragment(
    float4 position [[position]],
    constant Frame &f [[buffer(0)]]
) {
    float2 pixel = position.xy - float2(0.0, f.shift);
    float2 q = ((pixel / f.stage * 2.0 - 1.0) * float2(1.0, -1.0)
                + float2(f.projection[2][0], f.projection[2][1]))
        / float2(f.projection[0][0], f.projection[1][1]);
    float3 ray = normalize(float3(q, -1.0));
    // How close this line of sight comes to the middle of the earth, in radii.
    float h = f.distance * length(ray.xy);
    float width = max(length(float2(dfdx(h), dfdy(h))), 1e-6);
    float disc = 1.0 - smoothstep(-0.75, 0.75, (h - 1.0) / width);

    float facing = sqrt(max(1.0 - h * h, 0.0));
    float3 hit = ray * (f.distance * -ray.z - facing) + float3(0.0, 0.0, f.distance);
    float day = dot(hit, normalize(float3(-0.52, 0.60, 0.61)));

    // Night, a little lighter on the side the light comes from, and a thin
    // air along that limb.
    float3 earth = mix(float3(0.036, 0.043, 0.064), float3(0.086, 0.104, 0.154),
                       smoothstep(-0.55, 1.0, day));
    float air = side(hit.xy, -0.45, 0.95);
    earth += float3(0.118, 0.152, 0.232) * air * pow(1.0 - facing, 3.2);
    float edge = (1.0 - h) / width / f.point;
    earth += float3(0.180, 0.206, 0.250) * air * air * exp(-edge * edge * 0.8);

    // The cream of the icon, lighter at the top. Its red is the last to go, as
    // in every evening.
    float icon = dusk(hit, f.icon);
    float3 cream = hit.y > 0.0
        ? mix(float3(1.0, 0.937, 0.839), float3(1.0, 0.980, 0.941), hit.y)
        : mix(float3(1.0, 0.937, 0.839), float3(1.0, 0.860, 0.690), -hit.y);
    earth = earth * (1.0 - icon) + cream * pow(float3(icon), float3(0.80, 1.50, 2.30));

    // The light around it, which has gone before the stage ends.
    float away = max(h - 1.0, 0.0);
    float gone = 1.0 - smoothstep(0.0, 0.80, away);
    float3 around = float3(0.082, 0.101, 0.158) * gone * gone
        * (0.62 * exp(-away * 11.0) + 0.38 * exp(-away * 2.4))
        * mix(0.16, 1.0, side(ray.xy, -0.9, 0.95)) * f.halo;

    float3 color = mix(around, earth, disc) * f.alpha
        * mix(inFrame(position.y, f.stage.y), 1.0, icon * disc);
    // A little fixed noise, less than one step of the screen, so that no
    // step shows in the dark.
    float grain = fract(52.9829189 * fract(dot(floor(position.xy), float2(0.06711056, 0.00583715))));
    return float4(max(color + (grain - 0.5) / 255.0 * step(0.0004, color.b), 0.0), 1.0);
}

// Sprites.

struct Sprite {
    float4 position [[position]];
    float  pointSize [[point_size]];
    float  size;     // the same: a fragment may not read the one above
    float4 color;
    float2 across;   // on the screen, the way the ground falls away
    float  facing;   // 1 seen from straight above, 0 at the limb
};

// Outside of everything, so that it costs nothing.
static Sprite unseen() {
    Sprite out;
    out.position = float4(2.0, 2.0, 2.0, 1.0);
    out.pointSize = 0.0; out.size = 0.0; out.color = 0.0; out.across = float2(1.0, 0.0); out.facing = 1.0;
    return out;
}

// The land.

vertex Sprite globe_land_vertex(
    uint vid [[vertex_id]],
    const device packed_float3 *dots [[buffer(1)]],
    constant Frame &f [[buffer(0)]]
) {
    float3 ground = float3(dots[vid]);
    float4 view = f.modelView * float4(ground, 1.0);
    float3 normal = (f.modelView * float4(ground, 0.0)).xyz;
    float3 toCamera = normalize(-view.xyz);
    float facing = dot(normal, toCamera);
    if (facing < 0.03) return unseen();

    Sprite out;
    out.position = f.projection * view;
    float3 fall = normal - toCamera * facing;
    out.across = length(fall.xy) < 1e-4 ? float2(1.0, 0.0) : normalize(fall.xy);
    out.facing = facing;
    // Room for the soft edge.
    out.size = f.dotSize * (f.distance - 1.0) / -view.z + 2.0;
    out.pointSize = out.size;

    float day = saturate(dot(normal, normalize(float3(-0.42, 0.52, 0.74))));
    float strength = smoothstep(0.03, 0.42, facing) * (0.36 + 0.64 * day)
        * (1.0 - dusk(normal, f.icon));
    float y = (1.0 - out.position.y / out.position.w) * 0.5 * f.stage.y + f.shift;
    out.color = float4(0.420, 0.460, 0.545, strength * inFrame(y, f.stage.y) * f.alpha);
    return out;
}

fragment float4 globe_land_fragment(
    Sprite in [[stage_in]], float2 coord [[point_coord]]
) {
    // A round dot painted on the ground, seen from the side.
    float2 p = (coord - 0.5) * float2(1.0, -1.0) * in.size;
    float u = dot(p, in.across);
    float along = length(p - u * in.across);
    float squashed = u / in.facing;
    float r = length(float2(squashed, along));
    float slope = r < 1e-4 ? 1.0
        : length(float2(squashed / in.facing, along)) / r;
    float radius = (in.size - 2.0) * 0.5;
    float cover = saturate(0.5 + (radius - r) / slope)
        * min(1.0, radius * in.facing * 2.0);
    float a = in.color.a * cover;
    return float4(in.color.rgb * a, a);
}

// The lights.

struct Light {
    packed_float3 place;
    float weight;   // 0..1, the logarithm of how many photographs
    float on;       // 0..1
    float apart;    // radii to the nearest light that is heavier
};

// Two lights that would lie on each other share the core of the heavier one,
// and each gets its own again when the camera is close enough to tell them
// apart.
static float ownCore(Light light, constant Frame &f) {
    return smoothstep(0.9, 1.7, light.apart * f.apart / f.core);
}

static Sprite sprite(Light light, float size, float strength, constant Frame &f) {
    float3 ground = float3(light.place);
    float4 view = f.modelView * float4(ground, 1.0);
    float3 normal = (f.modelView * float4(ground, 0.0)).xyz;
    float facing = dot(normal, normalize(-view.xyz));
    if (facing < 0.0 || strength <= 0.0) return unseen();
    Sprite out;
    out.position = f.projection * view;
    out.across = float2(1.0, 0.0);
    out.facing = 1.0;
    out.size = min(size, 511.0);
    out.pointSize = out.size;
    float y = (1.0 - out.position.y / out.position.w) * 0.5 * f.stage.y + f.shift;
    out.color = float4(1.0, 1.0, 1.0, strength * smoothstep(0.0, 0.22, facing)
                       * inFrame(y, f.stage.y) * f.alpha);
    return out;
}

vertex Sprite globe_glow_vertex(
    uint vid [[vertex_id]],
    const device Light *lights [[buffer(1)]],
    constant Frame &f [[buffer(0)]]
) {
    Light light = lights[vid];
    float on = light.on * light.on * (3.0 - 2.0 * light.on);
    return sprite(light, f.glow + f.glowGrowth * light.weight,
                  on * (0.62 + 0.22 * light.weight) * mix(0.3, 1.0, ownCore(light, f)), f);
}

fragment float4 globe_glow_fragment(
    Sprite in [[stage_in]], float2 coord [[point_coord]]
) {
    float d = length(coord - 0.5) * 2.0;
    float fall = saturate(1.0 - d);
    // #FF9A5C, close to the light and then a long way out to nothing.
    float a = in.color.a * (0.62 * exp(-d * d * 14.0) + 0.38 * fall) * fall;
    return float4(float3(1.0, 0.604, 0.361) * a, a);
}

vertex Sprite globe_core_vertex(
    uint vid [[vertex_id]],
    const device Light *lights [[buffer(1)]],
    constant Frame &f [[buffer(0)]]
) {
    Light light = lights[vid];
    float on = light.on * light.on * (3.0 - 2.0 * light.on);
    return sprite(light, f.core + f.coreGrowth * light.weight,
                  on * ownCore(light, f), f);
}

fragment float4 globe_core_fragment(
    Sprite in [[stage_in]], float2 coord [[point_coord]]
) {
    float d = length(coord - 0.5) * 2.0;
    // #FFEFD6, full in the middle and soft all the way out.
    float a = in.color.a * (1.0 - smoothstep(0.30, 1.0, d));
    return float4(float3(1.0, 0.937, 0.839) * a, a);
}
"""#
}
