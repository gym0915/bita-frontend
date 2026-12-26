/**
 * [INPUT]: depends on SwiftUI and UIKit dynamic trait resolution
 * [OUTPUT]: exports QiShiColor semantic color tokens backed by PrimitiveColor grayscale, walnut brand palette, and 7-color glazed rainbow balance palette
 * [POS]: single source of truth for colors in Core/DesignSystem/Tokens; consumed by all Components and Features
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 业务界面使用的语义颜色。原始色值只在设计系统内部完成映射。
enum QiShiColor {
    // =========================================================================
    // 品牌主色（克制印章：仅用于核心转化按钮、一级选中态、打卡圆点与关键提示）
    // =========================================================================

    /// 品牌主色（焙茶胡桃棕 #57463A），用于选中状态、核心操作、食记打卡点与计时通知。
    static let brandPrimary = PrimitiveColor.brandWalnut

    // =========================================================================
    // 中性文字与图标色阶（高对比墨黑体系，兼顾年轻通透感与中老年可读性）
    // =========================================================================

    /// 主要文字和前景色，复用基础炭墨色。
    /// 使用：启动页、菜谱首页、详情、灶单、食记、设置、拍摄和选盘，以及通用控件。
    static let textPrimary = PrimitiveColor.ink
    /// 次要文字色。高对比度模式使用更深的色值。
    /// 使用：菜谱首页、详情、灶单、食记、设置和选盘，以及设置行、状态页和筛选标签。
    static let textSecondary = Color(uiColor: UIColor { traits in
        traits.accessibilityContrast == .high
            ? UIColor(red: 77 / 255, green: 75 / 255, blue: 71 / 255, alpha: 1.000)
            : UIColor(red: 99 / 255, green: 97 / 255, blue: 92 / 255, alpha: 1.000)
    })
    /// 弱提示文字色，复用基础中性浅灰色。
    /// 使用：菜谱首页搜索提示、灶单、入谱编辑器和底部计时信息。
    static let textMuted = PrimitiveColor.smoke
    /// 深色背景上的反白文字和图标色，复用纯白色。
    /// 使用：菜谱首页、详情、灶单、食记编辑、选盘和入谱，以及填充按钮、周日历。
    static let textInverse = PrimitiveColor.pureWhite
    /// 主要图标色，复用基础炭墨色。
    /// 使用：详情指标与章节图标、拍摄页，以及通用图标和图标按钮的默认颜色。
    static let iconPrimary = PrimitiveColor.ink
    /// 次要图标色，复用 `textSecondary`。
    /// 使用：菜谱首页、详情计时图标、灶单，以及设置行和状态视图。
    static let iconSecondary = textSecondary

    // =========================================================================
    // 画布、表面与边框色阶（极净纯白美术馆底盘）
    // =========================================================================

    /// 页面基础画布色（极净纯白 #FFFFFF）。
    /// 使用：启动页、菜谱首页、详情、设置和根导航；通用容器也会引用。
    static let surfaceCanvas = PrimitiveColor.pureWhite
    /// 纸纹纤维墨色；极净纯白画布默认不叠加纸纤维噪点（保留 Token 以维持组件接口兼容）。
    static let paperTextureInk = Color.clear
    /// 抬升卡片表面色（纯净白卡 #FFFFFF），配合细边框与柔影在纯白画布上形成层次。
    /// 使用：菜谱首页、详情卡片、灶单、食记、拍摄、选盘，以及通用抬升容器。
    static let surfaceRaised = PrimitiveColor.pureWhite
    /// 低强调度表面色（极清浅灰 #F4F4F3），用于标签底色、用量胶囊、步骤号与图片占位。
    /// 使用：菜谱首页、详情、食记编辑和入谱，以及图片占位和通用容器。
    static let surfaceSubtle = PrimitiveColor.mist
    /// 低强调度的边框与分隔线颜色（画廊细灰 #E8E8E6）。
    /// 使用：设置、菜谱详情、灶单、食记、选盘和根导航，以及通用按钮和容器。
    static let borderSubtle = PrimitiveColor.line
    /// 通用阴影的基础色，复用基础中性暖影墨色。
    /// 使用：入谱、菜谱详情和周日历；也通过阴影 Token 用于首页、食记、拍摄和选盘。
    static let shadowPrimary = PrimitiveColor.shadow
    /// 徽标背景色，当前复用 `textPrimary`。
    /// 使用：菜谱首页和工具栏计数徽标。
    static let badgeBackground = textPrimary

    // =========================================================================
    // 软雕塑表面辅助色（纯白画布轻量化方案，与 ShadowTokens.QiShiReliefShadow 配套）
    // =========================================================================

    /// 软雕塑控件的默认表面色（极浅暖灰 #F7F7F6，与纯白画布保持柔和层次）。
    static let reliefFace = Color(.sRGB, red: 0.9686, green: 0.9686, blue: 0.9647, opacity: 1.000)
    /// 软雕塑表面的高光，白色、不透明度 95%。
    static let reliefLight = Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.950)
    /// 软雕塑表面的浅阴影，黑色、不透明度 7%。
    static let reliefShade = Color(.sRGB, red: 0.0000, green: 0.0000, blue: 0.0000, opacity: 0.070)
    /// 软雕塑控件按下时的内侧深阴影，黑色、不透明度 12%。
    static let reliefDeepShade = Color(.sRGB, red: 0.0000, green: 0.0000, blue: 0.0000, opacity: 0.120)

    // =========================================================================
    // 系统状态色（与品牌主色彻底解耦）
    // =========================================================================

    /// 系统危险与错误色（#D92D20），仅用于删除操作、失败提示与错误状态。
    static let statusError = PrimitiveColor.dangerRed
    /// 系统绿色，表示操作或连接成功；保留高对比度适配。
    /// 使用：设置页中的服务连接成功状态；食记编辑反馈。
    static let statusSuccess = lightSystemColor(.systemGreen)
    /// 琥珀警告色，表示非阻断性的提醒或告警状态。
    /// 使用：食记编辑中的提醒反馈图标。
    static let statusWarning = Color(.sRGB, red: 0.72, green: 0.54, blue: 0.04)

    // =========================================================================
    // 领域专用色（阅读高亮、相机取景与调试标注）
    // =========================================================================

    /// 步骤文本的柔和阅读划线，低饱和暖沙色，不透明度 36%。
    /// 使用：菜谱详情和灶单中的步骤文字高亮。
    static let readingHighlight = Color(.sRGB, red: 242 / 255, green: 201 / 255, blue: 93 / 255, opacity: 0.36)
    /// 相机取景区域的黑色背景。
    static let cameraPreview = Color.black
    /// 相机取景区域的白色前景色。
    static let cameraOverlay = Color.white
    /// 贝壳快门的金色描边。
    static let cameraShutterGold = Color(.sRGB, red: 0.83, green: 0.64, blue: 0.20)
    /// 坐标校验中模型结果的系统青色标记。
    static let coordinateValidationLLM = lightSystemColor(.systemCyan)

    // =========================================================================
    // 饮食色谱 8 大类色盘（从外到内彩虹釉彩：食记彩虹贴纸与营养色谱共用）
    // =========================================================================

    /// 1 · 水果（莓果粉 #D68FA6）。
    static let mealBalanceFruits = Color(.sRGB, red: 214 / 255, green: 143 / 255, blue: 166 / 255)
    /// 2 · 肉禽水产（陶釉橘红 #D88973）。
    static let mealBalanceMeat = Color(.sRGB, red: 216 / 255, green: 137 / 255, blue: 115 / 255)
    /// 3 · 蛋类（蜜釉暖黄 #D8AF62）。
    static let mealBalanceEggs = Color(.sRGB, red: 216 / 255, green: 175 / 255, blue: 98 / 255)
    /// 4 · 豆类及豆制品（嫩豆绿 #A5B878）。
    static let mealBalanceLegumes = Color(.sRGB, red: 165 / 255, green: 184 / 255, blue: 120 / 255)
    /// 5 · 蔬菜菌菇（鼠尾草绿 #79A58A）。
    static let mealBalanceVegetables = Color(.sRGB, red: 121 / 255, green: 165 / 255, blue: 138 / 255)
    /// 6 · 乳制品（晴空蓝 #80ACCA）。
    static let mealBalanceDairy = Color(.sRGB, red: 128 / 255, green: 172 / 255, blue: 202 / 255)
    /// 7 · 坚果种子（榛果棕 #BA9068）。
    static let mealBalanceNuts = Color(.sRGB, red: 186 / 255, green: 144 / 255, blue: 104 / 255)
    /// 8 · 谷物薯类（紫薯釉紫 #A28DBA）。
    static let mealBalanceGrains = Color(.sRGB, red: 162 / 255, green: 141 / 255, blue: 186 / 255)

    // =========================================================================
    // 扩展视觉场景令牌（骨架微光、会员卡、暗场相机背景与水粉植物画布）
    // =========================================================================

    /// 图片加载骨架屏扫光高光色。
    static let skeletonShimmerHighlight = Color(.sRGB, red: 1.00, green: 0.988, blue: 0.960, opacity: 0.88)
    /// 会员卡香槟金点缀色。
    static let membershipGold = Color(.sRGB, red: 0.95, green: 0.84, blue: 0.65)
    /// 会员卡深焙胡桃渐变色组。
    static let membershipCardGradient: [Color] = [
        Color(.sRGB, red: 0.16, green: 0.12, blue: 0.10),
        Color(.sRGB, red: 0.27, green: 0.19, blue: 0.14),
        Color(.sRGB, red: 0.40, green: 0.29, blue: 0.19),
    ]
    /// 相机多拍界面深色暗场背景渐变色组。
    static let cameraBackdropGradient: [Color] = [
        Color(.sRGB, red: 0.14, green: 0.13, blue: 0.12),
        Color(.sRGB, red: 0.08, green: 0.08, blue: 0.08),
    ]

    /// 饮食均衡花朵种类水粉着色盘（供 MealPlantBloomKind 使用）。
    enum BloomPalette {
        static let grains = Color(.sRGB, red: 0.56, green: 0.40, blue: 0.54)
        static let vegetables = Color(.sRGB, red: 0.35, green: 0.54, blue: 0.32)
        static let fruits = Color(.sRGB, red: 0.85, green: 0.36, blue: 0.42)
        static let eggs = Color(.sRGB, red: 0.91, green: 0.74, blue: 0.31)
        static let legumes = Color(.sRGB, red: 0.84, green: 0.72, blue: 0.42)
        static let dairy = Color(.sRGB, red: 0.38, green: 0.55, blue: 0.70)
        static let seafood = Color(.sRGB, red: 0.34, green: 0.52, blue: 0.68)
        static let redMeat = Color(.sRGB, red: 0.74, green: 0.36, blue: 0.30)
        static let poultry = Color(.sRGB, red: 0.80, green: 0.55, blue: 0.30)
        static let nuts = Color(.sRGB, red: 0.62, green: 0.44, blue: 0.30)
        static let teaCoffee = Color(.sRGB, red: 0.44, green: 0.34, blue: 0.28)
    }

    /// 饮食植物插画画布水粉色盘（供 MealPlantCanvasView 茎叶、陶盆与占位花朵使用）。
    enum BotanicalCanvas {
        static let stemGlow = Color(.sRGB, red: 0.53, green: 0.65, blue: 0.35)
        static let stemCore = Color(.sRGB, red: 0.34, green: 0.50, blue: 0.29)
        static let leaf = Color(.sRGB, red: 0.44, green: 0.61, blue: 0.35)
        static let terracotta = Color(.sRGB, red: 0.78, green: 0.43, blue: 0.25)
        static let potCream = Color(.sRGB, red: 0.94, green: 0.87, blue: 0.76)
        static let soil = Color(.sRGB, red: 0.16, green: 0.15, blue: 0.14)
        static let sproutStem = Color(.sRGB, red: 0.36, green: 0.53, blue: 0.30)
        static let sproutLeafLight = Color(.sRGB, red: 0.53, green: 0.67, blue: 0.36)
        static let sproutLeafDark = Color(.sRGB, red: 0.37, green: 0.55, blue: 0.31)
        static let eggPetal = Color(.sRGB, red: 0.98, green: 0.96, blue: 0.91)
        static let milkBottle = Color(.sRGB, red: 0.96, green: 0.94, blue: 0.89)
        static let strawberrySeed = Color(.sRGB, red: 0.96, green: 0.92, blue: 0.82)
        static let pollen = Color(.sRGB, red: 0.95, green: 0.88, blue: 0.70)
    }

    private static func lightSystemColor(_ color: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            let lightTraits = traits.modifyingTraits { $0.userInterfaceStyle = .light }
            return color.resolvedColor(with: lightTraits)
        })
    }
}

private enum PrimitiveColor {
    /// 品牌主色原色：焙茶胡桃棕 (#57463A)，白字对比度约 9.4:1 (AAA)。
    static let brandWalnut = Color(.sRGB, red: 87 / 255, green: 70 / 255, blue: 58 / 255, opacity: 1.000)
    /// 危险与错误原色：系统正红 (#D92D20)，与品牌色语义隔离。
    static let dangerRed = Color(.sRGB, red: 217 / 255, green: 45 / 255, blue: 32 / 255, opacity: 1.000)
    /// 基础炭墨色 (#141413)。由 `textPrimary` 和 `iconPrimary` 使用。
    static let ink = Color(.sRGB, red: 20 / 255, green: 20 / 255, blue: 19 / 255, opacity: 1.000)
    /// 极净纯白色 (#FFFFFF)。由 `surfaceCanvas`、`surfaceRaised` 和 `textInverse` 使用。
    static let pureWhite = Color(.sRGB, red: 1.000, green: 1.000, blue: 1.000, opacity: 1.000)
    /// 极清浅灰色 (#F4F4F3)。由 `surfaceSubtle` 使用。
    static let mist = Color(.sRGB, red: 244 / 255, green: 244 / 255, blue: 243 / 255, opacity: 1.000)
    /// 基础弱提示文字色 (#8E8C86)。由 `textMuted` 使用。
    static let smoke = Color(.sRGB, red: 142 / 255, green: 140 / 255, blue: 134 / 255, opacity: 1.000)
    /// 基础画廊细边框色 (#E8E8E6)。由 `borderSubtle` 使用。
    static let line = Color(.sRGB, red: 232 / 255, green: 232 / 255, blue: 230 / 255, opacity: 1.000)
    /// 基础中性柔影墨色，在极净纯白画布上保持通透不发黄。由 `shadowPrimary` 使用。
    static let shadow = Color(.sRGB, red: 0.08, green: 0.07, blue: 0.06, opacity: 1.000)
}
