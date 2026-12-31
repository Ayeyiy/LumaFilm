#include <metal_stdlib>
using namespace metal;

struct LUTVertexOut {
    float4 position [[position]];
    float2 uv;
};

// Fullscreen triangle (covers the whole render target with three vertices).
vertex LUTVertexOut lumaLUTVertex(uint vid [[vertex_id]]) {
    float2 p = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
    LUTVertexOut vout;
    vout.position = float4(p, 0.0, 1.0);
    vout.uv = float2((p.x + 1.0) * 0.5, (1.0 - p.y) * 0.5);
    return vout;
}

// Applies the 3D LUT to sRGB-encoded values and mixes with the base by strength.
// params.x = strength (0…1), params.y = LUT size N.
fragment float4 lumaLUTFragment(LUTVertexOut vertexIn [[stage_in]],
                                texture2d<float> source [[texture(0)]],
                                texture3d<float> cube [[texture(1)]],
                                constant float4 &params [[buffer(0)]]) {
    constexpr sampler srcSampler(filter::nearest, address::clamp_to_edge);
    constexpr sampler cubeSampler(filter::linear, address::clamp_to_edge);
    float4 base = source.sample(srcSampler, vertexIn.uv);
    float3 rgb = clamp(base.rgb, 0.0, 1.0);
    float n = params.y;
    // Map [0, 1] onto the texel centres of the 3D table so hardware trilinear
    // filtering reproduces the .cube definition exactly.
    float3 coord = (rgb * (n - 1.0) + 0.5) / n;
    float3 graded = cube.sample(cubeSampler, coord).rgb;
    return float4(mix(base.rgb, graded, params.x), base.a);
}
