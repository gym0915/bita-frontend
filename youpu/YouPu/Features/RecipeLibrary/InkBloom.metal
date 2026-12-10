/**
 * [INPUT]: 接收 透明花纹的预乘色、花纹画布尺寸、时间、扩散量、显色量、洇墨幅度和减少动态效果设置。
 * [OUTPUT]: 提供 inkBloomReveal，按扩散量显露花纹，并按显色量从淡彩过渡到釉下全彩。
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

[[ stitchable ]] half4 inkBloomReveal(
    float2 position, half4 color, float2 size, float time, float progress, float chroma, float bleed, float reduceMotion
) {
    if (color.a <= 0.0h) {
        return half4(0.0h);
    }
    if (progress <= 0.0f) {
        return half4(0.0h);
    }
    if (progress >= 0.995f && chroma >= 0.995f) {
        return color;
    }

    float2 point = (2.0f * position - size) / max(1.0f, min(size.x, size.y));
    float t = reduceMotion > 0.5f ? 0.0f : time;
    float noise = inkBloomFBM(point * 4.0f + float2(t * 0.06f, -t * 0.05f));
    float distance = length(point) + (noise - 0.5f) * bleed * 1.5f;
    float front = mix(-0.10f, 1.05f, pow(progress, 0.92f));
    float delta = front - distance;
    float band = max(0.08f, bleed * 0.85f);
    float wash = smoothstep(-band, band * 0.55f, delta) * smoothstep(0.0f, 0.08f, progress);
    float settle = smoothstep(0.94f, 0.995f, progress);
    wash = mix(wash, 1.0f, settle);

    float alpha = float(color.a);
    float revealAlpha = alpha * wash;
    if (revealAlpha <= 0.0f) {
        return half4(0.0h);
    }

    float3 original = float3(color.rgb) / alpha;
    float luma = dot(original, float3(0.299f, 0.587f, 0.114f));
    float3 mutedColor = mix(float3(luma), original, 0.34f);
    mutedColor = mix(float3(0.96f, 0.95f, 0.93f), mutedColor, 0.82f);
    float3 activeColor = mix(mutedColor, original, smoothstep(0.0f, 0.995f, chroma));
    float edgeDistance = delta / (band * 0.42f);
    float wetEdge = exp(-edgeDistance * edgeDistance) * smoothstep(0.01f, 0.10f, progress);
    float3 result = activeColor * (1.0f - 0.09f * wetEdge * (1.0f - settle));
    return half4(half3(result * revealAlpha), half(revealAlpha));
}
