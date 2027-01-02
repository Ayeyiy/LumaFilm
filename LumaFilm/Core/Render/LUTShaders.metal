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

// Vintage-lens optical pass, evaluated on sRGB-encoded values (same texture
// domain as the LUT pass). Parameters:
//   p0 = (distortion, lateral CA, edge softness, vignette)
//   p1 = (veiling glare, texelW, texelH, aspect)
fragment float4 lumaLensFragment(LUTVertexOut vertexIn [[stage_in]],
                                 texture2d<float> source [[texture(0)]],
                                 constant float4 &p0 [[buffer(0)]],
                                 constant float4 &p1 [[buffer(1)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float2 uv = vertexIn.uv;
    float2 c = uv - 0.5;
    float aspect = p1.w;
    // Normalised radius: 0 at the centre, 1 at the corners.
    float2 ca = float2(c.x * aspect, c.y);
    float r2 = clamp(dot(ca, ca) / (0.25 * (aspect * aspect + 1.0)), 0.0, 1.0);
    float r = sqrt(r2);

    // Barrel distortion: sample slightly towards the centre at the edges.
    float k = p0.x;
    float2 base = c / (1.0 + k * r2);

    float chroma = p0.y;
    float2 uvG = 0.5 + base;
    float2 uvR = 0.5 + base * (1.0 + chroma * r2);
    float2 uvB = 0.5 + base * (1.0 - chroma * r2);

    float3 centre = float3(source.sample(lin, uvR).r,
                           source.sample(lin, uvG).g,
                           source.sample(lin, uvB).b);

    // Field curvature: corner softness grows with r^2; a small 12-tap disc
    // blur is blended in proportionally once the radius is visible.
    float soft = p0.z * r2 * float(min(1.0 / p1.y, 1.0 / p1.z));
    float3 rgb = centre;
    if (soft > 0.35) {
        float2 texel = float2(p1.y, p1.z);
        float3 sum = float3(0.0);
        for (int i = 0; i < 12; i++) {
            float a = float(i) * 2.39996323;
            float t = sqrt((float(i) + 0.5) / 12.0);
            float2 off = float2(cos(a), sin(a)) * t * soft * texel;
            sum.r += source.sample(lin, uvR + off).r;
            sum.g += source.sample(lin, uvG + off).g;
            sum.b += source.sample(lin, uvB + off).b;
        }
        float blend = clamp(soft, 0.0, 1.0);
        rgb = mix(centre, sum / 12.0, blend);
    }

    // Natural optical vignetting (cos^4-like falloff, smoothed at the centre).
    float vig = 1.0 - p0.w * smoothstep(0.05, 1.25, r2);
    rgb *= vig;

    // Veiling glare: scatter lifts blacks and compresses contrast.
    float g = p1.x;
    rgb = rgb * (1.0 - 0.22 * g) + float3(0.09 * g);

    return float4(clamp(rgb, 0.0, 1.0), 1.0);
}
