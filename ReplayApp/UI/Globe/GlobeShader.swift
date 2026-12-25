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

// Three kinds of thing are drawn: the body, a dark sphere with a lit limb;
// points, one sprite for each land dot and each photo's star; and glows,
// one for each place.
//
// No offscreen passes, no blur and no full-screen fragment work: a fragment
// shader here shades only the pixels of its own sprite, and the limb light
// is vertex work on a low-poly sphere.

struct Uniforms {
    float4x4 modelView;      // spin + camera elevation + dolly
    float4x4 projection;
    float3   lightDirection; // view space, normalized
    float    pointScale;     // pixels per unit at the globe's distance
    float    time;           // seconds, for the glow's breathing
    float    flareAmount;    // 0..1, the flare on the active place
    int      flareIndex;     // which glow is flaring, -1 for none
    float    globeAlpha;     // whole-globe fade for the cold open
    float    motion;         // 1 normally, 0 under Reduce Motion, which
                             // stills the breathing
};

// The body.

struct BodyVertexOut {
    float4 position [[position]];
    float3 color;
    float  alpha;
};

vertex BodyVertexOut globe_body_vertex(
    uint vid [[vertex_id]],
    const device float3 *vertices [[buffer(0)]],
    constant Uniforms &u [[buffer(1)]]
) {
    float3 p = vertices[vid];
    float4 view = u.modelView * float4(p, 1.0);
    float3 normal = normalize((u.modelView * float4(p, 0.0)).xyz);
    float3 toCamera = normalize(-view.xyz);
    // The further the surface turns away from the camera, the lighter it is.
    float rim = pow(1.0 - saturate(dot(normal, toCamera)), 2.1);
    float3 core = float3(0.038, 0.045, 0.065);
    float3 limb = float3(0.10, 0.12, 0.175);
    BodyVertexOut out;
    out.position = u.projection * view;
    out.color = mix(core, limb, rim);
    out.alpha = u.globeAlpha;
    return out;
}

fragment float4 globe_body_fragment(BodyVertexOut in [[stage_in]]) {
    return float4(in.color * in.alpha, in.alpha);
}

// Points: land dots and stars. `weight` is a land dot's brightness, or how
// lit a star is: faint until its photo has been looked at, bright afterwards.
struct PointIn {
    packed_float3 position;  // unit sphere
    float size;              // base radius in points at overview distance
    float weight;            // 0..1 brightness multiplier
};

struct PointVertexOut {
    float4 position [[position]];
    float  pointSize [[point_size]];
    float4 color;
};

vertex PointVertexOut globe_point_vertex(
    uint vid [[vertex_id]],
    const device PointIn *points [[buffer(0)]],
    constant Uniforms &u [[buffer(1)]],
    constant float4 &tint [[buffer(2)]]
) {
    PointIn p = points[vid];
    float3 pos = float3(p.position);
    float4 view = u.modelView * float4(pos, 1.0);
    float3 normal = normalize((u.modelView * float4(pos, 0.0)).xyz);
    float3 toCamera = normalize(-view.xyz);
    float facing = dot(normal, toCamera);

    PointVertexOut out;
    out.position = u.projection * view;

    // A dot on the far side is not lit. The threshold is wide so that dots
    // fade across the limb while the earth turns and do not pop.
    float visible = smoothstep(0.04, 0.34, facing);

    // Lit from the same side as the body, so land has a form.
    float lambert = saturate(dot(normal, u.lightDirection));
    float shade = 0.34 + 0.66 * lambert;

    // `pointScale` is contentScale × overview distance: a sprite has its own
    // size at overview and grows as the camera closes in.
    float scale = u.pointScale / max(-view.z, 0.001);
    out.pointSize = clamp(p.size * scale, 0.0, 96.0);
    float alpha = visible * shade * p.weight * u.globeAlpha;
    out.color = float4(tint.rgb, tint.a * alpha);
    return out;
}

fragment float4 globe_point_fragment(
    PointVertexOut in [[stage_in]],
    float2 coord [[point_coord]]
) {
    float d = length(coord - 0.5) * 2.0;
    // Soft disc: full in the middle, feathered edge, nothing outside.
    float mask = 1.0 - smoothstep(0.62, 1.0, d);
    return float4(in.color.rgb * in.color.a * mask, in.color.a * mask);
}

// Glows, one for each place.

struct GlowIn {
    packed_float3 position;
    float size;       // radius in points, already weighted by days lived
    float phase;      // decorrelates the breathing between places
};

vertex PointVertexOut globe_glow_vertex(
    uint vid [[vertex_id]],
    const device GlowIn *glows [[buffer(0)]],
    constant Uniforms &u [[buffer(1)]],
    constant float4 &tint [[buffer(2)]]
) {
    GlowIn g = glows[vid];
    float3 pos = float3(g.position);
    float4 view = u.modelView * float4(pos, 1.0);
    float3 normal = normalize((u.modelView * float4(pos, 0.0)).xyz);
    float3 toCamera = normalize(-view.xyz);
    float facing = dot(normal, toCamera);

    PointVertexOut out;
    out.position = u.projection * view;
    float visible = smoothstep(0.04, 0.3, facing);

    // Breathing: a slow, small swell, out of phase from place to place.
    // `motion` is 0 under Reduce Motion, which holds every place still.
    float breathe = 1.0 + 0.07 * u.motion * sin(u.time * 0.9 + g.phase * 6.2831853);

    // The place a post was just found at flares.
    float flare = (int(vid) == u.flareIndex) ? u.flareAmount : 0.0;
    float swell = breathe * (1.0 + 1.35 * flare);

    float scale = u.pointScale / max(-view.z, 0.001);
    out.pointSize = clamp(g.size * swell * scale, 0.0, 511.0);
    float alpha = visible * (0.62 + 0.38 * flare) * u.globeAlpha;
    out.color = float4(tint.rgb, tint.a * alpha);
    return out;
}

fragment float4 globe_glow_fragment(
    PointVertexOut in [[stage_in]],
    float2 coord [[point_coord]]
) {
    float d = length(coord - 0.5) * 2.0;
    // A Gaussian falloff drawn in the sprite, so no blur pass is needed: a
    // crisp warm core with a short skirt. Colour and alpha share one term, so
    // the output stays premultiplied; otherwise CoreAnimation brightens it.
    float mask = exp(-d * d * 7.0) * (1.0 - smoothstep(0.86, 1.0, d));
    float a = in.color.a * mask * 0.85;
    return float4(in.color.rgb * a, a);
}
"""#
}
