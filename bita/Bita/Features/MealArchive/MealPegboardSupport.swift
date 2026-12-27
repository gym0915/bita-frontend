/**
 * [INPUT]: 依赖 SwiftUI、UIKit 触觉反馈、WeeklyCalendarDates、MealWallPlacement 与设计系统令牌。
 * [OUTPUT]: 提供交错竖孔背景、模切日期贴纸、回到今日按钮和盘图排布与堆叠顺序。
 * [POS]: 为食记画布提供洞洞墙外观和摆放几何。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct CalendarReturnTodayButton: View {
    @Binding var calendarSelection: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let dates = WeeklyCalendarDates()
            if dates.week(calendarSelection) < dates.week(context.date) {
                Button {
                    let today = Calendar.autoupdatingCurrent.startOfDay(for: Date())
                    if !Calendar.autoupdatingCurrent.isDate(calendarSelection, inSameDayAs: today) {
                        withAnimation(AppMotion.navigationSelection(reduceMotion: reduceMotion)) {
                            calendarSelection = today
                        }
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                } label: {
                    Text("calendar.returnToday")
                        .appTypography(.controlLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, AppSpacing.small)
                        .frame(minHeight: 32)
                        .appNavigationCapsuleSurface(interactive: true)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(AppColor.brandPrimary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("calendar-return-today")
            }
        }
    }
}

struct MealPegboardBackground: View {
    var body: some View {
        Canvas { context, size in
            let pitch: CGFloat = 26
            let columns = Int((size.width - 56) / pitch) + 1
            let rows = Int((size.height - 100) / pitch) + 1
            guard columns > 1, rows > 0 else { return }

            // 每隔一行少一个孔，两侧留白对称。
            var slots = Path()
            for row in 0..<rows {
                let count = columns - row % 2
                let start = (size.width - CGFloat(count - 1) * pitch) / 2
                let y = 64 + CGFloat(row) * pitch
                for column in 0..<count {
                    let x = start + CGFloat(column) * pitch
                    slots.addRoundedRect(
                        in: CGRect(x: x - 1.4, y: y - 4.5, width: 2.8, height: 9),
                        cornerSize: CGSize(width: 1.4, height: 1.4)
                    )
                }
            }
            context.fill(slots.offsetBy(dx: 0, dy: 0.8), with: .color(AppColor.surfaceRaised))
            context.fill(slots, with: .color(AppColor.brandPrimary.opacity(0.21)))
        }
        .background(AppColor.brandPrimary.opacity(0.055))
        .background(AppColor.surfaceCanvas)
    }
}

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
                .font(AppTypography.font(.controlLabel, locale: Locale(identifier: "zh-Hans"), scaledSize: 16).weight(.semibold))
                .foregroundStyle(AppColor.textPrimary)
            Text(verbatim: weekdayText)
                .font(AppTypography.font(.caption, locale: Locale(identifier: "zh-Hans"), scaledSize: 13.5).weight(.medium))
                .foregroundStyle(AppColor.textMuted)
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

// =========================================================================
// 洞洞墙一行 3 盘图几何与防重叠自动排布引擎
// =========================================================================

enum MealWallLayoutEngine {
    // 旧记录和离线并发可能同层。用稳定标识保证各设备的显示顺序一致。
    static func stackRanks(_ placements: [UUID: MealWallPlacement]) -> [UUID: Int] {
        let ordered = placements.sorted { lhs, rhs in
            let left = lhs.value.zIndex ?? 0
            let right = rhs.value.zIndex ?? 0
            return left == right ? lhs.key.uuidString < rhs.key.uuidString : left < right
        }
        return Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element.key, $0.offset + 1) })
    }

    static func nextLayer(_ placements: some Sequence<MealWallPlacement>) -> Int {
        (placements.compactMap(\.zIndex).max() ?? 0) + 1
    }

    static let horizontalPadding: CGFloat = 14
    static let topDateKeepOutBottom: CGFloat = 68
    static let topRainbowKeepOutWidth: CGFloat = 176
    static let topRainbowKeepOutHeight: CGFloat = 48
    static let stickerExtraBottomHeight: CGFloat = 34
    static let bottomBoardPadding: CGFloat = 128

    /// 单槽宽度：保证一行稳放 3 个盘图。
    static func slotWidth(for boardWidth: CGFloat) -> CGFloat {
        let usable = max(240, boardWidth - horizontalPadding * 2)
        return usable / 3
    }

    /// 盘图边长：比原双列缩小一圈，390pt 屏幕约 104pt。
    static func plateSide(for boardWidth: CGFloat) -> CGFloat {
        let slot = slotWidth(for: boardWidth)
        return min(104, max(82, floor(slot - 16)))
    }

    /// 洞洞墙「盘图优先」视觉层级：盘图突出为主角，原图贴纸与未选盘 Vision 抠图适当收敛避免抢镜。
    enum ArtworkVisualTier: Equatable {
        case plated
        case originalSticker
        case visionCutout

        var sideMultiplier: CGFloat {
            switch self {
            case .plated: 1.02
            case .originalSticker: 0.86
            case .visionCutout: 0.84
            }
        }
    }

    static func artworkTier(for photo: MealPhoto, landing: PhotoLanding? = nil) -> ArtworkVisualTier {
        if photo.platedArtwork != nil { return .plated }
        if photo.showsOriginalSticker || (landing?.id == photo.id && landing?.usesOriginal == true) {
            return .originalSticker
        }
        if photo.snapshot?.source == .recipe && photo.displayImageURL == nil {
            return .plated
        }
        return .visionCutout
    }

    static func artworkSide(for photo: MealPhoto, landing: PhotoLanding? = nil, plateSide: CGFloat) -> CGFloat {
        (plateSide * artworkTier(for: photo, landing: landing).sideMultiplier).rounded(.toNearestOrAwayFromZero)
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
    static func placement(for center: CGPoint, angle: Double, boardWidth: CGFloat, zIndex: Int? = nil) -> MealWallPlacement {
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
            angle: angle,
            zIndex: zIndex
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

        var layer = nextLayer(items.compactMap(\.existing))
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
                boardWidth: safeW,
                zIndex: layer
            )
            layer += 1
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
