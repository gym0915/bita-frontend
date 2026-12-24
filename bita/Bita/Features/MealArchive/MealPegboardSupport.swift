/**
 * [INPUT]: 依赖 SwiftUI、UIKit、MealWallPlacement 与设计系统令牌。
 * [OUTPUT]: 提供 MealPegboardTheme（4 套 GPU 平铺背景）、MealPegboardDateSticker（无天气模切日期贴纸）、MealPegboardThemePicker（调色盘展开切换器）与 MealWallLayoutEngine（一行 3 盘图防重叠排布算法）。
 * [POS]: 食记洞洞墙视觉背景与空间布局纯值支撑模块，供 MealArchiveView 与单元测试复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

// =========================================================================
// 洞洞墙可切换背景（预渲染 26×26pt 单元位图，GPU 硬件平铺零掉帧）
// =========================================================================

enum MealPegboardTheme: String, CaseIterable, Identifiable, Sendable {
    case galleryPeg
    case oatWoodPeg
    case sageCeramicPeg
    case notebookGrid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .galleryPeg: "画廊灰"
        case .oatWoodPeg: "燕麦木"
        case .sageCeramicPeg: "鼠尾草"
        case .notebookGrid: "手账点"
        }
    }

    var baseColor: Color {
        Color(uiColor: baseUIColor)
    }

    var dotColor: Color {
        Color(uiColor: dotUIColor)
    }

    var borderColor: Color {
        Color(uiColor: borderUIColor)
    }

    fileprivate var baseUIColor: UIColor {
        switch self {
        case .galleryPeg: UIColor(red: 247 / 255, green: 247 / 255, blue: 246 / 255, alpha: 1) // #F7F7F6
        case .oatWoodPeg: UIColor(red: 245 / 255, green: 239 / 255, blue: 230 / 255, alpha: 1) // #F5EFE6
        case .sageCeramicPeg: UIColor(red: 239 / 255, green: 243 / 255, blue: 239 / 255, alpha: 1) // #EFF3EF
        case .notebookGrid: UIColor(red: 250 / 255, green: 249 / 255, blue: 245 / 255, alpha: 1) // #FAF9F5
        }
    }

    fileprivate var dotUIColor: UIColor {
        switch self {
        case .galleryPeg: UIColor(red: 229 / 255, green: 229 / 255, blue: 226 / 255, alpha: 1) // #E5E5E2
        case .oatWoodPeg: UIColor(red: 223 / 255, green: 211 / 255, blue: 195 / 255, alpha: 1) // #DFD3C3
        case .sageCeramicPeg: UIColor(red: 212 / 255, green: 223 / 255, blue: 213 / 255, alpha: 1) // #D4DFD5
        case .notebookGrid: UIColor(red: 224 / 255, green: 219 / 255, blue: 210 / 255, alpha: 1) // #E0DBD2
        }
    }

    fileprivate var borderUIColor: UIColor {
        switch self {
        case .galleryPeg: UIColor(red: 232 / 255, green: 232 / 255, blue: 230 / 255, alpha: 1)
        case .oatWoodPeg: UIColor(red: 231 / 255, green: 221 / 255, blue: 207 / 255, alpha: 1)
        case .sageCeramicPeg: UIColor(red: 221 / 255, green: 230 / 255, blue: 222 / 255, alpha: 1)
        case .notebookGrid: UIColor(red: 235 / 255, green: 231 / 255, blue: 223 / 255, alpha: 1)
        }
    }

    fileprivate var holeRadius: CGFloat {
        switch self {
        case .notebookGrid: 1.5
        default: 2.35
        }
    }

    fileprivate var tileSide: CGFloat {
        switch self {
        case .notebookGrid: 22
        default: 26
        }
    }
}

@MainActor
private enum MealPegboardTileCache {
    private static var tiles: [MealPegboardTheme: UIImage] = [:]

    static func tile(for theme: MealPegboardTheme) -> UIImage {
        if let cached = tiles[theme] { return cached }
        let side = theme.tileSide
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            let cg = ctx.cgContext
            theme.baseUIColor.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: side, height: side))

            let center = CGPoint(x: side / 2, y: side / 2)
            let r = theme.holeRadius

            if theme != .notebookGrid {
                // 洞孔底缘微高光，模拟浅凹质感。
                UIColor.white.withAlphaComponent(0.92).setFill()
                cg.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r + 0.85, width: r * 2, height: r * 2))
            }

            theme.dotUIColor.setFill()
            cg.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }
        tiles[theme] = image
        return image
    }
}

struct MealPegboardBackground: View {
    let theme: MealPegboardTheme

    var body: some View {
        let tileImage = MealPegboardTileCache.tile(for: theme)
        ZStack(alignment: .top) {
            Rectangle()
                .fill(ImagePaint(image: Image(uiImage: tileImage), scale: 1))
            Rectangle()
                .fill(theme.borderColor)
                .frame(height: QiShiBorder.hairline)
        }
        .animation(.easeOut(duration: 0.22), value: theme)
    }
}

// =========================================================================
// 左上角模切日期贴纸（不含天气图标）+ 背景切换调色盘胶囊
// =========================================================================

struct MealPegboardDateSticker: View {
    let date: Date
    let calendar: Calendar
    @State private var textSize: CGSize = .zero

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    private var dateText: String {
        Self.monthDayFormatter.string(from: date)
    }

    private var weekdayText: String {
        Self.weekdayFormatter.string(from: date)
    }

    private var labelView: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: dateText)
                .font(QiShiTypography.font(.controlLabel, locale: Locale(identifier: "zh-Hans"), scaledSize: 16).weight(.semibold))
                .foregroundStyle(QiShiColor.textPrimary)
            Text(verbatim: weekdayText)
                .font(QiShiTypography.font(.caption, locale: Locale(identifier: "zh-Hans"), scaledSize: 13.5).weight(.medium))
                .foregroundStyle(QiShiColor.textMuted)
        }
        .fixedSize()
    }

    var body: some View {
        labelView
            .hidden()
            .accessibilityHidden(true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { textSize = $0 }
            .overlay {
                if textSize.width > 0, textSize.height > 0 {
                    let padX: CGFloat = 14
                    let padY: CGFloat = 11
                    StickerView(
                        size: CGSize(width: textSize.width + padX * 2, height: textSize.height + padY * 2),
                        appearance: .labelDieCut,
                        cacheKey: "pegboard-date-\(dateText)-\(weekdayText)"
                    ) {
                        labelView
                            .frame(width: textSize.width, height: textSize.height)
                    }
                    .rotationEffect(.degrees(-2))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(dateText) \(weekdayText)")
            .accessibilityIdentifier("meal-pegboard-date-sticker")
    }
}

struct MealPegboardThemePicker: View {
    @Binding var theme: MealPegboardTheme
    @Binding var isExpanded: Bool
    var onSelect: (MealPegboardTheme) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                    isExpanded.toggle()
                }
            } label: {
                QiShiIconView(
                    icon: .palette,
                    size: 15,
                    isDecorative: true,
                    tint: isExpanded ? QiShiColor.brandPrimary : QiShiColor.textSecondary
                )
                .frame(width: 28, height: 28)
                .background(QiShiColor.surfaceRaised, in: Circle())
                .overlay {
                    Circle().stroke(
                        isExpanded ? QiShiColor.brandPrimary.opacity(0.4) : QiShiColor.borderSubtle,
                        lineWidth: QiShiBorder.standard
                    )
                }
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.08), radius: 4, x: 0, y: 2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("切换洞洞墙背景"))
            .accessibilityIdentifier("meal-pegboard-theme-toggle")

            if isExpanded {
                HStack(spacing: 8) {
                    ForEach(MealPegboardTheme.allCases) { option in
                        let selected = option == theme
                        Button {
                            guard option != theme else {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                                    isExpanded = false
                                }
                                return
                            }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                theme = option
                            }
                            onSelect(option)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(option.baseColor)
                                Circle()
                                    .stroke(option.dotColor, lineWidth: 1.5)
                                Circle()
                                    .fill(option.dotColor)
                                    .frame(width: 5, height: 5)
                            }
                            .frame(width: 22, height: 22)
                            .overlay {
                                if selected {
                                    Circle()
                                        .stroke(QiShiColor.brandPrimary, lineWidth: 1.8)
                                        .padding(-2.5)
                                }
                            }
                            .contentShape(Circle().inset(by: -6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("meal-pegboard-theme-\(option.rawValue)")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(QiShiColor.surfaceRaised, in: Capsule())
                .overlay {
                    Capsule().stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                }
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.08), radius: 8, x: 0, y: 3)
                .transition(.scale(scale: 0.88, anchor: .leading).combined(with: .opacity))
            }
        }
    }
}

// =========================================================================
// 洞洞墙一行 3 盘图几何与防重叠自动排布引擎
// =========================================================================

enum MealWallLayoutEngine {
    static let horizontalPadding: CGFloat = 14
    static let topDateKeepOutBottom: CGFloat = 68
    static let topRainbowKeepOutWidth: CGFloat = 104
    static let topRainbowKeepOutHeight: CGFloat = 102
    static let stickerExtraBottomHeight: CGFloat = 34
    static let bottomBoardPadding: CGFloat = 128

    /// 单槽宽度：保证一行稳放 3 个盘图。
    static func slotWidth(for boardWidth: CGFloat) -> CGFloat {
        let usable = max(240, boardWidth - horizontalPadding * 2)
        return usable / 3
    }

    /// 盘图边长：比原双列缩小一圈，390pt 屏幕约 102pt。
    static func plateSide(for boardWidth: CGFloat) -> CGFloat {
        let slot = slotWidth(for: boardWidth)
        return min(104, max(82, floor(slot - 16)))
    }

    /// 行距（包含盘图 + 模切菜名标签 + 适度留白）。
    static func rowPitch(for boardWidth: CGFloat) -> CGFloat {
        plateSide(for: boardWidth) + 52
    }

    /// 基于食记 UUID 的确定性微倾角（-4.5° ... +4.5°）。
    static func defaultAngle(for id: UUID) -> Double {
        let value = UInt64(id.uuidString.prefix(8), radix: 16) ?? 0
        return Double(value % 901) / 100.0 - 4.5
    }

    /// 基于食记 UUID 的极轻手账抖动偏移，避免死板机械网格。
    private static func subtleJitter(for id: UUID) -> CGPoint {
        let hex = Array(id.uuidString.replacingOccurrences(of: "-", with: ""))
        guard hex.count >= 16,
              let a = UInt8(String(hex[8...9]), radix: 16),
              let b = UInt8(String(hex[10...11]), radix: 16) else { return .zero }
        let dx = (CGFloat(a) / 255.0 - 0.5) * 6.0
        let dy = (CGFloat(b) / 255.0 - 0.5) * 6.0
        return CGPoint(x: dx, y: dy)
    }

    /// 归一化坐标 -> 墙面像素中心点。
    static func point(for placement: MealWallPlacement, boardWidth: CGFloat) -> CGPoint {
        let safeW = max(1, boardWidth)
        return CGPoint(x: CGFloat(placement.x) * safeW, y: CGFloat(placement.y) * safeW)
    }

    /// 墙面像素中心点 -> 钳制到安全范围的归一化坐标。
    static func placement(for center: CGPoint, angle: Double, boardWidth: CGFloat) -> MealWallPlacement {
        let safeW = max(1, boardWidth)
        let halfPlate = plateSide(for: safeW) / 2
        let minX = halfPlate + 8
        let maxX = max(minX, safeW - halfPlate - 8)
        let minY = halfPlate + 22
        let clampedX = min(maxX, max(minX, center.x))
        let clampedY = max(minY, center.y)
        return MealWallPlacement(
            x: Double(clampedX / safeW),
            y: Double(clampedY / safeW),
            angle: angle
        ).clamped()
    }

    /// 为尚无坐标的盘图从左上日期下方留白处开始查找不与已有盘图及顶部禁入区冲突的空闲位置。
    static func assignMissingPlacements(
        items: [(id: UUID, existing: MealWallPlacement?)],
        boardWidth: CGFloat,
        hasRainbow: Bool
    ) -> [UUID: MealWallPlacement] {
        let safeW = max(300, boardWidth)
        let slot = slotWidth(for: safeW)
        let side = plateSide(for: safeW)
        let pitch = rowPitch(for: safeW)
        let halfPlate = side / 2

        let minCenterXSpacing = slot * 0.86
        let minCenterYSpacing = pitch * 0.84

        var occupied: [CGPoint] = []
        var assignments: [UUID: MealWallPlacement] = [:]

        for item in items {
            if let existing = item.existing {
                occupied.append(point(for: existing, boardWidth: safeW))
            }
        }

        let startY = topDateKeepOutBottom + halfPlate + 6
        let colCenters = (0..<3).map { col in
            horizontalPadding + slot * (CGFloat(col) + 0.5)
        }

        func hitsKeepOut(_ center: CGPoint) -> Bool {
            let rect = CGRect(
                x: center.x - halfPlate,
                y: center.y - halfPlate,
                width: side,
                height: side + 20
            )
            let dateRect = CGRect(x: 0, y: 0, width: 170, height: topDateKeepOutBottom)
            if rect.intersects(dateRect) { return true }
            if hasRainbow {
                let rainbowRect = CGRect(
                    x: safeW - topRainbowKeepOutWidth,
                    y: 0,
                    width: topRainbowKeepOutWidth,
                    height: topRainbowKeepOutHeight
                )
                if rect.intersects(rainbowRect) { return true }
            }
            return false
        }

        func collidesWithOccupied(_ center: CGPoint) -> Bool {
            occupied.contains { other in
                abs(center.x - other.x) < minCenterXSpacing && abs(center.y - other.y) < minCenterYSpacing
            }
        }

        for item in items where item.existing == nil {
            let jitter = subtleJitter(for: item.id)
            var chosen: CGPoint?

            // 第一轮：按 3 列行优先网格扫描（左上日期下方留白起步）。
            outer: for row in 0..<40 {
                let baseY = startY + CGFloat(row) * pitch
                for colCenter in colCenters {
                    let candidate = CGPoint(x: colCenter + jitter.x, y: baseY + jitter.y)
                    if !hitsKeepOut(candidate) && !collidesWithOccupied(candidate) {
                        chosen = candidate
                        break outer
                    }
                }
            }

            // 兜底：若前 40 行都被密集占用，向下半步扫描找到首个空位。
            if chosen == nil {
                var y = startY + 40 * pitch
                while y < safeW * 18 {
                    if let firstCol = colCenters.first {
                        let candidate = CGPoint(x: firstCol, y: y)
                        if !collidesWithOccupied(candidate) {
                            chosen = candidate
                            break
                        }
                    }
                    y += pitch * 0.5
                }
            }

            let finalPoint = chosen ?? CGPoint(x: colCenters[0], y: startY)
            occupied.append(finalPoint)
            assignments[item.id] = placement(
                for: finalPoint,
                angle: defaultAngle(for: item.id),
                boardWidth: safeW
            )
        }

        return assignments
    }

    /// 计算洞洞墙动态最小高度（至少铺满首屏）。
    static func boardHeight(
        centers: [CGPoint],
        boardWidth: CGFloat,
        viewportHeight: CGFloat
    ) -> CGFloat {
        let side = plateSide(for: boardWidth)
        let maxBottom = centers.map { $0.y + side / 2 + stickerExtraBottomHeight }.max() ?? 0
        return max(viewportHeight, maxBottom + bottomBoardPadding)
    }

    /// 计算跨越 ±180° 接缝时的最短旋转角度增量（度）。
    static func shortestAngleDeltaDegrees(from startRadians: Double, to endRadians: Double) -> Double {
        let delta = endRadians - startRadians
        return atan2(sin(delta), cos(delta)) * 180 / .pi
    }
}
