/**
 * [INPUT]: 依赖 MealBalanceSummary、QiShiColor、QiShiTypography 与 SwiftUI 动画能力。
 * [OUTPUT]: 提供 MealRainbowCornerSticker（洞洞墙右上角模切彩虹贴纸，色带厚度随食材种数动态加权，带角标与切换日期绽放动效）。
 * [POS]: 取代原食记顶部统计胶囊，贴合洞洞墙右上角作为营养统计 Sheet 的入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct MealRainbowCornerSticker: View {
    let summary: MealBalanceSummary
    let dateKey: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bloomProgress: [Int: CGFloat] = [:]
    @State private var badgeVisible = false

    private struct RainbowBand: Identifiable {
        let id: Int
        let group: MealBalanceGroup
        let color: Color
        let radius: CGFloat
        let width: CGFloat
        let isInnermost: Bool
        let outerEdgeRadius: CGFloat
    }

    private let viewBoxSize: CGFloat = 114
    private let outerRadius: CGFloat = 95

    private var bands: [RainbowBand] {
        let ordered = summary.rainbowCoveredGroups
        guard !ordered.isEmpty else { return [] }

        let maxCount = max(ordered.map(\.uniqueIngredientCount).max() ?? 1, 1)
        // 分类较少时适度放宽基础厚度，让 1~3 类与 6~7 类都饱满匀称。
        let minWidth: CGFloat = ordered.count <= 3 ? 9.5 : 4.8
        let span: CGFloat = ordered.count <= 3 ? 10.5 : 6.2
        let gap: CGFloat = 1.6

        var cursor = outerRadius
        var result: [RainbowBand] = []
        for (index, stat) in ordered.enumerated() {
            let ratio = CGFloat(stat.uniqueIngredientCount) / CGFloat(maxCount)
            let width = minWidth + ratio * span
            let radius = max(1, cursor - width / 2)
            let isInnermost = index == ordered.count - 1
            result.append(
                RainbowBand(
                    id: stat.group.rainbowOrder,
                    group: stat.group,
                    color: stat.group.paletteColor,
                    radius: radius,
                    width: width,
                    isInnermost: isInnermost,
                    outerEdgeRadius: max(1, cursor)
                )
            )
            cursor -= width + gap
        }
        return result
    }

    var body: some View {
        let currentBands = bands
        let dieOuterRadius = outerRadius + 6.5

        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                GeometryReader { proxy in
                    let scale = min(proxy.size.width / viewBoxSize, proxy.size.height / viewBoxSize)
                    let center = CGPoint(x: viewBoxSize * scale, y: 0)

                    ZStack {
                        // 1. 实体模切纯白贴纸底托（实心四分之一圆 + 柔和外缘）
                        QuarterSectorShape(center: center, radius: dieOuterRadius * scale)
                            .fill(QiShiColor.surfaceRaised)
                            .overlay {
                                QuarterSectorShape(center: center, radius: dieOuterRadius * scale)
                                    .stroke(QiShiColor.surfaceRaised, lineWidth: 3 * scale)
                            }

                        // 2. 由内向外错峰绽放的彩虹釉彩色带
                        ForEach(Array(currentBands.enumerated()), id: \.element.id) { index, band in
                            let progress = bloomProgress[band.id] ?? (reduceMotion ? 1 : 0.55)
                            Group {
                                if band.isInnermost {
                                    QuarterSectorShape(center: center, radius: band.outerEdgeRadius * scale)
                                        .fill(band.color)
                                } else {
                                    QuarterArcShape(center: center, radius: band.radius * scale)
                                        .stroke(
                                            band.color,
                                            style: StrokeStyle(lineWidth: band.width * scale, lineCap: .butt)
                                        )
                                }
                            }
                            .scaleEffect(progress, anchor: .topTrailing)
                            .opacity(reduceMotion ? 1 : Double(min(1, max(0, (progress - 0.50) / 0.45))))
                            .id("\(dateKey)-\(band.id)-\(index)")
                        }

                        // 3. 贴纸表面极轻斜向釉面高光
                        QuarterSectorShape(center: center, radius: dieOuterRadius * scale)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.18),
                                        Color.white.opacity(0.02),
                                        QiShiColor.brandPrimary.opacity(0.04)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .allowsHitTesting(false)
                    }
                    .shadow(color: QiShiColor.shadowPrimary.opacity(0.06), radius: 5, x: -1, y: 2)
                }

                // 4. 右上内角手账印章角标：直接展示分类数与食材种数
                HStack(spacing: 1.5) {
                    Text("\(summary.coveredGroupCount)")
                        .fontWeight(.semibold)
                        .foregroundStyle(QiShiColor.brandPrimary)
                    Text("类")
                        .foregroundStyle(QiShiColor.textMuted)
                    Text("·")
                        .foregroundStyle(QiShiColor.textMuted)
                        .padding(.horizontal, 1)
                    Text("\(summary.uniqueIngredientCount)")
                        .fontWeight(.semibold)
                        .foregroundStyle(QiShiColor.brandPrimary)
                    Text("种")
                        .foregroundStyle(QiShiColor.textMuted)
                }
                .font(.system(size: 10, design: .monospaced))
                .monospacedDigit()
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(Color(red: 1, green: 0.992, blue: 0.976), in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(QiShiColor.borderSubtle, lineWidth: 0.6)
                }
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.07), radius: 3, x: 0, y: 1.5)
                .rotationEffect(.degrees(-4))
                .padding(.top, 7)
                .padding(.trailing, 7)
                .scaleEffect(badgeVisible || reduceMotion ? 1 : 0.72, anchor: .topTrailing)
                .opacity(badgeVisible || reduceMotion ? 1 : 0)
            }
            .frame(width: 98, height: 96)
            .contentShape(QuarterSectorShape(center: CGPoint(x: 98, y: 0), radius: 96))
        }
        .buttonStyle(RainbowStickerPressStyle())
        .accessibilityLabel("今日饮食彩虹：\(summary.coveredGroupCount) 类，\(summary.uniqueIngredientCount) 种食材，点击查看营养统计")
        .accessibilityIdentifier("meal-archive-rainbow-sticker")
        .onAppear { triggerBloom() }
        .onChange(of: dateKey) { _, _ in triggerBloom() }
        .onChange(of: currentBands.map(\.id)) { _, _ in triggerBloom() }
    }

    private func triggerBloom() {
        let ordered = bands
        if reduceMotion {
            for band in ordered { bloomProgress[band.id] = 1 }
            badgeVisible = true
            return
        }
        bloomProgress = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, 0.52) })
        badgeVisible = false
        for (index, band) in ordered.enumerated() {
            let innerIndex = ordered.count - 1 - index
            let delay = 0.04 + Double(innerIndex) * 0.022
            withAnimation(.spring(response: 0.34, dampingFraction: 0.76).delay(delay)) {
                bloomProgress[band.id] = 1
            }
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.72).delay(0.09)) {
            badgeVisible = true
        }
    }
}

private struct QuarterArcShape: Shape {
    let center: CGPoint
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { p in
            p.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
        }
    }
}

private struct QuarterSectorShape: Shape {
    let center: CGPoint
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: center)
            p.addLine(to: CGPoint(x: center.x - radius, y: center.y))
            p.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
            p.closeSubpath()
        }
    }
}

private struct RainbowStickerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1, anchor: .topTrailing)
            .animation(.spring(response: 0.24, dampingFraction: 0.74), value: configuration.isPressed)
    }
}
