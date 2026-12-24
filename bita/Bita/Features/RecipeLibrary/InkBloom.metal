/**
 * [INPUT]: 接收 透明花纹的预乘色、花纹画布尺寸、时间、扩散量、显色量、洇墨幅度和减少动态效果设置。
 * [OUTPUT]: 提供 inkBloomReveal，按扩散量显露花纹，并按显色量从灰纹中心沿毛细分支显色。
 * [POS]: RecipeLibrary 的花纹着色入口。输出预乘色，由 SwiftUI 叠在静态素盘上。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#include <metal_stdlib>
using namespace metal;

static float inkBloomNoise(float2 point) {
    float2 cell = floor(point);
    float2 fraction = fract(point);
    float2 blend = fraction * fraction * (3.0f - 2.0f * fraction);
    const float2 axis = float2(127.1f, 311.7f);
    float4 corners = dot(cell, axis) + float4(0.0f, axis.x, axis.y, axis.x + axis.y);
    float4 values = fract(sin(corners) * 43758.5453f);
    return mix(mix(values.x, values.y, blend.x), mix(values.z, values.w, blend.x), blend.y);
}

static float inkBloomFBM(float2 point) {
    float sum = 0.0f;
    float weight = 0.5f;
    for (int octave = 0; octave < 4; ++octave) {
        sum += weight * inkBloomNoise(point);
        point = float2(0.8f * point.x - 0.6f * point.y, 0.6f * point.x + 0.8f * point.y);
        point = point * 2.03f + float2(7.2f, 3.4f);
        weight *= 0.5f;
    }
    return sum / 0.9375f;
}

// 固定每个位置的浸润顺序。长纤维先吸墨，短纤维随后填补间隙。
static float inkWash(float2 p, float progress, float time, float seed, float bleed) {
    if (progress <= 0.0f) return 0.0f;
    if (progress >= 0.995f) return 1.0f;
    float r = length(p);
    float2 direction = p / max(r, 0.0001f);
    float grain = inkBloomFBM(p * 5.0f + seed);
    float2 fiber = direction + (grain - 0.5f) * float2(0.32f, -0.24f);
    float lobes = inkBloomNoise(fiber * 3.1f + seed);
    float vein = 1.0f - abs(2.0f * inkBloomNoise(fiber * 8.5f + seed + r * 1.2f) - 1.0f);
    float hairs = inkBloomNoise(fiber * 22.0f + p * 3.0f + seed);
    float speed = 1.0f + bleed * (2.0f * (lobes - 0.5f) + 1.3f * (grain - 0.5f)
                      + pow(vein, 5.0f) + 0.6f * (hairs - 0.5f));
    float arrival = r / max(0.5f, speed);
    float edge = progress - arrival;
    float width = min(0.032f, 0.004f + progress * 0.11f);
    float core = smoothstep(-width, width, edge);
    float wet = smoothstep(-2.8f * width, width, edge);
    float seep = 0.19f + 0.12f * sin(time * 1.3f + hairs * 6.28f + grain * 9.0f);
    return mix(mix(core, wet, seep), 1.0f, smoothstep(0.93f, 0.995f, progress));
}

[[ stitchable ]] half4 inkBloomReveal(
    float2 position, half4 color, float2 size, float time, float progress, float chroma, float bleed, float reduceMotion
) {
    if (chroma >= 0.995f) return color;
    float2 p = (2.0f * position - size) / max(1.0f, min(size.x, size.y));
    float t = reduceMotion > 0.5f ? 0.0f : time;
    float alpha = float(color.a);
    float active = chroma > 0.0f ? chroma : progress;
    // 纹理中心有留白时，让极小的墨点短暂可见。
    float dotAlpha = (1.0f - smoothstep(0.006f, 0.022f, length(p)))
        * smoothstep(0.0f, 0.012f, active) * (1.0f - smoothstep(0.025f, 0.11f, active)) * 0.28f;
    if (alpha <= 0.0f && dotAlpha <= 0.0f) return half4(0.0h);
    float coverage = inkWash(p, progress, t, 3.7f, bleed);
    float pigment = inkWash(p, chroma, t, 19.4f, bleed);
    float3 rgb = float3(color.rgb);
    float gray = dot(rgb, float3(0.299f, 0.587f, 0.114f));
    float3 result = mix(float3(gray), rgb, pigment) * coverage;
    float a = alpha * coverage;
    float ink = dotAlpha * (1.0f - a);
    return half4(half3(result + 0.32f * ink), half(a + ink));
}
