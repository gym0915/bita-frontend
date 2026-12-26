/**
 * [INPUT]: 依赖 SwiftUI 的 Animation。
 * [OUTPUT]: 提供 QiShiMotion 动效时长和动画曲线。
 * [POS]: 定义设计系统的基础节奏与场景动效，供组件和页面共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum QiShiMotion {
    // --------------------------------------------------
    // 全局基础节奏：瞬时反馈、常规切换、弹性强调、软雕塑按压
    // --------------------------------------------------
    static let feedbackDuration = 0.12
    static let transitionDuration = 0.22
    static let emphasisDuration = 0.32
    static let reliefDuration = 0.18

    static func feedback(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: feedbackDuration)
    }

    static func transition(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.77, 0, 0.175, 1, duration: transitionDuration)
    }

    static func emphasis(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: emphasisDuration, bounce: 0.18)
    }

    // --------------------------------------------------
    // 导航、列表与悬浮胶囊编排
    // --------------------------------------------------
    enum StaggerEntrance {
        static let interval = 0.05
        static let response = 0.34
        static let dampingFraction = 0.82

        static func animation(reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .spring(response: response, dampingFraction: dampingFraction)
        }
    }

    static let navigationEntranceDuration = 0.28
    static let homeSearchExpansionDuration = 0.28

    static func navigationSelection(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.24)
    }

    /// 栏目整页平移使用无回弹弹簧，收尾更平稳。
    static func sectionPageSwitch(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)
    }

    static func navigationEntrance(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: navigationEntranceDuration)
    }

    /// 导航搜索以右侧设置入口为锚点，轻微回弹展开，减少动态效果时立即切换。
    static func homeSearchExpansion(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: homeSearchExpansionDuration, bounce: 0.12)
    }

    /// 计时胶囊仅在出现和消失时缩放回弹，避免每秒读数更新触发弹跳。
    static func timerCapsuleVisibility(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: feedbackDuration)
            : .spring(response: 0.30, dampingFraction: 0.7, blendDuration: 0)
    }

    // --------------------------------------------------
    // 拍照与抠图仪式感
    // --------------------------------------------------
    static let photoFocusHoldDuration = 1.0
    static let photoPreviewDuration = 0.22
    static let photoRecognitionSweepDuration = 0.65
    static let photoRecognitionInterval = 3.0
    static let photoDissolveDuration = 0.9
    static let photoSubjectHoldDuration = 1.0
    static let photoPlateFlightDuration = 0.65
    static let photoStickerRevealDuration = 0.22
    static let photoCapturePresentationDuration = 0.38

    /// 提取后的主体缓慢上移，轻微回弹后停在确认位置。
    static func photoSubjectRise(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.08)
    }

    static func photoCapturePresentation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: photoCapturePresentationDuration)
    }

    static func photoStickerLanding(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: 0.5, bounce: 0)
    }

    /// 提取过渡页状态文案在主体浮起后淡入。
    static func platingStatusReveal(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: transitionDuration).delay(0.25)
    }

    /// 提取过渡页细进度条往复滑动。
    static func platingProgressShuttle(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 1.1).repeatForever(autoreverses: true)
    }

    static func photoPlateFlight(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: photoPlateFlightDuration)
    }

    // --------------------------------------------------
    // 换盘与入灶单物理动效
    // --------------------------------------------------
    static let cookingFlightDuration = 1.0
    static let cookingFlightFadeDuration = 0.2

    static var cookingFlight: Animation {
        .timingCurve(0.33, 0, 0.2, 1, duration: cookingFlightDuration)
    }

    /// 换盘时食物轻快浮起与托盘选中微抬。
    static func plateLift(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78)
    }

    /// 换盘时新旧器皿方向性滑旋落定。
    static func plateSwap(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.80)
    }

    /// 换盘完成后食物带克制微回弹稳稳落回盘心。
    static func foodSettle(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.70)
    }
}
