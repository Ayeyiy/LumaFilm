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

// Vintage-lens optical pass, evaluated on sRGB-encoded values. Used for stills
// and exports only (`LensRenderer`, private command buffer); the live
// viewfinder runs the same optics on the CPU (`CPULens` in CPUColorLUT.swift).
//
// Two passes, mirroring CPULens:
//   pass 1 `lumaLensFragment`  : barrel distortion, lateral CA, field-curvature
//                                corner softness -> smooth intermediate
//   pass 2 `lumaSwirlFragment` : highlight swirl bokeh (arc smear of the
//                                bright points, growing toward the corners
//                                with comet-like weights), natural vignetting
//                                and veiling glare.
// Parameters:
//   p0 = (distortion, lateral CA, edge softness, vignette)
//   p1 = (veiling glare, texelW, texelH, aspect)
//   p2 = (swirl, hasSubjectMask, 0, 0)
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
    return float4(clamp(rgb, 0.0, 1.0), 1.0);
}

// Pass 2: highlight swirl bokeh + vignetting + veiling glare.
// Real Helios swirl turns bright out-of-focus points (speculars, gaps of
// light, string lights) into comet-like arcs rotating around the optical
// axis; mid/dark scene content keeps its structure. So only highlights take
// the arc smear: luminance weight = smoothstep(0.52, 0.86, luma), mask weight
// *= (1 - subjectMask), sweep in pixels = swirl * r^2 * min(W, H), 12 taps
// from head (weight 1) to tail (weight e^-0.6), arc boosted 1.9x so the
// smeared highlight still reads as a bright bokeh streak. The centre
// (r^2 -> 0) is untouched.
fragment float4 lumaSwirlFragment(LUTVertexOut vertexIn [[stage_in]],
                                  texture2d<float> source [[texture(0)]],
                                  texture2d<float> guardMask [[texture(1)]],
                                  constant float4 &p0 [[buffer(0)]],
                                  constant float4 &p1 [[buffer(1)]],
                                  constant float4 &p2 [[buffer(2)]]) {
    constexpr sampler lin(filter::linear, address::clamp_to_edge);
    float2 uv = vertexIn.uv;
    float2 c = uv - 0.5;
    float aspect = p1.w;
    float2 ca = float2(c.x * aspect, c.y);
    float r2 = clamp(dot(ca, ca) / (0.25 * (aspect * aspect + 1.0)), 0.0, 1.0);

    float3 base = source.sample(lin, uv).rgb;
    float luma = dot(base, float3(0.2126, 0.7152, 0.0722));
    float weight = smoothstep(0.52, 0.86, luma);
    float swirl = p2.x;
    float3 rgb = base;
    if (swirl > 0.002 && weight > 0.002) {
        if (p2.y > 0.5) {
            weight *= 1.0 - clamp(guardMask.sample(lin, uv).r, 0.0, 1.0);
        }
        if (weight > 0.002) {
            float w = 1.0 / p1.y;
            float h = 1.0 / p1.z;
            float minDim = min(w, h);
            float2 cp = float2(c.x * w, c.y * h);
            float rpx = length(cp);
            float sweep = (swirl * r2 * minDim) / max(rpx, 1.0);
            const int taps = 12;
            float3 sum = float3(0.0);
            float wsum = 0.0;
            for (int i = 0; i < taps; i++) {
                float s = float(i) / float(taps - 1);
                float a = sweep * s;
                float cs = cos(a);
                float sn = sin(a);
                float2 rp = float2(cp.x * cs - cp.y * sn, cp.x * sn + cp.y * cs);
                float2 ruv = float2(rp.x / w + 0.5, rp.y / h + 0.5);
                float wt = exp(-0.6 * s);
                sum += source.sample(lin, ruv).rgb * wt;
                wsum += wt;
            }
            float3 arc = clamp((sum / wsum) * 1.9, 0.0, 1.0);
            rgb = mix(base, arc, weight);
        }
    }

    // Natural optical vignetting (cos^4-like falloff, smoothed at the centre).
    float vig = 1.0 - p0.w * smoothstep(0.05, 1.25, r2);
    rgb *= vig;

    // Veiling glare: scatter lifts blacks and compresses contrast.
    float g = p1.x;
    rgb = rgb * (1.0 - 0.22 * g) + float3(0.09 * g);

    return float4(clamp(rgb, 0.0, 1.0), 1.0);
}
