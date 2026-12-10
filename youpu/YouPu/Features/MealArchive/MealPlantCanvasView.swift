/**
 * [INPUT]: 依赖 MealPlantBloomKind 与 SwiftUI 原生弹簧/时间线动画能力。
 * [OUTPUT]: 提供 MealPlantCanvasView（支持小尺寸悬浮摆件与大尺寸可交互详情盆栽）。
 * [POS]: 餐桌盆栽的核心渲染与物理动效组件；优先加载 Assets.xcassets 同名手绘 PNG，缺失时回退为同色板水粉矢量占位。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

/// 餐桌盆栽视图：程序化贝塞尔枝干 + 手绘/占位花头 + 4 套原生 SwiftUI 物理动效。
struct MealPlantCanvasView: View {
    let blooms: [MealPlantBloomKind]
    /// 日期或上下文标识；切换日期时避免从 0 缓慢抽条，改用轻盈微弹切换。
    var contextKey: String = ""
    /// 交互模式（详情页开启）：允许点击单朵花触发拨动晃动并回传分类。
    var interactive: Bool = false
    var highlightedGroup: MealBalanceGroup? = nil
    var onSelectBloom: ((MealPlantBloomKind) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var stemProgress: [MealPlantBloomKind: CGFloat] = [:]
    @State private var bloomScale: [MealPlantBloomKind: CGFloat] = [:]
    @State private var bloomTilt: [MealPlantBloomKind: Double] = [:]
    @State private var pokeOffsets: [MealPlantBloomKind: Double] = [:]
    @State private var potSquash: CGFloat = 1.0
    @State private var sproutScale: CGFloat = 1.0
    @State private var hapticTrigger: Int = 0
    @State private var lastContextKey: String = ""
    @State private var knownBlooms: Set<MealPlantBloomKind> = []

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let slots = Self.layoutSlots(for: blooms)
            let potRect = CGRect(
                x: size.width * 0.24,
                y: size.height * 0.65,
                width: size.width * 0.52,
                height: size.height * 0.33
            )
            let soilAnchor = CGPoint(x: potRect.midX, y: potRect.minY + potRect.height * 0.16)

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
                let elapsed = timeline.date.timeIntervalSinceReferenceDate

                ZStack {
                    if blooms.isEmpty {
                        // 空状态：温暖花盆 + 轻轻呼吸的小嫩芽（绝不枯萎、零焦虑）
                        let breathe = reduceMotion ? 0 : sin(elapsed * 1.6) * 2.2
                        sproutArtwork(size: min(size.width, size.height) * 0.28)
                            .scaleEffect(sproutScale, anchor: .bottom)
                            .rotationEffect(.degrees(breathe), anchor: .bottom)
                            .position(x: soilAnchor.x, y: soilAnchor.y - size.height * 0.10)
                    } else {
                        // 1. 程序化水粉双层枝干 + 侧叶
                        ForEach(slots) { slot in
                            let sway = reduceMotion ? 0 : sin(elapsed * (2 * .pi / slot.swayPeriod) + slot.swayPhase) * slot.swayAmplitude
                            let poke = pokeOffsets[slot.kind] ?? 0
                            let totalAngle = sway + poke
                            let progress = stemProgress[slot.kind] ?? 1.0
                            let isDimmed = highlightedGroup != nil && slot.kind.balanceGroup != highlightedGroup

                            StemBranchView(
                                origin: soilAnchor,
                                tip: slot.tipPoint(in: size, origin: soilAnchor),
                                controlOffset: slot.curveOffset * size.width,
                                progress: progress,
                                strokeWidth: max(2.0, size.width * 0.024),
                                leafSide: slot.leafSide,
                                leafScale: min(size.width, size.height) * 0.13
                            )
                            .rotationEffect(.degrees(totalAngle), anchor: UnitPoint(x: soilAnchor.x / max(1, size.width), y: soilAnchor.y / max(1, size.height)))
                            .opacity(isDimmed ? 0.42 : 1.0)
                        }

                        // 2. 奇趣花头（锚定于每根枝干顶端，支持弹性绽放与点击拨动）
                        ForEach(slots) { slot in
                            let sway = reduceMotion ? 0 : sin(elapsed * (2 * .pi / slot.swayPeriod) + slot.swayPhase) * slot.swayAmplitude
                            let poke = pokeOffsets[slot.kind] ?? 0
                            let tip = slot.tipPoint(in: size, origin: soilAnchor)
                            let rotatedTip = Self.rotate(point: tip, around: soilAnchor, degrees: sway + poke)
                            let bloomSize = Self.bloomDiameter(for: size, totalCount: slots.count)
                            let scale = bloomScale[slot.kind] ?? 1.0
                            let tilt = bloomTilt[slot.kind] ?? 0
                            let isHighlighted = highlightedGroup != nil && slot.kind.balanceGroup == highlightedGroup
                            let isDimmed = highlightedGroup != nil && !isHighlighted

                            bloomArtwork(for: slot.kind, diameter: bloomSize)
                                .scaleEffect(scale * (isHighlighted ? 1.12 : 1.0), anchor: .bottom)
                                .rotationEffect(.degrees(slot.restingTilt + sway * 1.15 + poke * 1.4 + tilt), anchor: .bottom)
                                .position(x: rotatedTip.x, y: rotatedTip.y - bloomSize * 0.34)
                                .opacity(isDimmed ? 0.45 : 1.0)
                                .contentShape(Circle().inset(by: -6))
                                .onTapGesture {
                                    guard interactive else { return }
                                    triggerPoke(for: slot.kind)
                                    onSelectBloom?(slot.kind)
                                }
                        }
                    }

                    // 3. 花盆前层（遮住枝干根部，带轻微挤压回弹）
                    potArtwork(size: potRect.size)
                        .scaleEffect(x: 2.0 - potSquash, y: potSquash, anchor: .bottom)
                        .position(x: potRect.midX, y: potRect.midY)
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.55), trigger: hapticTrigger)
        .onAppear {
            syncBlooms(initial: true)
        }
        .onChange(of: blooms) { _, _ in
            syncBlooms(initial: false)
        }
        .onChange(of: contextKey) { _, _ in
            syncBlooms(initial: false)
        }
    }

    // MARK: - 动画状态机

    private func syncBlooms(initial: Bool) {
        let contextChanged = lastContextKey != contextKey
        lastContextKey = contextKey

        let currentSet = Set(blooms)
        let added = currentSet.subtracting(knownBlooms)
        knownBlooms = currentSet

        if blooms.isEmpty {
            stemProgress.removeAll()
            bloomScale.removeAll()
            bloomTilt.removeAll()
            if !reduceMotion {
                sproutScale = 0.72
                withAnimation(.spring(duration: 0.5, bounce: 0.35)) {
                    sproutScale = 1.0
                }
            } else {
                sproutScale = 1.0
            }
            return
        }

        if reduceMotion {
            for kind in blooms {
                stemProgress[kind] = 1.0
                bloomScale[kind] = 1.0
                bloomTilt[kind] = 0
            }
            return
        }

        // 场景 A：首次出现或切换日期 → 轻盈错峰微弹（不拖沓）
        if initial || contextChanged {
            for (index, kind) in blooms.enumerated() {
                stemProgress[kind] = 0.15
                bloomScale[kind] = 0.01
                bloomTilt[kind] = index.isMultiple(of: 2) ? -12 : 12
                let delay = Double(index) * 0.045
                withAnimation(.easeOut(duration: 0.30).delay(delay)) {
                    stemProgress[kind] = 1.0
                }
                withAnimation(.spring(duration: 0.46, bounce: 0.40).delay(delay + 0.10)) {
                    bloomScale[kind] = 1.0
                    bloomTilt[kind] = 0
                }
            }
            return
        }

        // 场景 B：同一天新增食记长出新花 → 完整「抽条 + 过冲绽放 + 花盆微晃 + 轻震动」
        for kind in blooms where !added.contains(kind) {
            stemProgress[kind] = 1.0
            bloomScale[kind] = 1.0
            bloomTilt[kind] = 0
        }

        guard !added.isEmpty else { return }
        let orderedAdded = blooms.filter { added.contains($0) }
        for (index, kind) in orderedAdded.enumerated() {
            stemProgress[kind] = 0.0
            bloomScale[kind] = 0.01
            bloomTilt[kind] = index.isMultiple(of: 2) ? -18 : 18
            let delay = Double(index) * 0.09
            withAnimation(.easeOut(duration: 0.42).delay(delay)) {
                stemProgress[kind] = 1.0
            }
            withAnimation(.spring(duration: 0.56, bounce: 0.46).delay(delay + 0.24)) {
                bloomScale[kind] = 1.0
                bloomTilt[kind] = 0
            }
        }
        triggerPotRecoil(delay: 0.24)
        hapticTrigger += 1
    }

    private func triggerPoke(for kind: MealPlantBloomKind) {
        hapticTrigger += 1
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.10)) {
            pokeOffsets[kind] = 10
        }
        withAnimation(.spring(duration: 0.55, bounce: 0.58).delay(0.10)) {
            pokeOffsets[kind] = 0
        }
        triggerPotRecoil(delay: 0)
    }

    private func triggerPotRecoil(delay: Double) {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.10).delay(delay)) {
            potSquash = 0.94
        }
        withAnimation(.spring(duration: 0.42, bounce: 0.48).delay(delay + 0.10)) {
            potSquash = 1.0
        }
    }

    // MARK: - 程序化扇形构图算法

    private struct BloomSlot: Identifiable {
        let kind: MealPlantBloomKind
        let normalizedAngle: Double // -1...1
        let heightFraction: CGFloat
        let curveOffset: CGFloat
        let restingTilt: Double
        let swayPeriod: Double
        let swayPhase: Double
        let swayAmplitude: Double
        let leafSide: CGFloat

        var id: MealPlantBloomKind { kind }

        func tipPoint(in size: CGSize, origin: CGPoint) -> CGPoint {
            let maxSpread = size.width * 0.34
            let dx = CGFloat(normalizedAngle) * maxSpread
            let dy = heightFraction * size.height * 0.54
            return CGPoint(x: origin.x + dx, y: origin.y - dy)
        }
    }

    private static func layoutSlots(for blooms: [MealPlantBloomKind]) -> [BloomSlot] {
        let count = blooms.count
        guard count > 0 else { return [] }
        let periods: [Double] = [3.4, 4.1, 3.8, 4.7, 3.2, 4.4, 3.9, 5.0, 3.6, 4.3, 4.8]

        return blooms.enumerated().map { index, kind in
            let t: Double = count == 1 ? 0 : (Double(index) / Double(count - 1)) * 2.0 - 1.0
            // 中心高、两侧略低，并加一点手工交错感，形成自然手捧花轮廓。
            let arch = 1.0 - 0.24 * (t * t)
            let stagger = (index.isMultiple(of: 2) ? 0.06 : -0.05) * (count > 2 ? 1.0 : 0.0)
            let heightFraction = CGFloat(max(0.56, min(0.98, arch + stagger)))
            let curve = CGFloat(t * 0.08 + (index.isMultiple(of: 2) ? 0.025 : -0.025))
            return BloomSlot(
                kind: kind,
                normalizedAngle: t,
                heightFraction: heightFraction,
                curveOffset: curve,
                restingTilt: t * 14.0,
                swayPeriod: periods[index % periods.count],
                swayPhase: Double(index) * 1.17,
                swayAmplitude: 2.3,
                leafSide: index.isMultiple(of: 2) ? -1 : 1
            )
        }
    }

    private static func bloomDiameter(for size: CGSize, totalCount: Int) -> CGFloat {
        let base = min(size.width, size.height)
        switch totalCount {
        case 1...2: return base * 0.30
        case 3...5: return base * 0.25
        case 6...8: return base * 0.21
        default: return base * 0.18
        }
    }

    private static func rotate(point: CGPoint, around origin: CGPoint, degrees: Double) -> CGPoint {
        let radians = degrees * .pi / 180
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        return CGPoint(
            x: origin.x + dx * cos(radians) - dy * sin(radians),
            y: origin.y + dx * sin(radians) + dy * cos(radians)
        )
    }

    // MARK: - 资产优先加载 + 水粉同色板矢量回退

    @ViewBuilder
    private func potArtwork(size: CGSize) -> some View {
        if let image = UIImage(named: "plant_pot") {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
        } else {
            GouachePotPlaceholder()
                .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private func sproutArtwork(size: CGFloat) -> some View {
        if let image = UIImage(named: "plant_sprout") {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            GouacheSproutPlaceholder()
                .frame(width: size, height: size)
        }
    }

    @ViewBuilder
    private func bloomArtwork(for kind: MealPlantBloomKind, diameter: CGFloat) -> some View {
        if let image = UIImage(named: kind.assetName) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: diameter, height: diameter)
        } else {
            GouacheBloomPlaceholder(kind: kind)
                .frame(width: diameter, height: diameter)
        }
    }
}

// MARK: - 程序化水粉双层枝干与侧叶

private struct StemBranchView: View {
    let origin: CGPoint
    let tip: CGPoint
    let controlOffset: CGFloat
    let progress: CGFloat
    let strokeWidth: CGFloat
    let leafSide: CGFloat
    let leafScale: CGFloat

    private var stemPath: Path {
        Path { path in
            path.move(to: origin)
            let control = CGPoint(
                x: (origin.x + tip.x) * 0.5 + controlOffset,
                y: (origin.y + tip.y) * 0.5 + (origin.y - tip.y) * 0.08
            )
            path.addQuadCurve(to: tip, control: control)
        }
    }

    private var leafAnchor: CGPoint {
        let t: CGFloat = 0.48
        let control = CGPoint(
            x: (origin.x + tip.x) * 0.5 + controlOffset,
            y: (origin.y + tip.y) * 0.5 + (origin.y - tip.y) * 0.08
        )
        let oneMinusT = 1 - t
        let x = oneMinusT * oneMinusT * origin.x + 2 * oneMinusT * t * control.x + t * t * tip.x
        let y = oneMinusT * oneMinusT * origin.y + 2 * oneMinusT * t * control.y + t * t * tip.y
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        ZStack {
            // 外层半透明柔和笔触，模拟水粉在纸面上的毛糙感。
            stemPath
                .trim(from: 0, to: progress)
                .stroke(
                    Color(red: 0.53, green: 0.65, blue: 0.35).opacity(0.45),
                    style: StrokeStyle(lineWidth: strokeWidth * 1.55, lineCap: .round)
                )
            stemPath
                .trim(from: 0, to: progress)
                .stroke(
                    Color(red: 0.34, green: 0.50, blue: 0.29),
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                )

            if progress > 0.52 {
                leafView
                    .scaleEffect(min(1.0, (progress - 0.52) / 0.35), anchor: .bottom)
                    .rotationEffect(.degrees(Double(leafSide) * 34), anchor: .bottom)
                    .position(x: leafAnchor.x + leafSide * leafScale * 0.28, y: leafAnchor.y - leafScale * 0.22)
            }
        }
    }

    @ViewBuilder
    private var leafView: some View {
        let asset = leafSide > 0 ? "plant_leaf_a" : "plant_leaf_b"
        if let image = UIImage(named: asset) ?? UIImage(named: "plant_leaf_a") {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: leafScale, height: leafScale)
                .scaleEffect(x: leafSide > 0 ? 1 : -1, y: 1)
        } else {
            Capsule()
                .fill(Color(red: 0.44, green: 0.61, blue: 0.35).opacity(0.92))
                .frame(width: leafScale * 0.56, height: leafScale * 0.92)
        }
    }
}

// MARK: - 复古绘本水粉风格占位（导入正式 PNG 前使用）

private struct GouachePotPlaceholder: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                // 盆底小底座
                RoundedRectangle(cornerRadius: w * 0.12)
                    .fill(Color(red: 0.78, green: 0.43, blue: 0.25))
                    .frame(width: w * 0.56, height: h * 0.16)
                    .position(x: w * 0.5, y: h * 0.90)

                // 燕麦奶白圆润盆身
                PotBodyShape()
                    .fill(Color(red: 0.94, green: 0.87, blue: 0.76))

                // 陶土橘波浪饰纹
                WavyBandShape()
                    .stroke(
                        Color(red: 0.78, green: 0.43, blue: 0.25),
                        style: StrokeStyle(lineWidth: max(2, h * 0.11), lineCap: .round, lineJoin: .round)
                    )
                    .clipShape(PotBodyShape())

                // 盆口深炭黑泥土
                Ellipse()
                    .fill(Color(red: 0.16, green: 0.15, blue: 0.14))
                    .frame(width: w * 0.78, height: h * 0.18)
                    .position(x: w * 0.5, y: h * 0.16)
            }
        }
    }

    private struct PotBodyShape: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                let topInset = rect.width * 0.08
                let bottomInset = rect.width * 0.20
                let topY = rect.height * 0.16
                let bottomY = rect.height * 0.88
                p.move(to: CGPoint(x: rect.minX + topInset, y: topY))
                p.addLine(to: CGPoint(x: rect.maxX - topInset, y: topY))
                p.addQuadCurve(
                    to: CGPoint(x: rect.maxX - bottomInset, y: bottomY),
                    control: CGPoint(x: rect.maxX, y: rect.height * 0.58)
                )
                p.addLine(to: CGPoint(x: rect.minX + bottomInset, y: bottomY))
                p.addQuadCurve(
                    to: CGPoint(x: rect.minX + topInset, y: topY),
                    control: CGPoint(x: rect.minX, y: rect.height * 0.58)
                )
                p.closeSubpath()
            }
        }
    }

    private struct WavyBandShape: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                let y = rect.height * 0.54
                let amp = rect.height * 0.09
                p.move(to: CGPoint(x: rect.minX, y: y))
                let steps = 4
                let stepW = rect.width / CGFloat(steps)
                for i in 0..<steps {
                    let midX = rect.minX + (CGFloat(i) + 0.5) * stepW
                    let endX = rect.minX + CGFloat(i + 1) * stepW
                    let dy = i.isMultiple(of: 2) ? -amp : amp
                    p.addQuadCurve(to: CGPoint(x: endX, y: y), control: CGPoint(x: midX, y: y + dy))
                }
            }
        }
    }
}

private struct GouacheSproutPlaceholder: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                Capsule()
                    .fill(Color(red: 0.36, green: 0.53, blue: 0.30))
                    .frame(width: max(2.2, w * 0.10), height: h * 0.45)
                    .position(x: w * 0.5, y: h * 0.74)

                Ellipse()
                    .fill(Color(red: 0.53, green: 0.67, blue: 0.36))
                    .frame(width: w * 0.42, height: h * 0.28)
                    .rotationEffect(.degrees(-28))
                    .position(x: w * 0.34, y: h * 0.48)

                Ellipse()
                    .fill(Color(red: 0.37, green: 0.55, blue: 0.31))
                    .frame(width: w * 0.44, height: h * 0.30)
                    .rotationEffect(.degrees(26))
                    .position(x: w * 0.66, y: h * 0.46)
            }
        }
    }
}

private struct GouacheBloomPlaceholder: View {
    let kind: MealPlantBloomKind

    var body: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width, proxy.size.height)
            ZStack {
                switch kind {
                case .eggs:
                    // 荷包蛋小花：暖白花瓣 + 暖金蛋黄
                    ForEach(0..<6, id: \.self) { i in
                        Circle()
                            .fill(Color(red: 0.98, green: 0.96, blue: 0.91))
                            .frame(width: d * 0.44, height: d * 0.44)
                            .offset(y: -d * 0.22)
                            .rotationEffect(.degrees(Double(i) * 60))
                    }
                    Circle()
                        .fill(kind.tintColor)
                        .frame(width: d * 0.44, height: d * 0.44)

                case .dairy:
                    // 复古小奶瓶风铃花
                    RoundedRectangle(cornerRadius: d * 0.22)
                        .fill(Color(red: 0.96, green: 0.94, blue: 0.89))
                        .frame(width: d * 0.56, height: d * 0.66)
                        .offset(y: d * 0.08)
                    RoundedRectangle(cornerRadius: d * 0.12)
                        .fill(kind.tintColor)
                        .frame(width: d * 0.34, height: d * 0.20)
                        .offset(y: -d * 0.28)

                case .seafood:
                    // 陶土橘小鱼花
                    Ellipse()
                        .fill(kind.tintColor)
                        .frame(width: d * 0.72, height: d * 0.48)
                        .offset(x: -d * 0.06)
                    Circle()
                        .fill(kind.tintColor.opacity(0.9))
                        .frame(width: d * 0.30, height: d * 0.34)
                        .offset(x: d * 0.28)
                    Circle()
                        .fill(Color(red: 0.16, green: 0.15, blue: 0.14))
                        .frame(width: max(2.5, d * 0.10), height: max(2.5, d * 0.10))
                        .offset(x: -d * 0.22, y: -d * 0.04)

                case .fruits:
                    // 复古小草莓花：莓果红粉果身 + 奶白小籽 + 绿萼片
                    Ellipse()
                        .fill(kind.tintColor)
                        .frame(width: d * 0.68, height: d * 0.76)
                        .offset(y: -d * 0.04)
                    HStack(spacing: d * 0.14) {
                        Circle().fill(Color(red: 0.96, green: 0.92, blue: 0.82)).frame(width: max(2, d * 0.08))
                        Circle().fill(Color(red: 0.96, green: 0.92, blue: 0.82)).frame(width: max(2, d * 0.08))
                    }
                    .offset(y: -d * 0.08)
                    Capsule()
                        .fill(Color(red: 0.44, green: 0.61, blue: 0.35))
                        .frame(width: d * 0.44, height: d * 0.18)
                        .offset(y: d * 0.30)

                default:
                    // 通用五瓣水粉小花 + 暖色花蕊
                    ForEach(0..<5, id: \.self) { i in
                        Circle()
                            .fill(kind.tintColor)
                            .frame(width: d * 0.46, height: d * 0.46)
                            .offset(y: -d * 0.21)
                            .rotationEffect(.degrees(Double(i) * 72))
                    }
                    Circle()
                        .fill(Color(red: 0.95, green: 0.88, blue: 0.70))
                        .frame(width: d * 0.32, height: d * 0.32)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
