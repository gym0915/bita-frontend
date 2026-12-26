/**
 * [INPUT]: 依赖 CoreGraphics 的 CGFloat，LayoutTokens.swift 的通用布局尺度，以及 ShadowTokens.swift 的 AppShadowParameters。
 * [OUTPUT]: 提供纸纹、详情页、入谱纸张、分类控件、选盘与提取过渡页布局 Token。
 * [POS]: 定义页面与组件专用尺度；共用尺度来自 LayoutTokens.swift。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics

/// 纸纤维使用固定尺寸平铺，避免随着页面高度放大成粗糙褶皱。
enum AppPaperTextureLayout {
    static let tileWidth: CGFloat = 240
}

/// 盘面居中，纸面从完整盘沿下方开始；所有运动共用实际滚动距离。
enum AppDetailHeroLayout {
    static let viewportRatio: CGFloat = 0.5
    /// 卡片位于盘面自然落位下方，保持上下留白均衡，同时首屏完整保留菜名与概览。
    static let imageVisibleRatio: CGFloat = 0.96
    static let imageNavigationGap: CGFloat = -12
    static let glowCenterX: CGFloat = 0.5
    static let glowCenterY: CGFloat = 0.52
    static let glowRadiusFraction: CGFloat = 0.56
    static let overlap: CGFloat = AppSpacing.large
    /// 顶图摆盘按钮与详情页系统导航按钮右边缘对齐。
    static let platingButtonTrailingInset: CGFloat = 26
    static let parallaxRatio: CGFloat = 0.3
    static let rotationPerPoint: CGFloat = 0.05
    static let navigationThreshold: CGFloat = 320
    static let actionHideThreshold: CGFloat = 80
    static let directionThreshold: CGFloat = 6
    static let metricIconSize: CGFloat = AppIconSize.medium
    static let stepBadgeSize: CGFloat = 26
    static let stepBadgeRadius: CGFloat = 6
    static let preparationMarkerSize: CGFloat = 8
    static let actionHiddenOffset: CGFloat = 160
    static let actionBottomPadding: CGFloat = 128
}

/// 入谱纸张的文字、横线及装订孔共用纵向网格；行高随正文缩放。
enum AppRecipePaperLayout {
    static let lineHeight: CGFloat = 40
    static let fontSize: CGFloat = 17
    static let textInset: CGFloat = 28
    static let ruleInset: CGFloat = 25
    static let rulePositionRatio: CGFloat = 0.95
    static let textVerticalOffset: CGFloat = -2
    static let trackingRatio: CGFloat = 0.035
    static let textureOpacity: CGFloat = 0.6
    static let holeCenter: CGFloat = 10
    static let holeRadius: CGFloat = 4.5
    static let dashLength: CGFloat = 6
    static let dashGap: CGFloat = 4
    static let ruleOpacity: CGFloat = 0.32
    static let holeOpacity: CGFloat = 0.75
    static let holeBorderOpacity: CGFloat = 0.16
    static let textureSize: CGFloat = 160
    static let fiberCount = 7000
}

/// 首页搜索与轻量分类的视觉尺寸，点击区域仍至少为 44pt。
enum AppLibraryControls {
    static let searchMinimumHeight: CGFloat = 56
    static let categoryIconSize: CGFloat = AppIconSize.expressive
    static let categoryVisualHeight: CGFloat = 32
    static let categoryMinimumWidth: CGFloat = 48
    static let touchMinimumHeight: CGFloat = AppTouchTarget.minimum
}

/// 选盘固定舞台、底部物料托盘与装盘浮落编排的视觉尺寸参数。
enum AppPlatePickerLayout {
    static let floatingPlateLayer: Double = 1
    static let navigationLayer: Double = 2
    static let stageMaxSide: CGFloat = 336
    static let stageTitleReservedHeight: CGFloat = 76
    static let trayColumns = 4
    static let trayVisibleRows = 2
    static let trayItemSide: CGFloat = 76
    static let trayItemCornerRadius: CGFloat = AppRadius.card
    static let traySelectedScale: CGFloat = 1.04
    static let trayUnselectedScale: CGFloat = 0.95
    static let traySelectedLift: CGFloat = 3
    static let plateSwipeThreshold: CGFloat = 44
    static let plateSwapTravel: CGFloat = 44
    static let plateSwapTiltDegrees: Double = 8
    static let foodLiftScale: CGFloat = 1.065
    static let foodLiftOffsetY: CGFloat = -9

    // 提取过渡页：主体由贴面状态浮起，状态文案贴主体下沿
    static let preparationRestScale: CGFloat = 0.97
    static let preparationRestOffsetY: CGFloat = 8
    static let preparationLiftOffsetY: CGFloat = -6
    static let preparationRestShadow = AppShadowParameters(opacity: 0.04, radius: 4, x: 0, y: 3)
    static let preparationLiftShadow = AppShadowParameters(opacity: 0.12, radius: 22, x: 0, y: 18)
    static let preparationStatusGap: CGFloat = AppSpacing.xLarge
    static let preparationStatusHeight: CGFloat = 44
    static let preparationProgressWidth: CGFloat = 72
    static let preparationProgressSegment: CGFloat = 24
    static let preparationProgressHeight: CGFloat = 2
    static let preparationMaxSampleOffset = CGSize(width: 18, height: 18)
    static let preparationFrameInterval: Double = 1.0 / 60
}
