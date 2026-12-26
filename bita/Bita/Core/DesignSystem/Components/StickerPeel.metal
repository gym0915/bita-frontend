/**
 * [INPUT]: 读取 SwiftUI 图层、边界、揭起进度和触点方向。
 * [OUTPUT]: combinedStickerContour 合并图文纸边。stickerPeel 让纸面沿触点方向弯曲并产生高光。
 * [POS]: 图文贴纸共用外轮廓与揭起过渡帧着色器。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 stickerPeel(float2 position, SwiftUI::Layer layer,
                                    float4 bounds, float progress, float2 direction) {
    float2 size = max(bounds.zw, float2(1.0));
    float2 local = position - bounds.xy - size * 0.5;
    float span = max(dot(abs(direction), size), 1.0);
    float row = saturate(0.5 - dot(local, direction) / span);
    // 触点一侧先离墙。反向播放时，远端先贴回墙面。
    float phase = saturate(progress * 2.0 - row);
    float height = smoothstep(0.0, 1.0, phase);
    float bend = 4.0 * height * (1.0 - height);
    float travel = min(10.0, span * 0.075);
    float2 samplePoint = position + float2(0, travel * (height - progress))
                        + direction * (bend * travel * 0.38);
    half4 color = layer.sample(samplePoint);
    // 在预乘透明度下保留模切轮廓。
    half sheen = half(0.19 * bend * bend * bend);
    color.rgb = mix(color.rgb, half3(color.a), sheen);
    return color;
}

// 图文共用外沿。已有纸边在连接处并入白底，完整轮廓只描一次。
[[ stitchable ]] half4 combinedStickerContour(float2 position, SwiftUI::Layer layer) {
    half4 pixel = layer.sample(position);
    if (pixel.a > 0.99h && min(pixel.r, min(pixel.g, pixel.b)) < 0.65h) return pixel;
    half outer = 0, paper = 0, inside = 1;
    for (int i = 0; i < 12; ++i) {
        float angle = float(i) * (2.0 * M_PI_F / 12.0);
        float2 direction = float2(cos(angle), sin(angle));
        half nearby = layer.sample(position + direction * 1.4).a;
        inside = min(inside, nearby);
        paper = max(paper, nearby);
        outer = max(outer, layer.sample(position + direction * 2.0).a);
    }
    half4 rim = half4(0.84h, 0.83h, 0.82h, 1.0h) * outer;
    half4 backing = mix(rim, half4(1.0h), paper);
    half lightness = min(pixel.r, min(pixel.g, pixel.b)) / max(pixel.a, 0.001h);
    half edge = (1.0h - inside) * smoothstep(0.65h, 0.76h, lightness);
    pixel.rgb = mix(pixel.rgb, half3(pixel.a), edge);
    return pixel + backing * (1.0h - pixel.a);
}
