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

// =====================================================================
// THE GLOBE's shaders. Three kinds of thing are drawn and nothing else:
// the body (a dark sphere with a lit limb, so the planet has volume
// before any light lands on it), points (land dots, his stars — one
// point sprite per real thing), and glows (his places, breathing).
//
// Cost discipline, same law as the Constellation: no offscreen passes,
// no blur filters, no full-screen fragment work. The fragment shaders
// here shade only the pixels inside their own sprites, and the body's
// limb light is VERTEX work stretched across a low-poly sphere.
// =====================================================================

struct Uniforms {
    float4x4 modelView;      // spin + camera elevation + dolly
    float4x4 projection;
    float3   lightDirection; // view space, normalized
    float    pointScale;     // pixels per unit at the globe's distance
    float    time;           // seconds, for the glow's breathing
    float    flareAmount;    // 0..1, the flare on the active place
    int      flareIndex;     // which glow is flaring, -1 for none
    float    globeAlpha;     // whole-globe fade for the cold open
    float    motion;         // 1 normally, 0 under Reduce Motion — stills
                             // the breathing without a second shader
};

// --- The body ---------------------------------------------------------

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
    // Limb lightening: the closer the surface turns away from the
    // camera, the more of the atmosphere's light it seems to hold.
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

// --- Points: land dots and his stars ----------------------------------

// One point of light. Land dots carry brightness in `weight`; his stars
// carry their lit state there (faint until Vision has looked, bright
// afterwards — the same honesty the sky's stars had).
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

    // Backside culling by alpha: a dot on the far side simply is not lit.
    // The wide threshold melts dots in and out across the limb while the
    // earth turns — a hard edge here reads as popping.
    float visible = smoothstep(0.04, 0.34, facing);

    // The same light the body implies, so land reads as a form.
    float lambert = saturate(dot(normal, u.lightDirection));
    float shade = 0.34 + 0.66 * lambert;

    // `pointScale` is contentScale × overview distance, so a sprite keeps
    // its authored size at overview and grows honestly as the camera
    // closes in.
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

// --- Glows: his places ------------------------------------------------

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

    // Breathing: a slow, small swell, out of phase across places.
    // Multiplied by `motion` so Reduce Motion holds every place still.
    float breathe = 1.0 + 0.07 * u.motion * sin(u.time * 0.9 + g.phase * 6.2831853);

    // The flare: the one place a story was just found at blooms.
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
    // A gaussian-ish falloff drawn in the sprite — glow with no blur pass.
    // Tight coefficient: a crisp warm core with a short skirt, not a bloom.
    // rgb and alpha share one term: the output stays valid premultiplied
    // alpha, or CoreAnimation re-brightens it in the composite.
    float mask = exp(-d * d * 7.0) * (1.0 - smoothstep(0.86, 1.0, d));
    float a = in.color.a * mask * 0.85;
    return float4(in.color.rgb * a, a);
}
"""#
}
