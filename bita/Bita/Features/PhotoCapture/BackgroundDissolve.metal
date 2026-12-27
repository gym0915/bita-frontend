/**
 * [INPUT]: depends on metal_stdlib and SwiftUI/SwiftUI_Metal.h
 * [OUTPUT]: provides dissolveVertex/dissolveFragment and stitchable shaders recognitionGlare, latticeOrbit, edibleCausalRipple, edibleLiquidFlow, edibleStickerLift, edibleLiquidRipple (rollback option), walnutLacquerShutter
 * [POS]: unified GPU shader library for capture, subject extraction, and walnut lacquer shutter seal within Features/PhotoCapture
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;
struct Uniforms { float2 viewport; float2 imageSize; float2 imageOrigin; float2 center; float progress; float cell; };
struct Vertex { float4 position [[position]]; float2 uv; float alpha; };
float noise(float n) { return fract(sin(n * 127.1f) * 43758.5453f); }
vertex Vertex dissolveVertex(uint vertexID [[vertex_id]], uint instance [[instance_id]], constant Uniforms &u [[buffer(0)]]) {
    const float2 corners[6] = {float2(0,0),float2(1,0),float2(0,1),float2(1,0),float2(1,1),float2(0,1)};
    float columns = ceil(u.imageSize.x / u.cell);
    float2 origin = float2(fmod(float(instance), columns), floor(float(instance) / columns)) * u.cell;
    float2 size = min(float2(u.cell), u.imageSize - origin);
    float2 local = corners[vertexID] * size;
    float2 midpoint = origin + size * 0.5f;
    float distance = length(midpoint / u.imageSize - u.center);
    float delay = (1.0f - min(distance * 1.5f, 1.0f)) * 0.16f + noise(instance + 1) * 0.04f;
    float t = clamp((u.progress - delay) / (1.0f - delay), 0.0f, 1.0f);
    float angle = (noise(instance + 7) - 0.5f) * t * 2.0f;
    float2 offset = (local - size * 0.5f) * (1.0f - t * 0.6f);
    offset = float2(offset.x * cos(angle) - offset.y * sin(angle), offset.x * sin(angle) + offset.y * cos(angle));
    float2 direction = normalize(midpoint - u.center * u.imageSize + float2(0.01f));
    float2 movement = direction * (20.0f + noise(instance + 9) * 60.0f) * t * t;
    movement += float2(noise(instance + 3) - 0.5f, noise(instance + 5) - 0.5f) * 25.0f * t;
    float2 point = u.imageOrigin + midpoint + offset + movement;
    Vertex out;
    out.position = float4(point.x / u.viewport.x * 2 - 1, 1 - point.y / u.viewport.y * 2, 0, 1);
    out.uv = (origin + local) / u.imageSize;
    out.alpha = 1 - smoothstep(0.15f, 1.0f, t);
    return out;
}
fragment float4 dissolveFragment(Vertex in [[stage_in]], texture2d<float> photo [[texture(0)]], texture2d<float> mask [[texture(1)]], constant uint &usesVisionAlpha [[buffer(0)]], constant float3 &sourceFrame [[buffer(1)]]) {
    constexpr sampler sample(filter::linear, address::clamp_to_edge);
    float4 color = photo.sample(sample, in.uv);
    float4 maskColor = mask.sample(sample, in.uv);
    float alpha = (1 - (usesVisionAlpha != 0 ? maskColor.a : maskColor.r)) * in.alpha * color.a;
    // 仅裁去原图圆角，不裁切向外飞散后的粒子位置。
    float radius = min(sourceFrame.z, min(sourceFrame.x, sourceFrame.y) * 0.5f);
    float2 q = abs((in.uv - 0.5f) * sourceFrame.xy) - sourceFrame.xy * 0.5f + radius;
    float edge = length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - radius;
    alpha *= 1.0f - smoothstep(-0.5f, 0.5f, edge);
    return float4(color.rgb * alpha, alpha);
}

// 五次平滑核心叠加宽幅柔光，保留 React Bits streak 的亮度轮廓。
float glareBump(float t, float halfWidth) {
    float x = clamp(1.0f - abs(t - 0.5f) / halfWidth, 0.0f, 1.0f);
    return x * x * x * (x * (x * 6.0f - 15.0f) + 10.0f);
}
[[ stitchable ]] half4 recognitionGlare(float2 position, half4 color, float2 size,
                                       float time, float duration, float interval, float radius) {
    float phase = fmod(max(time, 0.0f), interval);
    if (phase > duration || color.a == 0) return color;
    float progress = (1.0f - cos(M_PI_F * clamp(phase / duration, 0.0f, 1.0f))) * 0.5f;
    float2 direction = float2(-0.70710678f, -0.70710678f);
    float band = max(8.0f, length(size) * 0.3f);
    float reach = dot(size, abs(direction)) * 0.5f + band * 0.5f + 2.0f;
    float t = (dot(position - size * 0.5f, direction) - mix(-reach, reach, progress)) / band + 0.5f;
    float profile = glareBump(t, 0.156f) + 0.32f * glareBump(t, 0.5f);
    float r = min(radius, min(size.x, size.y) * 0.5f);
    float2 q = abs(position - size * 0.5f) - size * 0.5f + r;
    float edge = length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
    float rim = smoothstep(-1.5f, -0.5f, edge);
    half light = half(clamp(profile * mix(0.5f, 0.9f, rim), 0.0f, 1.0f));
    // 预乘 alpha 的 screen 混色，保持透明区域不发白。
    return half4(color.rgb + (color.a - color.rgb) * light, color.a);
}

// 3×3 orbit 使用 90ms 步长和 1.2 倍间隔；中心单元为空。
[[ stitchable ]] half4 latticeOrbit(float2 position, half4 color, float elapsed, float reduceMotion) {
    int2 cell = int2(floor(position / 8.0));
    float2 local = fmod(position, 8.0) - 3.0;
    if (cell.x > 2 || cell.y > 2 || (cell.x == 1 && cell.y == 1)) return half4(0);
    float edge = 1.0 - smoothstep(2.5, 3.0, length(local));
    const int order[9] = {0, 1, 2, 7, 0, 3, 6, 5, 4};
    float phase = fract((elapsed / 0.864) - float(order[cell.y * 3 + cell.x]) / 8.0);
    float wave = reduceMotion > 0.5 ? 0.6 : (phase < 0.62 ? sin(phase / 0.62 * 3.14159265) : 0.0);
    return color * half(edge * (0.15 + 0.85 * wave));
}

static float sparkleHash21(float2 p) {
    p = fract(p * float2(127.34f, 311.71f));
    p += dot(p, p + 34.53f);
    return fract(p.x * p.y);
}

static float sparkleLayer(float2 pos, float cellSize, float time, float threshold, bool starCross) {
    float2 cellID = floor(pos / cellSize);
    float2 cellUV = fract(pos / cellSize) - 0.5f;
    float rnd = sparkleHash21(cellID);
    if (rnd < threshold) { return 0.0f; }

    float2 jitter = float2(sparkleHash21(cellID + 13.7f), sparkleHash21(cellID + 29.1f)) - 0.5f;
    float2 p = cellUV - jitter * 0.42f;
    float d = length(p);

    float speed = 3.2f + rnd * 3.6f;
    float twinkle = pow(0.5f + 0.5f * sin(time * speed + rnd * 43.0f), 3.4f);

    float core = smoothstep(0.16f, 0.015f, d);
    if (starCross) {
        float crossX = exp(-abs(p.y) * 26.0f) * smoothstep(0.32f, 0.0f, abs(p.x));
        float crossY = exp(-abs(p.x) * 26.0f) * smoothstep(0.32f, 0.0f, abs(p.y));
        core = max(core, (crossX + crossY) * 0.65f);
    }
    return core * twinkle;
}

// -------------------------------------------------------------------------
// 可食部分提取水波高度场：多波列毛细重力波 + 域扰动微澜，全平面 C∞ 连续
// -------------------------------------------------------------------------
static float edibleWaterHeight(
    float2 pos,
    float2 center,
    float focusRadius,
    float minSide,
    float time
) {
    // 起始相位略微前移，首帧即呈现自然晕开的清透涟漪
    float t = max(time, 0.0f) + 0.62f;

    // 1. 重叠因果水滴波列（3 组交错落点，波列相互干涉，全程无静止空窗）
    const float period = 1.28f;
    const float2 dropOffsets[5] = {
        float2( 0.00f,  0.00f),
        float2( 0.22f, -0.15f),
        float2(-0.20f,  0.15f),
        float2( 0.16f,  0.20f),
        float2(-0.16f, -0.18f)
    };
    float wavelength = clamp(minSide * 0.108f, 26.0f, 38.0f);
    float k = 6.2831853f / wavelength;
    float speed = focusRadius * 0.88f;

    float pulseIdx = floor(t / period);
    float age0 = t - pulseIdx * period;

    float h = 0.0f;
    for (int j = 0; j < 3; j++) {
        int idx = int(pulseIdx) - j;
        if (idx < 0) { continue; }
        float age = age0 + float(j) * period;
        float2 dropCenter = center + dropOffsets[idx % 5] * focusRadius;
        float2 d = pos - dropCenter;

        // 双曲平滑半径确保圆心处梯度归零，消除中心针孔伪影
        float r2 = dot(d, d);
        float r = sqrt(r2 + 25.0f) - 5.0f;
        float2 u = d / sqrt(r2 + 4.0f);

        // 轻度流体相位扰动，使波环自然柔和而非机械同心圆
        float organic = (2.6f * (u.x * u.x - u.y * u.y) * sin(t * 0.62f + float(idx) * 1.9f)
                       + 2.2f * (2.0f * u.x * u.y) * cos(t * 0.48f - float(idx) * 2.3f))
                       * smoothstep(10.0f, 46.0f, r);
        float distBehind = speed * age - max(0.0f, r + organic);

        // C2 平滑行波包络：波前柔顺过渡，波后携带 3-4 道水环，随后圆心自然归于平静
        float leadEnv = smoothstep(-10.0f, 16.0f, distBehind);
        if (leadEnv <= 0.001f) { continue; }
        float tailDist = max(0.0f, distBehind - 12.0f);
        float packetWidth = wavelength * 2.15f;
        float tailEnv = exp(-(tailDist * tailDist) / (packetWidth * packetWidth));
        float timeFade = smoothstep(0.0f, 0.14f, age) * exp(-age * 0.56f);
        float radialSpread = rsqrt(1.0f + r / (focusRadius * 0.62f));

        // 二阶 Stokes 波形（波峰紧致、波谷圆润）+ 轻度毛细色散
        float phase = k * distBehind * (1.0f + 0.08f * exp(-tailDist / (wavelength * 1.3f)));
        float stokes = sin(phase) + 0.24f * sin(2.0f * phase - 0.30f);
        float dropCenterSoft = 1.0f - 0.22f * exp(-r2 / 140.0f);
        h += stokes * leadEnv * tailEnv * timeFade * radialSpread * dropCenterSoft;
    }

    // 2. 持续流动的相位耦合微澜（打破网格规律，保持整片水膜灵动通透）
    float2 p = pos - center;
    float s1 = sin(dot(p, float2( 0.092f,  0.046f)) - t * 1.85f);
    float s2 = sin(dot(p, float2(-0.064f,  0.114f)) - t * 2.25f + 1.3f);
    float s3 = sin(dot(p, float2( 0.132f, -0.096f)) - t * 2.75f + 2.7f + 0.65f * s1);
    float s4 = sin(dot(p, float2(-0.148f, -0.084f)) - t * 3.15f + 4.2f + 0.65f * s2);
    float ambient = s1 * 0.34f + s2 * 0.28f + s3 * 0.22f + s4 * 0.16f + 0.18f * (s1 * s2 - s3 * s4);
    float ambientMask = mix(0.55f, 1.0f, 1.0f - smoothstep(focusRadius * 0.85f, focusRadius * 1.38f, length(p)));

    return h + ambient * (0.34f * ambientMask);
}

/// 可食部分提取中（默认）：清透物理水面光学——Snell 梯度折射 + 视差水下焦散 + 天光镜面高光 + 菲涅尔水膜。
[[ stitchable ]] half4 edibleCausalRipple(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float2 focusCenterNorm,
    float focusRadiusNorm,
    float time,
    float reduceMotion
) {
    float minSide = max(1.0f, min(size.x, size.y));
    float2 center = focusCenterNorm * size;
    float focusRadius = max(32.0f, focusRadiusNorm * minSide);
    float distCenter = length(position - center);

    // 焦外器皿沿平滑遮罩
    float outsideMask = smoothstep(focusRadius * 0.88f, focusRadius * 1.36f, distCenter);
    float insideMask = 1.0f - outsideMask;

    if (reduceMotion > 0.5f) {
        half4 base = layer.sample(position);
        if (base.a <= 0.001h) { return half4(0.0h); }
        float a = float(base.a);
        float3 rgb = float3(base.rgb) / a;
        float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));
        rgb = mix(rgb, float3(luma) * 0.96f + 0.02f, outsideMask * 0.18f);
        rgb = min(rgb + float3(0.985f, 0.996f, 0.985f) * (0.05f * insideMask), 1.0f);
        return half4(half3(rgb * a), base.a);
    }

    // 1. 中心差分 5 点采样获取精确水面坡度（统一驱动 Snell 折射与表面法线）
    const float eps = 1.35f;
    float hR = edibleWaterHeight(position + float2(eps, 0.0f), center, focusRadius, minSide, time);
    float hL = edibleWaterHeight(position - float2(eps, 0.0f), center, focusRadius, minSide, time);
    float hD = edibleWaterHeight(position + float2(0.0f, eps), center, focusRadius, minSide, time);
    float hU = edibleWaterHeight(position - float2(0.0f, eps), center, focusRadius, minSide, time);
    float2 grad = float2(hR - hL, hD - hU) / (2.0f * eps);
    float slopeMag = length(grad);
    float3 N = normalize(float3(-grad.x * 3.25f, -grad.y * 3.25f, 1.0f));

    // 2. Snell 折射位移（沿负梯度聚散，外沿与容器边界平滑收敛避免器皿剪影凹凸或硬切）
    float edgeDist = min(min(position.x, size.x - position.x), min(position.y, size.y - position.y));
    float boxFade = smoothstep(0.0f, 16.0f, edgeDist);
    float2 rawDisp = -grad * (44.0f * mix(0.18f, 1.0f, insideMask) * boxFade);
    float rawLen = length(rawDisp);
    float2 disp = rawLen > 0.0001f ? rawDisp * ((12.5f * tanh(rawLen / 12.5f)) / rawLen) : float2(0.0f);
    float2 sampleG = position + disp;

    half4 base = layer.sample(sampleG);
    if (base.a <= 0.001h) { return half4(0.0h); }
    float a = float(base.a);
    float3 rgb = float3(base.rgb) / a;

    // 3. 清水光学比例微色散（仅在陡峭水波斜坡展开，外缘零溢色）
    float dispLen = length(disp);
    float chromaPx = min(dispLen * 0.11f * mix(0.25f, 1.0f, insideMask), 1.0f);
    if (chromaPx > 0.08f) {
        float2 chromaVec = (disp / dispLen) * chromaPx;
        half4 cR = layer.sample(sampleG + chromaVec);
        half4 cB = layer.sample(sampleG - chromaVec);
        if (cR.a > 0.50h) { rgb.r = mix(rgb.r, float(cR.r) / float(cR.a), 0.65f); }
        if (cB.a > 0.50h) { rgb.b = mix(rgb.b, float(cB.b) / float(cB.a), 0.65f); }
    }

    // 4. 视差水下焦散（沿光线偏移评估水面曲率 Laplacian，凸峰聚光在食材底面形成跃动光丝）
    float3 L1 = normalize(float3(-0.46f, -0.58f, 0.67f));
    float3 L2 = normalize(float3( 0.46f,  0.40f, 0.79f));
    float3 V  = float3(0.0f, 0.0f, 1.0f);

    float2 pCaustic = position + L1.xy * 5.8f;
    float cC = edibleWaterHeight(pCaustic, center, focusRadius, minSide, time);
    float cR = edibleWaterHeight(pCaustic + float2(eps, 0.0f), center, focusRadius, minSide, time);
    float cL = edibleWaterHeight(pCaustic - float2(eps, 0.0f), center, focusRadius, minSide, time);
    float cD = edibleWaterHeight(pCaustic + float2(0.0f, eps), center, focusRadius, minSide, time);
    float cU = edibleWaterHeight(pCaustic - float2(0.0f, eps), center, focusRadius, minSide, time);
    float laplacian = (cR + cL + cD + cU - 4.0f * cC) / (eps * eps);

    float caustic = pow(clamp(-laplacian * 36.0f, 0.0f, 1.0f), 1.40f);
    float divShade = clamp(laplacian * 28.0f, 0.0f, 1.0f);
    float causticWeight = mix(0.45f, 1.0f, insideMask);
    rgb *= (1.0f + caustic * 0.28f * causticWeight - divShade * 0.10f * causticWeight);
    float3 causticGlow = float3(0.985f, 0.996f, 0.982f) * (caustic * 0.125f * causticWeight);
    rgb = 1.0f - (1.0f - clamp(rgb, 0.0f, 1.0f)) * (1.0f - causticGlow);

    // 5. 水面天光反射 + 双峰液态镜面高光 + 背光微阴影 + Schlick 菲涅尔（静止区零发灰）
    float3 H1 = normalize(L1 + V);
    float3 H2 = normalize(L2 + V);
    float slopeMask = smoothstep(0.012f, 0.075f, slopeMag);

    float3 R = reflect(-V, N);
    float windowAlign = dot(R.xy, normalize(float2(-0.62f, -0.78f)));
    float studioStrip = exp(-pow((windowAlign - 0.56f) / 0.16f, 2.0f)) * slopeMask * 0.36f;
    float specSharp = pow(clamp(dot(N, H1), 0.0f, 1.0f), 80.0f) * 0.84f * slopeMask;
    float specFill  = pow(clamp(dot(N, H2), 0.0f, 1.0f), 34.0f) * 0.26f * slopeMask;

    float backSlope = clamp((L1.z - dot(N, L1)) * 1.50f, 0.0f, 1.0f) * slopeMask;
    rgb = mix(rgb, rgb * float3(0.92f, 0.96f, 0.99f) * 0.85f, backSlope * mix(0.55f, 0.78f, insideMask));

    float fresnel = pow(max(0.0f, 1.0f - clamp(N.z, 0.0f, 1.0f)), 1.95f);
    float3 surfaceLight = float3(1.00f, 0.996f, 0.986f) * (specSharp + studioStrip + specFill)
                        + float3(0.90f, 0.972f, 1.00f) * (fresnel * 0.46f);
    rgb = 1.0f - (1.0f - clamp(rgb, 0.0f, 1.0f)) * (1.0f - clamp(surfaceLight, 0.0f, 0.92f));

    // 6. 极轻器皿外沿焦外收敛
    float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));
    rgb = mix(rgb, float3(luma) * 0.96f + 0.02f, outsideMask * 0.08f);

    return half4(half3(clamp(rgb, 0.0f, 1.0f) * a), base.a);
}

static float liquidHash21(float2 p) {
    p = fract(p * float2(127.1f, 311.7f));
    p += dot(p, p + 34.53f);
    return fract(p.x * p.y);
}

/// C2 连续五次平滑值噪声，求旋度时无网格折痕。
static float liquidSmoothNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);
    float a = liquidHash21(i);
    float b = liquidHash21(i + float2(1.0f, 0.0f));
    float c = liquidHash21(i + float2(0.0f, 1.0f));
    float d = liquidHash21(i + float2(1.0f, 1.0f));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

/// 2 层旋转低频 fBm，打破轴向规律。
static float liquidFbm(float2 p) {
    const float2x2 rot = float2x2(0.80f, -0.60f, 0.60f, 0.80f);
    float v = 0.68f * liquidSmoothNoise(p);
    p = rot * p * 1.92f + float2(7.3f, 11.1f);
    v += 0.32f * liquidSmoothNoise(p);
    return v;
}

/// 可食部分提取中（备选）：低频域扭曲旋度液态流动 + 阻尼回弹 + 水珠透镜 + 焦外收敛（无色散，单次采样）。
[[ stitchable ]] half4 edibleLiquidFlow(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float2 focusCenterNorm,
    float focusRadiusNorm,
    float time,
    float reduceMotion
) {
    float minSide = max(1.0f, min(size.x, size.y));
    float2 center = focusCenterNorm * size;
    float focusRadius = max(28.0f, focusRadiusNorm * minSide);
    float distCenter = length(position - center);

    // 焦外碗沿收敛遮罩
    float outsideMask = smoothstep(focusRadius * 0.84f, focusRadius * 1.24f, distCenter);
    float insideMask = 1.0f - outsideMask;

    if (reduceMotion > 0.5f) {
        half4 base = layer.sample(position);
        if (base.a <= 0.001h) { return half4(0.0h); }
        float a = float(base.a);
        float3 rgb = float3(base.rgb) / a;
        float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));
        rgb = mix(rgb, float3(luma) * 0.93f + 0.05f, outsideMask * 0.34f);
        rgb = min(rgb + float3(1.000f, 0.970f, 0.915f) * (0.06f * insideMask), 1.0f);
        return half4(half3(rgb * a), base.a);
    }

    // 1. 低频域扭曲噪声场 + 无散度旋度方向（波长 ~130-200pt，大块粘稠流动）
    float t = max(time, 0.0f);
    float wavelength = clamp(minSide * 0.52f, 130.0f, 200.0f);
    float2 noisePos = (position - center) / wavelength;
    float2 drift = float2(t * 0.22f, -t * 0.16f);
    float2 warp = float2(
        liquidFbm(noisePos + drift) - 0.5f,
        liquidFbm(noisePos - drift * 0.85f + float2(5.2f, 1.3f)) - 0.5f
    );
    float2 warpedPos = noisePos + warp * 1.10f + float2(0.0f, t * 0.12f);
    const float eps = 0.05f;
    float ddx = (liquidFbm(warpedPos + float2(eps, 0.0f)) - liquidFbm(warpedPos - float2(eps, 0.0f))) / (2.0f * eps);
    float ddy = (liquidFbm(warpedPos + float2(0.0f, eps)) - liquidFbm(warpedPos - float2(0.0f, eps))) / (2.0f * eps);
    float2 curl = float2(ddy, -ddx);

    // 2. 自动轮换焦点脉冲（每 2.2s 一轮，叠加当前与衰减中的上一轮，零跳变）
    const float period = 2.2f;
    const float2 anchors[5] = {
        float2( 0.00f,  0.00f),
        float2( 0.30f, -0.22f),
        float2(-0.32f,  0.18f),
        float2( 0.22f,  0.28f),
        float2(-0.22f, -0.26f)
    };
    float pulseIdx = floor(t / period);
    float age0 = t - pulseIdx * period;

    float2 totalRadial = float2(0.0f);
    float2 totalLens = float2(0.0f);
    float curlEnergy = 0.0f;
    float liquidHighlight = 0.0f;
    const float2 lightDir = float2(-0.6f, -0.8f);

    for (int j = 0; j < 2; j++) {
        int idx = int(pulseIdx) - j;
        if (idx < 0) { continue; }
        float age = age0 + float(j) * period;
        float2 pulseCenter = center + anchors[idx % 5] * focusRadius;
        float2 dPulse = position - pulseCenter;
        float rPulse = length(dPulse);
        float2 rDir = rPulse > 0.001f ? (dPulse / rPulse) : float2(0.0f);

        // 阻尼回弹包络：平滑起势 + 指数衰减余弦回弹
        float attack = smoothstep(0.0f, 0.14f, age);
        float decay = exp(-age / 0.85f);
        float rebound = cos(age * 4.2f - 0.35f);

        // 宽幅单波峰径向轻推（无高频细环）
        float waveDist = (1.0f - exp(-age * 1.45f)) * focusRadius * 1.45f;
        float waveSigma = max(48.0f, focusRadius * 0.58f);
        float w = (rPulse - waveDist) / waveSigma;
        float waveBell = exp(-w * w * 0.65f);
        totalRadial += rDir * (attack * decay * rebound * waveBell * 8.5f);

        // 激发局部粘稠旋度流动
        float reach = exp(-(rPulse * rPulse) / (focusRadius * focusRadius * 1.35f));
        curlEnergy += attack * decay * (0.45f + 0.55f * abs(rebound)) * reach;

        // 脉冲中心凸起水珠透镜（峰值约 1.09 倍放大，~0.65s 塌平）
        float lensEnv = smoothstep(0.0f, 0.09f, age) * exp(-age / 0.30f);
        float lensRadius = max(38.0f, focusRadius * 0.50f);
        float u = rPulse / lensRadius;
        float dome = exp(-u * u * 1.85f);
        totalLens += -dPulse * (0.115f * dome * lensEnv);

        // 水珠上沿微弱无色表面张力高光
        float2 domeSlope = -rDir * (u * dome * lensEnv);
        liquidHighlight += max(0.0f, dot(domeSlope, lightDir)) * 0.25f;
    }

    // 3. 合成位移（峰值 ~14-22pt），外框 16pt 内平滑归零避免硬裁切，tanh 软限幅在 24pt 内
    float2 totalCurl = curl * ((0.22f + curlEnergy * 1.15f) * 14.5f);
    float regionWeight = mix(0.35f, 1.0f, insideMask);
    float edgeDist = min(min(position.x, size.x - position.x), min(position.y, size.y - position.y));
    float boxFade = smoothstep(0.0f, 16.0f, edgeDist);
    float2 disp = (totalCurl + totalRadial + totalLens) * regionWeight * boxFade;

    float dispLen = length(disp);
    if (dispLen > 0.001f) {
        disp *= (24.0f * tanh(dispLen / 24.0f)) / dispLen;
    }

    // 4. 单次采样，零色散，保持食物原色
    half4 base = layer.sample(position + disp);
    if (base.a <= 0.001h) { return half4(0.0h); }
    float a = float(base.a);
    float3 rgb = float3(base.rgb) / a;

    // 5. 焦外碗沿柔和降饱和 + 极轻暖象牙水光（无彩虹色）
    float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));
    rgb = mix(rgb, float3(luma) * 0.93f + 0.05f, outsideMask * 0.34f);

    float flowGloss = clamp(liquidHighlight + smoothstep(8.0f, 20.0f, dispLen) * 0.07f * insideMask, 0.0f, 0.22f);
    float3 warmIvory = float3(1.000f, 0.970f, 0.915f);
    rgb = 1.0f - (1.0f - rgb) * (1.0f - warmIvory * flowGloss);

    return half4(half3(rgb * a), base.a);
}

/// 可食部分提取中（备选）：贴纸浮起轮廓描光 + 低频柔光扫过（供 SwiftUI .layerEffect 调用）。
/// 取色位置恒等于输出位置，仅读取邻域透明度定位轮廓，食物纹理零位移、零色散。
[[ stitchable ]] half4 edibleStickerLift(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float2 focusCenterNorm,
    float time,
    float reduceMotion
) {
    half4 base = layer.sample(position);
    if (base.a <= 0.001h) { return half4(0.0h); }
    float a = float(base.a);
    float3 rgb = float3(base.rgb) / a;

    // 1. 8 向邻域透明度：越靠近抠图外缘，最小 alpha 越低，得到内侧轮廓带
    const float rimWidth = 2.5f;
    const float2 dirs[8] = {
        float2(1.0f, 0.0f), float2(0.70710678f, 0.70710678f), float2(0.0f, 1.0f), float2(-0.70710678f, 0.70710678f),
        float2(-1.0f, 0.0f), float2(-0.70710678f, -0.70710678f), float2(0.0f, -1.0f), float2(0.70710678f, -0.70710678f)
    };
    float minAlpha = 1.0f;
    for (int i = 0; i < 8; i++) {
        minAlpha = min(minAlpha, float(layer.sample(position + dirs[i] * rimWidth).a));
    }
    float rim = clamp(1.0f - minAlpha, 0.0f, 1.0f);

    float3 warmAmber = float3(0.930f, 0.745f, 0.455f);
    float3 warmIvory = float3(1.000f, 0.962f, 0.888f);

    if (reduceMotion > 0.5f) {
        // 减少动态效果：静态暖金细描边，无扫光
        rgb = mix(rgb, warmAmber, rim * 0.28f);
        return half4(half3(rgb * a), base.a);
    }

    // 2. 轮廓彗星描光：自 12 点钟方向顺时针绕主体一圈，仅执行一次
    float2 delta = position - focusCenterNorm * size;
    float u = fract(atan2(delta.y, delta.x) / (2.0f * M_PI_F) + 0.25f);
    float traceProgress = clamp(time / 1.4f, 0.0f, 1.0f);
    float head = (1.0f - cos(M_PI_F * traceProgress)) * 0.5f * 1.25f;
    float lag = head - u;
    float comet = lag >= 0.0f ? exp(-(lag * lag) / 0.010f) : 0.0f;
    float trace = rim * comet;
    rgb = mix(rgb, warmAmber, trace * 0.55f);

    // 3. 描光结束后：45° 低强度柔光每 2.8 秒扫过一次，提示仍在处理
    float sheen = 0.0f;
    float sheenTime = time - 1.2f;
    if (sheenTime > 0.0f) {
        float phase = fmod(sheenTime, 2.8f);
        if (phase <= 1.1f) {
            float progress = (1.0f - cos(M_PI_F * phase / 1.1f)) * 0.5f;
            float2 dir = float2(0.70710678f, 0.70710678f);
            float band = max(28.0f, min(size.x, size.y) * 0.34f);
            float reach = dot(size, abs(dir)) * 0.5f + band * 0.5f;
            float t = (dot(position - size * 0.5f, dir) - mix(-reach, reach, progress)) / band + 0.5f;
            sheen = glareBump(t, 0.22f) + 0.30f * glareBump(t, 0.5f);
        }
    }

    // 预乘安全的 screen 提亮：描光核心暖白 + 柔光扫过
    float3 glow = warmIvory * (trace * 0.35f + sheen * 0.16f);
    rgb = 1.0f - (1.0f - rgb) * (1.0f - clamp(glow, 0.0f, 0.85f));
    return half4(half3(rgb * a), base.a);
}

/// 可食部分提取中（回滚方案）：液态折射涟漪 + 光学微色散 + 焦外收敛（供 SwiftUI .layerEffect 调用）。
/// 切换 PlatingPreparationEffect.current 为 .liquidRipple 即可还原。
[[ stitchable ]] half4 edibleLiquidRipple(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float2 focusCenterNorm,
    float focusRadiusNorm,
    float time,
    float reduceMotion
) {
    float minSide = max(1.0f, min(size.x, size.y));
    float2 center = focusCenterNorm * size;
    float focusRadius = max(28.0f, focusRadiusNorm * minSide);
    float2 delta = position - center;
    float dist = length(delta);
    float2 dir = dist > 0.001f ? (delta / dist) : float2(0.0f);

    // 焦外碗沿收敛遮罩
    float outsideMask = smoothstep(focusRadius * 0.84f, focusRadius * 1.24f, dist);
    float insideMask = 1.0f - outsideMask;

    if (reduceMotion > 0.5f) {
        half4 base = layer.sample(position);
        if (base.a <= 0.001h) { return half4(0.0h); }
        float a = float(base.a);
        float3 rgb = float3(base.rgb) / a;
        float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));
        rgb = mix(rgb, float3(luma) * 0.92f + 0.06f, outsideMask * 0.36f);
        rgb = min(rgb + float3(1.0f, 0.97f, 0.91f) * (0.07f * insideMask), 1.0f);
        return half4(half3(rgb * a), base.a);
    }

    // 1. 循环液态涟漪（每 1.9 秒一轮，缓出向外荡开）
    float period = 1.9f;
    float cycle = fmod(max(time, 0.0f), period) / period;
    float easeOut = 1.0f - pow(1.0f - cycle, 2.3f);
    float waveRadius = easeOut * (focusRadius * 1.48f);
    float bandWidth = max(20.0f, focusRadius * 0.28f);

    float distToWave = dist - waveRadius;
    float waveEnvelope = exp(-(distToWave * distToWave) / (bandWidth * bandWidth * 0.42f));
    float cycleFade = smoothstep(0.0f, 0.10f, cycle) * (1.0f - smoothstep(0.66f, 1.0f, cycle));
    float activeWave = waveEnvelope * cycleFade;

    // 2. 液态径向折射位移（最大位移控制在 ~7.5pt 内，安全落在 maxSampleOffset 内）
    float rippleOsc = sin(distToWave * 0.18f);
    float displacement = rippleOsc * activeWave * 7.2f;
    float2 samplePos = position + dir * displacement;

    half4 base = layer.sample(samplePos);
    if (base.a <= 0.001h) { return half4(0.0h); }
    float a = float(base.a);
    float3 rgb = float3(base.rgb) / a;

    // 3. 波脊处极轻光学色散（仅在非透明内部生效，防止碗外缘溢色）
    float chromaOffset = activeWave * 1.8f * (0.35f + 0.65f * insideMask);
    if (chromaOffset > 0.15f) {
        half4 cR = layer.sample(samplePos + dir * chromaOffset);
        half4 cB = layer.sample(samplePos - dir * chromaOffset);
        if (cR.a > 0.25h) { rgb.r = mix(rgb.r, float(cR.r) / float(cR.a), 0.70f); }
        if (cB.a > 0.25h) { rgb.b = mix(rgb.b, float(cB.b) / float(cB.a), 0.70f); }
    }

    // 4. 焦外收敛：碗沿外侧柔和降饱和与轻柔退后，突出碗内可食部分
    float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));
    rgb = mix(rgb, float3(luma) * 0.92f + 0.06f, outsideMask * 0.38f);

    // 5. 波峰暖白微虹彩高光脊 + 可食区边界呼吸微光
    float crestOffset = distToWave - bandWidth * 0.10f;
    float crest = exp(-(crestOffset * crestOffset) / (bandWidth * bandWidth * 0.16f)) * cycleFade;
    float angle = atan2(delta.y, delta.x);
    float3 crestTint = float3(
        1.00f,
        0.96f + 0.04f * sin(angle * 2.0f + time * 2.4f),
        0.88f + 0.10f * cos(angle * 2.0f - time * 2.0f)
    );

    float boundaryRing = exp(-pow((dist - focusRadius) / max(12.0f, focusRadius * 0.14f), 2.0f));
    float boundaryPulse = boundaryRing * (0.10f + 0.14f * (0.5f + 0.5f * sin(time * 2.6f))) * (0.4f + 0.6f * activeWave);

    // 6. 波峰掠过处瞬时点亮的细腻高光星点
    float2 driftPos = position + float2(sin(time * 0.5f) * 2.5f, time * 5.0f);
    float crestSparkle = sparkleLayer(driftPos, 15.0f, time, 0.80f, true) * activeWave * insideMask;

    float3 glow = crestTint * (crest * 0.38f * (0.35f + 0.65f * insideMask))
                + float3(1.00f, 0.97f, 0.90f) * boundaryPulse
                + float3(1.00f, 0.99f, 0.93f) * min(crestSparkle * 0.90f, 0.85f);
    rgb = 1.0f - (1.0f - rgb) * (1.0f - clamp(glow, 0.0f, 0.88f));

    return half4(half3(rgb * a), base.a);
}

// =========================================================================
// 焙茶胡桃「漆器印章」快门 Shader（Roasted Walnut Urushi Lacquer）
// =========================================================================

static float lacquerHash21(float2 p) {
    p = fract(p * float2(127.1f, 311.7f));
    p += dot(p, p + 34.53f);
    return fract(p.x * p.y);
}

static float lacquerNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0f - 2.0f * f);
    float a = lacquerHash21(i);
    float b = lacquerHash21(i + float2(1.0f, 0.0f));
    float c = lacquerHash21(i + float2(0.0f, 1.0f));
    float d = lacquerHash21(i + float2(1.0f, 1.0f));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

/// 焙茶胡桃漆器印章快门：品牌主色 #57463A 漆底 + 各向异性丝绒柔光 + 陀螺仪掠光 + 快门收束微光。
[[ stitchable ]] half4 walnutLacquerShutter(
    float2 position,
    half4 color,
    float2 size,
    float time,
    float2 tilt,
    float captureAge,
    float pressAmount,
    float reduceMotion
) {
    float minSide = max(1.0f, min(size.x, size.y));
    float2 center = size * 0.5f;
    float2 p = (position - center) / (minSide * 0.5f);
    float r = length(p);
    float aa = 2.0f / minSide;

    // 圆形亚像素抗锯齿遮罩
    float circleMask = 1.0f - smoothstep(1.0f - aa, 1.0f + aa, r);
    if (circleMask <= 0.001f) {
        return half4(0.0h);
    }

    float motionScale = reduceMotion > 0.5f ? 0.0f : 1.0f;
    float2 safeTilt = clamp(tilt, float2(-1.0f), float2(1.0f)) * motionScale;
    float press = clamp(pressAmount, 0.0f, 1.0f);
    float tFlow = time * motionScale;

    // 1. 漆器印章微拱与圆润倒角法线：中部温润平缓，外沿倒角收边，按下时微微沉入底座
    float2 radialDir = r > 0.001f ? (p / r) : float2(0.0f, -1.0f);
    float2 tangentDir = float2(-radialDir.y, radialDir.x);

    float centerSlope = mix(0.42f, 0.18f, press) * r;
    float bevelSlope = smoothstep(0.76f, 0.98f, r) * mix(0.68f, 0.45f, press);
    float totalSlope = centerSlope + bevelSlope;
    float3 N = normalize(float3(radialDir * totalSlope, 1.0f));

    // 手工漆面极细微温润起伏，破除工业塑料平直感
    float organicWave = lacquerNoise(p * 3.2f + float2(1.4f, 2.7f)) - 0.5f;
    N = normalize(N + float3(organicWave * 0.025f, organicWave * 0.020f, 0.0f));

    // 2. 品牌焙茶胡桃棕 (#57463A) 漆层色谱 + 极细同心丝绒微纹
    float3 walnutDeep  = float3(0.178f, 0.138f, 0.112f);
    float3 walnutBrand = float3(0.341f, 0.275f, 0.227f); // #57463A
    float3 walnutAmber = float3(0.485f, 0.376f, 0.288f);
    float3 warmIvory   = float3(1.000f, 0.962f, 0.888f); // 暖象牙高光色

    float microGrain = lacquerNoise(p * 18.0f + float2(0.0f, r * 6.0f));
    float latheRings = 0.5f + 0.5f * sin(r * 86.0f + microGrain * 3.8f);

    // 3. 主光源（随陀螺仪与极慢呼吸轻微游移）
    float2 idleSway = float2(sin(tFlow * 0.42f) * 0.12f, cos(tFlow * 0.31f) * 0.10f);
    float3 L = normalize(float3(-0.34f + safeTilt.x * 0.62f + idleSway.x,
                                -0.44f + safeTilt.y * 0.62f + idleSway.y,
                                0.84f));
    float3 V = normalize(float3(safeTilt * 0.42f, 1.0f));
    float3 H = normalize(L + V);

    float ndotl = clamp(dot(N, L), 0.0f, 1.0f);
    float ndotv = clamp(dot(N, V), 0.0f, 1.0f);
    float ndoth = clamp(dot(N, H), 0.0f, 1.0f);
    float fresnel = pow(max(0.0f, 1.0f - ndotv), 2.6f);

    // 深邃大漆明暗基底：中心略透焙茶暖棕，边缘背光沉入深胡桃
    float bodyShade = smoothstep(0.18f, 0.98f, ndotl);
    float3 surface = mix(walnutDeep, walnutBrand, 0.38f + 0.62f * bodyShade);
    float centerWarmth = (1.0f - smoothstep(0.0f, 0.82f, r)) * bodyShade;
    surface = mix(surface, walnutAmber, centerWarmth * 0.24f * (1.0f - 0.30f * press));

    // 4. 各向异性丝绒拉丝高光（Anisotropic Velvet Specular，如高级阳极氧化/大漆圆钮）
    float3 T = normalize(float3(tangentDir, 0.0f));
    float tdoth = dot(T, H);
    float aniso = sqrt(max(0.0f, 1.0f - tdoth * tdoth));
    float velvetBand = pow(aniso, 5.0f) * pow(ndoth, 10.0f) * (0.16f + 0.05f * latheRings);

    // 斜向漆面柔光掠过（跟随陀螺仪角度滑过印章表面）
    float2 sweepDir = normalize(float2(0.72f, 0.69f));
    float sweepCenter = dot(safeTilt, float2(0.65f, 0.55f)) + sin(tFlow * 0.52f) * 0.36f;
    float sweepDist = dot(p, sweepDir) - sweepCenter;
    float diagonalSheen = exp(-(sweepDist * sweepDist) / 0.14f) * (0.13f + 0.10f * fresnel) * (1.0f - 0.35f * press);

    // 清透生漆表层镜面高光（克制收敛，温润不刺眼）
    float lacquerGloss = pow(ndoth, 42.0f) * mix(0.30f, 0.16f, press);

    // 极克制莳绘暖金微尘（仅在斜向柔光掠过处隐约浮现，绝不喧宾夺主）
    float2 dustCell = floor(position / 7.5f);
    float dustRnd = lacquerHash21(dustCell);
    float dustSpark = 0.0f;
    if (dustRnd > 0.89f) {
        float2 localUV = fract(position / 7.5f) - 0.5f;
        float2 jitter = float2(lacquerHash21(dustCell + 7.1f), lacquerHash21(dustCell + 19.3f)) - 0.5f;
        float distDust = length(localUV - jitter * 0.45f);
        float twinkle = 0.65f + 0.35f * sin(tFlow * (1.8f + dustRnd * 2.2f) + dustRnd * 31.0f);
        dustSpark = smoothstep(0.20f, 0.02f, distDust) * twinkle * (diagonalSheen * 2.6f + velvetBand * 1.4f);
    }

    surface += warmIvory * (velvetBand + diagonalSheen + lacquerGloss)
             + float3(0.96f, 0.86f, 0.66f) * min(dustSpark * 0.45f, 0.22f);

    // 5. 按下定格瞬间：暖象牙微光向圆心收束并轻柔化开（Aperture Focus Pulse）
    if (motionScale > 0.5f && captureAge >= 0.0f && captureAge < 0.72f) {
        float c = captureAge / 0.72f;
        // 前 45% 由外向心收束，后 55% 柔化消散
        float ringR = mix(0.86f, 0.12f, 1.0f - pow(max(0.0f, 1.0f - c), 2.1f));
        float ringEnv = exp(-pow((r - ringR) / 0.11f, 2.0f));
        float fade = smoothstep(0.0f, 0.10f, c) * (1.0f - smoothstep(0.45f, 1.0f, c));
        float centerFlash = exp(-(r * r) / 0.22f) * smoothstep(0.18f, 0.42f, c) * (1.0f - smoothstep(0.42f, 0.92f, c));
        surface += warmIvory * (ringEnv * fade * 0.28f + centerFlash * 0.18f);
    }

    // 6. 倒角暖金微反光弧 + 嵌合外沿深收口
    float bevelBand = smoothstep(0.84f, 0.94f, r) * (1.0f - smoothstep(0.95f, 0.995f, r));
    float2 light2D = normalize(L.xy + float2(0.0001f));
    float rimLit = 0.5f + 0.5f * dot(radialDir, light2D);
    float rimArc = pow(clamp(rimLit, 0.0f, 1.0f), 2.0f) * bevelBand;
    surface += float3(0.86f, 0.76f, 0.62f) * (rimArc * mix(0.28f, 0.16f, press));

    // 外缘沉入底座的柔和压暗，在纯白玻璃外环中勾勒干脆边界
    float seatingShade = smoothstep(0.935f, 1.0f, r) * (0.42f + 0.12f * press);
    surface = mix(surface, float3(0.12f, 0.09f, 0.07f), seatingShade);

    // 按压态整体轻沉一档，强化实体按键触感
    surface *= mix(1.0f, 0.91f, press);

    float3 finalRGB = clamp(surface, 0.0f, 1.0f);
    float finalAlpha = circleMask * float(color.a);
    return half4(half3(finalRGB * finalAlpha), half(finalAlpha));
}
