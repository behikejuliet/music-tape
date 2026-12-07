#include <metal_stdlib>
using namespace metal;

// Fluid album-colour field for the Now Playing backdrop.
// One domain-warped flow field, four palette anchors, bass energy modulation,
// a vignette so the type keeps its contrast, and a whisper of grain to stop
// OLED banding. Compiled into default.metallib and called from SwiftUI's
// `.colorEffect`, which keeps the whole thing on the GPU.

static float mt_hash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

[[ stitchable ]] half4 musicTapeFluid(float2 pos,
                                      half4 color,
                                      float2 size,
                                      float time,
                                      half4 c0,
                                      half4 c1,
                                      half4 c2,
                                      half4 c3,
                                      float energy,
                                      float amount)
{
    float2 uv = pos / max(size, float2(1.0));
    float2 p = uv * 1.9 - 1.0;

    float t = time * 0.14;
    float e = energy;

    // Domain warp: the field bends around itself instead of sliding.
    float2 q = float2(sin(p.y * 1.7 + t * 1.30), cos(p.x * 1.5 - t * 1.10));
    float2 r = p + q * (0.55 + e * 0.60);

    float w0 = 0.5 + 0.5 * sin(r.x * 1.9 + r.y * 1.1 + t * 2.0);
    float w1 = 0.5 + 0.5 * cos(r.y * 1.7 - r.x * 0.8 - t * 1.6);
    float w2 = 0.5 + 0.5 * sin((r.x + r.y) * 1.3 + t * 2.4);

    float3 col = mix(float3(c0.rgb), float3(c1.rgb), w0);
    col = mix(col, float3(c2.rgb), w1 * 0.75);
    col = mix(col, float3(c3.rgb), w2 * 0.55);

    // Vignette anchored slightly above centre, where the artwork sits.
    float2 d = uv - float2(0.5, 0.42);
    float vig = 1.0 - smoothstep(0.12, 0.92, length(d));
    col *= 0.52 + 0.72 * vig;

    // Bass lifts the core colour without washing out the type.
    col += (float3(c0.rgb) + float3(c3.rgb)) * 0.09 * e;

    // Grain.
    col += (mt_hash(pos + time) - 0.5) * 0.012;

    return half4(half3(col * amount), 1.0);
}
