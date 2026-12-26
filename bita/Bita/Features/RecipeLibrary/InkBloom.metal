/**
 * [INPUT]: 接收 透明花纹的预乘色、花纹画布尺寸、时间、扩散量、显色量、洇墨幅度、减少动态效果设置和墨源种子。
 * [OUTPUT]: 提供 inkBloomReveal，按扩散量显露花纹，并按显色量沿同一水路显色。
 * [POS]: RecipeLibrary 的花纹着色入口。输出预乘色，由 SwiftUI 叠在静态素盘上。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#include <metal_stdlib>
using namespace metal;

// ============================================================================
// 噪声基元
// ============================================================================

static float inkHash(float2 point) {
    return fract(sin(dot(point, float2(127.1f, 311.7f))) * 43758.5453f);
}

static float inkNoise(float2 point) {
    float2 cell = floor(point);
    float2 fraction = fract(point);
    float2 blend = fraction * fraction * (3.0f - 2.0f * fraction);
    const float2 axis = float2(127.1f, 311.7f);
    float4 corners = dot(cell, axis) + float4(0.0f, axis.x, axis.y, axis.x + axis.y);
    float4 values = fract(sin(corners) * 43758.5453f);
    return mix(mix(values.x, values.y, blend.x), mix(values.z, values.w, blend.x), blend.y);
}

// 标量噪声的旋度。无散度位移让墨迹像水流一样绕行，而不是被拉伸。
static float2 inkCurl(float2 point) {
    const float e = 0.35f;
    float n = inkNoise(point);
    float nx = inkNoise(point + float2(e, 0.0f));
    float ny = inkNoise(point + float2(0.0f, e));
    return float2(ny - n, -(nx - n)) / e;
}

// ============================================================================
// 墨源布局
// ============================================================================

constant int kInkSourceCount = 3;
// 两个主墨源错峰落下，第三个小墨源最后补入汇合缝。
constant float kInkSourceDelay[kInkSourceCount] = { 0.0f, 0.13f, 0.30f };
constant float kInkSourceRadius[kInkSourceCount] = { 0.22f, 0.46f, 0.58f };
constant float kInkSourceSpeed[kInkSourceCount] = { 1.0f, 0.92f, 0.70f };
// 距离映射系数。最远可见像素约在扩散量 0.9 时被浸润。
constant float kInkArrivalScale = 0.85f;

// 到达时间场：每个像素被最早到达的墨源浸润。灰纹与显色共用此场，颜色永远沿水路前进。
struct InkField {
    float arrival;
    float dot;
};

static InkField inkField(float2 p, float time, float seed, float bleed, float active) {
    // 流场缓慢漂移，前缘在扩散停顿时仍持续蠕动。
    float2 drift = float2(0.045f, -0.032f) * time;
    float2 q = p + 0.075f * bleed * inkCurl(p * 1.7f + seed + drift);
    float grain = 0.65f * inkNoise(q * 5.0f + seed) + 0.35f * inkNoise(q * 10.3f - seed);
    float hairs = inkNoise(q * 19.0f + seed * 1.7f);

    float baseAngle = 6.2831853f * inkHash(float2(seed, 1.3f));
    float arrival = 10.0f;
    float dotAlpha = 0.0f;
    for (int i = 0; i < kInkSourceCount; ++i) {
        float jitter = inkHash(float2(seed, float(i) * 7.1f + 2.9f));
        float angle = baseAngle + 2.25f * float(i) + 0.6f * (jitter - 0.5f);
        float2 center = kInkSourceRadius[i] * (0.8f + 0.4f * jitter) * float2(cos(angle), sin(angle));
        float2 offset = q - center;
        float dist = length(offset);
        float2 direction = offset / max(dist, 0.0001f);
        // 沿纸纤维方向出现快慢不一的瓣状水舌。
        float lobe = inkNoise(direction * 2.4f + seed + float(i) * 5.3f);
        float speed = kInkSourceSpeed[i] * (1.0f + bleed * 0.38f * (lobe - 0.5f));
        float d = dist / max(0.4f, speed);
        // Washburn 毛细减速：前缘半径按 √t 推进。
        float delay = kInkSourceDelay[i] * (0.85f + 0.3f * jitter);
        float t = delay + kInkArrivalScale * (0.45f * d + 0.55f * d * d);
        arrival = min(arrival, t);
        float bloom = smoothstep(delay, delay + 0.012f, active) * (1.0f - smoothstep(delay + 0.03f, delay + 0.12f, active));
        dotAlpha = max(dotAlpha, (1.0f - smoothstep(0.008f, 0.026f, dist)) * bloom);
    }
    // 纸面颗粒与毛细触须让前缘呈羽状。
    arrival += bleed * (0.05f * (grain - 0.5f) - 0.035f * pow(hairs, 4.0f));
    return { arrival, dotAlpha * 0.28f };
}

// 前缘三层：外侧淡湿晕、积墨环、已浸润内区。
struct InkFront {
    float cover;
    float rim;
};

static InkFront inkFront(float arrival, float progress) {
    if (progress <= 0.0f) return { 0.0f, 0.0f };
    if (progress >= 0.995f) return { 1.0f, 0.0f };
    float edge = progress - arrival;
    float width = min(0.034f, 0.006f + progress * 0.10f);
    float core = smoothstep(-width, width, edge);
    float halo = 0.2f * smoothstep(-3.5f * width, -0.5f * width, edge);
    float rim = smoothstep(-width, 0.0f, edge) * (1.0f - smoothstep(0.0f, 4.0f * width, edge));
    float settle = smoothstep(0.93f, 0.995f, progress);
    return { mix(max(core, halo), 1.0f, settle), rim * (1.0f - settle) };
}

[[ stitchable ]] half4 inkBloomReveal(
    float2 position, half4 color, float2 size, float time, float progress, float chroma,
    float bleed, float reduceMotion, float seed
) {
    if (chroma >= 0.995f) return color;
    float alpha = float(color.a);
    float active = chroma > 0.0f ? chroma : progress;
    // 墨点只在两个阶段开头出现，透明像素此后无需求值。
    if (alpha <= 0.0f && active > 0.45f) return half4(0.0h);
    float2 p = (2.0f * position - size) / max(1.0f, min(size.x, size.y));
    float t = reduceMotion > 0.5f ? 0.0f : time;

    InkField field = inkField(p, t, seed, bleed, active);
    InkFront water = inkFront(field.arrival, progress);
    InkFront pigment = inkFront(field.arrival + 0.015f, chroma);
    float pigmentCover = min(pigment.cover, water.cover);

    float3 rgb = float3(color.rgb);
    float gray = dot(rgb, float3(0.299f, 0.587f, 0.114f));
    // 积墨环在前缘加深墨色，内区随浸润回落。
    float darken = 1.0f - 0.10f * max(water.rim, 0.6f * pigment.rim);
    // 灰纹提亮并降低不透明度，像淡墨；显色时回到原色与原透明度。
    float wash = mix(0.55f, 1.0f, pigmentCover);
    float softGray = mix(gray, alpha, 0.35f);
    float3 result = mix(float3(softGray), rgb, pigmentCover) * water.cover * darken * wash;
    float a = alpha * water.cover * wash;
    float ink = field.dot * (1.0f - a);
    return half4(half3(result + 0.32f * ink), half(a + ink));
}
