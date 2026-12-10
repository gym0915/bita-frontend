/**
 * [INPUT]: 接收菜谱 UUID、未拍照菜谱 ID 和最近任务或菜谱的 ID。使用 Asset Catalog 中的成品、素盘与透明花纹资源名。
 * [OUTPUT]: 提供 UUID 对应的盘面配置和索引。为新菜谱生成匹配最少使用盘面的 UUID，同次数时避开最近盘面。
 * [POS]: RecipeLibrary 的盘面目录。整理卡分层取图，正式卡、详情和食记共用成品图映射。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct RecipeOrganizingPlateSpec: Equatable, Sendable {
    let compositeAssetName: String
    let vesselAssetName: String
    let patternAssetName: String
}

enum RecipeOrganizingPlateCatalog {
    private static let plates = [
        RecipeOrganizingPlateSpec(
            compositeAssetName: "RecipeOrganizingPlateKoi",
            vesselAssetName: "RecipeOrganizingPlateVesselRound",
            patternAssetName: "RecipeOrganizingPlatePatternKoi"
        ),
        RecipeOrganizingPlateSpec(
            compositeAssetName: "RecipeOrganizingPlateLemon",
            vesselAssetName: "RecipeOrganizingPlateVesselRound",
            patternAssetName: "RecipeOrganizingPlatePatternLemon"
        )
    ]

    static let assetNames = plates.map(\.compositeAssetName)

    static func plate(for recipeID: UUID) -> RecipeOrganizingPlateSpec {
        plates[plateIndex(for: recipeID)]
    }

    static func plateIndex(for recipeID: UUID) -> Int {
        var uuid = recipeID.uuid
        // FNV-1a 固定字节顺序与种子，跨进程保留同一映射。
        let hash = withUnsafeBytes(of: &uuid) { bytes in
            bytes.reduce(UInt64(14_695_981_039_346_656_037)) { hash, byte in
                (hash ^ UInt64(byte)) &* 1_099_511_628_211
            }
        }
        return Int(hash % UInt64(plates.count))
    }

    static func nextRecipeID(existingUnphotographedIDs: [UUID], mostRecentID: UUID?) -> UUID {
        guard plates.count > 1 else { return UUID() }

        var counts = Array(repeating: 0, count: plates.count)
        for id in existingUnphotographedIDs {
            counts[plateIndex(for: id)] += 1
        }
        guard let minCount = counts.min() else { return UUID() }
        var candidates = counts.indices.filter { counts[$0] == minCount }
        if candidates.count > 1, let mostRecentID {
            let mostRecentIndex = plateIndex(for: mostRecentID)
            candidates.removeAll { $0 == mostRecentIndex }
        }

        guard let targetIndex = candidates.randomElement() else { return UUID() }
        for _ in 0..<256 {
            let id = UUID()
            if plateIndex(for: id) == targetIndex { return id }
        }
        return UUID()
    }

    static func assetName(for recipeID: UUID) -> String {
        plate(for: recipeID).compositeAssetName
    }
}
