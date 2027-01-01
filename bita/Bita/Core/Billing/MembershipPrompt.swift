/**
 * [INPUT]: 读取账号权益、用量与任务错误。
 * [OUTPUT]: 提供操作许可与可绑定的场景提示。
 * [POS]: 仅限制新增选择、拍摄、趋势和新皮肤应用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct MembershipPrompt: Identifiable {
    enum Reason: Equatable {
        case recipeSelection, photoBurst, nutritionHistory, plateSkin, missingSnapshot
        case job(BillingIssue)
    }
    let id = UUID()
    let reason: Reason
    let message: String
    let upgradeRequired: Bool

    init(_ reason: Reason, _ message: String, upgrade: Bool) {
        self.reason = reason
        self.message = message
        upgradeRequired = upgrade
    }

    init?(issue: BillingIssue, snapshot: EntitlementSnapshot?, usage: UsageSnapshot?) {
        let reason = Reason.job(issue)
        switch issue {
        case .freeConcurrency: self.init(reason, "已有食谱正在整理，升级 Pro 可同时整理更多食谱", upgrade: true)
        case .subscriberConcurrency: self.init(reason, "正在整理的食谱已达上限，请稍后重试", upgrade: false)
        case .freeAIDisabled: self.init(reason, "当前 AI 功能仅限 Pro 会员使用", upgrade: true)
        case .dailyMealEdit: self.init(reason, "今日语音调整已达合理使用上限，明日 0 点恢复", upgrade: false)
        case let .quota(tier, trial, reset, limit, message):
            let free = (tier ?? snapshot?.tier ?? usage?.tier) == .free
            if !free && (trial ?? snapshot?.isTrial ?? usage?.isTrial ?? false) {
                let amount = limit.map { "（\($0) 次）" } ?? ""
                self.init(reason, message ?? "试用期 AI 体验额度\(amount)已用完，转为正式会员后解锁完整月额度", upgrade: false)
            } else {
                let date = (reset ?? usage?.resetsAt).map {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
                    formatter.dateFormat = "yyyy-MM-dd HH:mm"
                    return free ? "，将于 \(formatter.string(from: $0)) 重置" : "，本期于 \(formatter.string(from: $0)) 结束"
                } ?? ""
                self.init(reason, "\(free ? "本月免费 " : "本期 ")AI 额度已用完\(date)", upgrade: free)
            }
        case .otherAccount, .unavailable: return nil
        }
    }
}

extension SubscriptionManager {
    var hasFullNutritionHistory: Bool { isPro && entitlements?.features.nutritionStatsScope == "full_history" }

    func allowRecipeSelection(count: Int) -> Bool {
        allow(count, limit: entitlements?.limits.maxRecipeSelectionCount, reason: .recipeSelection, unit: "道食谱")
    }

    func allowMealPhoto(count: Int) -> Bool {
        allow(count, limit: entitlements?.limits.maxMealPhotoBurstCount, reason: .photoBurst, unit: "张照片")
    }

    private func allow(_ count: Int, limit: Int?, reason: MembershipPrompt.Reason, unit: String) -> Bool {
        guard !closed else { return false }
        guard let limit else {
            if count <= 1 { return true }
            prompt = MembershipPrompt(.missingSnapshot, "暂时无法获取权益，请联网重试", upgrade: false)
            return false
        }
        guard count > limit else { return true }
        prompt = MembershipPrompt(reason, "当前方案一次最多选择 \(limit) \(unit)", upgrade: !isPro)
        return false
    }

    func allowPlateSave(isPremium: Bool) -> Bool {
        guard isPremium else { return true }
        guard isPro && entitlements?.features.plateSkins == "all" else {
            prompt = MembershipPrompt(.plateSkin, "升级 Pro 解锁这款餐盘", upgrade: true)
            return false
        }
        return true
    }

    func requestNutritionHistory() {
        if !hasFullNutritionHistory {
            prompt = MembershipPrompt(.nutritionHistory, "升级 Pro 查看完整营养趋势", upgrade: true)
        }
    }
}
