/**
 * [INPUT]: 依赖 Recipe 值模型和固定测试数据。
 * [OUTPUT]: 提供调试与界面测试使用的食谱样本。
 * [POS]: Domain 模块的食谱样本，仅在调试构建中启用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation

extension Recipe {
    /// 固定标识及时间让列表排序和 UI 测试可重复。
    static let fixtureLongLibrary: [Recipe] = (1...24).map { index in
        Recipe(id: UUID(uuidString: String(format: "20000000-0000-0000-0000-%012d", index))!,
               name: "菜谱 \(index)", category: "other",
               createdAt: Date(timeIntervalSince1970: 1_795_000_000 - Double(index)))
    }

    static let fixtureLibrary: [Recipe] = [
        Recipe(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!, name: "黑椒香煎牛排",
            category: "meat", servings: .init(estimatedPeople: 2),
            equipment: [.init(name: "厚底煎锅", required: true)],
            ingredients: [
                .init(name: "西冷牛排", uses: [.init(at: "回温牛排", quantityValue: 400, unit: "g", anchor: "牛排")]),
                .init(name: "黄油", uses: [.init(at: "淋黄油", quantityValue: 30, unit: "g", anchor: "黄油")]),
                .init(name: "迷迭香", uses: [.init(at: "淋黄油", quantityValue: 2, unit: "根", anchor: "迷迭香")]),
                .init(name: "黑胡椒", uses: [.init(at: "调味", quantityValue: 5, unit: "g", anchor: "黑胡椒")]),
                .init(name: "海盐", uses: [.init(at: "调味", quantityValue: 2, unit: "g", anchor: "盐")]),
            ], tools: [.init(name: "食物夹")],
            preparation: [.init(step: "回温牛排", details: "牛排提前回温并擦干表面"), .init(step: "调味", details: "两面均匀撒盐与黑胡椒")],
            steps: [
                .init(order: 1, step: "煎牛排", details: "煎锅烧热后放入牛排，每面煎约两分钟。", timers: [.init(label: "单面煎制", seconds: 120, text: "两分钟")]),
                .init(order: 2, step: "淋黄油", details: "加入黄油和迷迭香，将融化黄油反复淋在牛排表面。"),
                .init(order: 3, step: "静置", details: "离火静置五分钟后切片。", timers: [.init(label: "静置", seconds: 300, text: "五分钟")]),
            ], tips: ["静置能让肉汁重新分布，切开时不易流失。"],
            createdAt: Date(timeIntervalSince1970: 1_795_000_000), updatedAt: Date(timeIntervalSince1970: 1_795_000_000)
        ),
        Recipe(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!, name: "南瓜浓汤",
            category: "soups", servings: .init(estimatedPeople: 3), equipment: [.init(name: "汤锅", required: true)],
            ingredients: [
                .init(name: "南瓜", uses: [.init(at: "处理食材", quantityValue: 500, unit: "g", anchor: "南瓜")]),
                .init(name: "洋葱", uses: [.init(at: "处理食材", quantityValue: 0.5, unit: "个", anchor: "洋葱")]),
                .init(name: "牛奶", uses: [.init(at: "打汤", quantityValue: 200, unit: "ml", anchor: "牛奶")]),
                .init(name: "水", uses: [.init(at: "煮南瓜", quantityValue: 500, unit: "ml", anchor: "清水")]),
            ], tools: [.init(name: "料理棒")], preparation: [.init(step: "处理食材", details: "南瓜去皮切块，洋葱切丝")],
            steps: [.init(order: 1, step: "煮南瓜", details: "炒软洋葱，加入南瓜与清水煮至软烂。"), .init(order: 2, step: "打汤", details: "搅打细腻，加入牛奶小火加热。")],
            createdAt: Date(timeIntervalSince1970: 1_794_900_000), updatedAt: Date(timeIntervalSince1970: 1_794_900_000)
        ),
        Recipe(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!, name: "鲜虾蒸饺",
            category: "staples", servings: .init(estimatedPeople: 4), equipment: [.init(name: "蒸笼", required: true)],
            ingredients: [
                .init(name: "饺子皮", uses: [.init(at: "包饺子", quantityValue: 16, unit: "块", anchor: "饺子皮")]),
                .init(name: "虾仁", uses: [.init(at: "切馅", quantityValue: 220, unit: "g", anchor: "虾仁")]),
                .init(name: "荸荠", uses: [.init(at: "切馅", quantityValue: 4, unit: "个", anchor: "荸荠")]),
                .init(name: "生抽", uses: [.init(at: "拌馅", quantityValue: 15, unit: "ml", anchor: "生抽")]),
            ], tools: [.init(name: "料理碗")], preparation: [.init(step: "切馅", details: "虾仁拍碎，荸荠切末")],
            steps: [.init(order: 1, step: "拌馅", details: "馅料加入生抽并搅拌至上劲。"), .init(order: 2, step: "包饺子", details: "包入饺子皮，水开后大火蒸八分钟。", timers: [.init(label: "蒸饺", seconds: 480, text: "八分钟")])],
            tips: ["蒸笼垫纸刷薄油，避免粘底。"],
            createdAt: Date(timeIntervalSince1970: 1_794_800_000), updatedAt: Date(timeIntervalSince1970: 1_794_800_000)
        ),
    ]
}
#endif
