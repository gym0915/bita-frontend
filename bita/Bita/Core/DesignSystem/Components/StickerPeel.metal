/**
 * [INPUT]: 读取 SwiftUI 图层、边界、揭起进度和触点方向。
 * [OUTPUT]: stickerPeel 让纸面沿触点方向弯曲并产生高光。
 * [POS]: StickerPeelEffect 的过渡帧着色器。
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
