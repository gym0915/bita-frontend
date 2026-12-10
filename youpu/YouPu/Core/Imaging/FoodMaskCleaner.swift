import Foundation

/// 只处理灰度蒙版，不依赖模型、页面或图片存储；所有距离均使用蒙版像素坐标。
enum FoodMaskCleaner {
    enum Strategy: Sendable {
        case legacy
        case adaptive
        case adaptiveWithShape
    }

    struct Configuration: Sendable {
        // 保持旧调用行为；应用接入点显式选择新策略。
        var strategy: Strategy = .legacy
        var threshold: UInt8 = 128
        var maximumForegroundAreaRatio = 0.001
        var maximumCanvasAreaRatio = 0.0003
        var protectionDistanceRatio = 0.025
        var slenderAspectRatio = 4.0
        var slenderLengthRatio = 0.01
    }

    struct Result: Sendable {
        let alpha: Data
        let removedComponents: Int
        let removedPixels: Int
    }

    private struct Region {
        var area = 0
        var minX: Int
        var minY: Int
        var maxX = 0
        var maxY = 0
    }

    /// 有删除时返回二值蒙版；没有确定的杂点时逐字节保留输入。
    static func clean(alpha: Data, width: Int, height: Int,
                      configuration: Configuration = Configuration()) throws -> Result {
        let unchanged = Result(alpha: alpha, removedComponents: 0, removedPixels: 0)
        guard width > 0, height > 0, width <= Int.max / height,
              alpha.count == width * height else { return unchanged }
        try Task.checkCancellation()
        let pixels = [UInt8](alpha)
        var labels = [Int32](repeating: 0, count: pixels.count)
        var regions: [Region] = []
        var queue: [Int] = []
        var foreground = 0
        for start in pixels.indices {
            if start % width == 0 { try Task.checkCancellation() }
            guard pixels[start] >= configuration.threshold, labels[start] == 0 else { continue }
            let label = Int32(regions.count + 1)
            var region = Region(minX: width, minY: height)
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            labels[start] = label
            var cursor = 0
            while cursor < queue.count {
                if cursor % 4096 == 0 { try Task.checkCancellation() }
                let index = queue[cursor]
                cursor += 1
                let x = index % width, y = index / width
                region.area += 1
                region.minX = min(region.minX, x); region.maxX = max(region.maxX, x)
                region.minY = min(region.minY, y); region.maxY = max(region.maxY, y)
                for ny in max(0, y - 1)...min(height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        let neighbor = ny * width + nx
                        if labels[neighbor] == 0 && pixels[neighbor] >= configuration.threshold {
                            labels[neighbor] = label
                            queue.append(neighbor)
                        }
                    }
                }
            }
            foreground += region.area
            regions.append(region)
        }
        guard regions.count > 1 else { return unchanged }
        if configuration.strategy != .legacy {
            return try cleanDetachedRegions(pixels: pixels, labels: labels, regions: regions,
                                            foreground: foreground, width: width, height: height,
                                            inspectShape: configuration.strategy == .adaptiveWithShape)
        }
        let maximumArea = min(Double(foreground) * configuration.maximumForegroundAreaRatio,
                              Double(pixels.count) * configuration.maximumCanvasAreaRatio)
        let candidates = regions.map { region in
            let w = region.maxX - region.minX + 1, h = region.maxY - region.minY + 1
            let slender = Double(max(w, h)) / Double(min(w, h)) >= configuration.slenderAspectRatio
                && Double(max(w, h)) >= Double(min(width, height)) * configuration.slenderLengthRatio
            return Double(region.area) <= maximumArea && !slender
        }
        guard candidates.contains(true) else { return unchanged }
        // 多块较大食物共同提供保护区；小碎片不能互相充当主体，避免噪声链保活。
        let anchors = regions.indices.filter { Double(regions[$0].area) > maximumArea }
        guard !anchors.isEmpty else { return unchanged }
        let minX = anchors.map { regions[$0].minX }.min()!, maxX = anchors.map { regions[$0].maxX }.max()!
        let minY = anchors.map { regions[$0].minY }.min()!, maxY = anchors.map { regions[$0].maxY }.max()!
        let radius = max(1, Int(ceil(hypot(Double(maxX - minX + 1), Double(maxY - minY + 1))
                                    * configuration.protectionDistanceRatio)))
        let anchorSet = Set(anchors.map { Int32($0 + 1) })
        // 两遍棋盘距离变换，计算到真实食物像素的距离；不使用可能包住杂点的外接矩形。
        var distance = labels.map { anchorSet.contains($0) ? 0 : radius + 1 }
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width {
                let i = y * width + x
                if x > 0 { distance[i] = min(distance[i], distance[i - 1] + 1) }
                if y > 0 {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        distance[i] = min(distance[i], distance[(y - 1) * width + nx] + 1)
                    }
                }
            }
        }
        for y in stride(from: height - 1, through: 0, by: -1) {
            try Task.checkCancellation()
            for x in stride(from: width - 1, through: 0, by: -1) {
                let i = y * width + x
                if x + 1 < width { distance[i] = min(distance[i], distance[i + 1] + 1) }
                if y + 1 < height {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        distance[i] = min(distance[i], distance[(y + 1) * width + nx] + 1)
                    }
                }
            }
        }
        var remove = candidates
        for i in labels.indices where labels[i] > 0 && distance[i] <= radius {
            remove[Int(labels[i]) - 1] = false
        }
        let removedCount = remove.filter { $0 }.count
        guard removedCount > 0 else { return unchanged }
        var output = [UInt8](repeating: 0, count: pixels.count)
        var removedPixels = 0
        for i in labels.indices where labels[i] > 0 {
            if remove[Int(labels[i]) - 1] { removedPixels += 1 }
            else { output[i] = 255 }
        }
        try Task.checkCancellation()
        return Result(alpha: Data(output), removedComponents: removedCount, removedPixels: removedPixels)
    }

    /// 只删除独立区域。距离与邻域大小随主体尺寸变化，不按颜色或菜品判断。
    private static func cleanDetachedRegions(
        pixels: [UInt8], labels: [Int32], regions: [Region], foreground: Int,
        width: Int, height: Int, inspectShape: Bool
    ) throws -> Result {
        let unchanged = Result(alpha: Data(pixels), removedComponents: 0, removedPixels: 0)
        guard let largest = regions.map(\.area).max(),
              Double(largest) >= Double(foreground) * 0.1 else { return unchanged }

        // 保留多块主体；没有明显主体的散粒菜品不进入清理。
        let anchorArea = max(Double(largest) * 0.03, Double(foreground) * 0.005)
        let anchors = regions.indices.filter { Double(regions[$0].area) >= anchorArea }
        let anchorLabels = Set(anchors.map { Int32($0 + 1) })
        let subjectArea = anchors.reduce(0) { $0 + regions[$1].area }
        let minX = anchors.map { regions[$0].minX }.min()!
        let maxX = anchors.map { regions[$0].maxX }.max()!
        let minY = anchors.map { regions[$0].minY }.min()!
        let maxY = anchors.map { regions[$0].maxY }.max()!
        let span = hypot(Double(maxX - minX + 1), Double(maxY - minY + 1))
        let nearRadius = max(1, Int(ceil(span * 0.006)))
        let farRadius = max(nearRadius + 1, Int(ceil(span * 0.02)))
        let remoteRadius = max(farRadius + 1, Int(ceil(span * 0.05)))
        let densityRadius = max(1, Int(ceil(sqrt(Double(subjectArea)) * 0.015)))

        // 截断棋盘距离，只计算到可靠主体的距离，杂点不能互相提供距离保护。
        var distance = labels.map { anchorLabels.contains($0) ? 0 : remoteRadius + 1 }
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width {
                let i = y * width + x
                if x > 0 { distance[i] = min(distance[i], distance[i - 1] + 1) }
                if y > 0 {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        distance[i] = min(distance[i], distance[(y - 1) * width + nx] + 1)
                    }
                }
            }
        }
        for y in stride(from: height - 1, through: 0, by: -1) {
            try Task.checkCancellation()
            for x in stride(from: width - 1, through: 0, by: -1) {
                let i = y * width + x
                if x + 1 < width { distance[i] = min(distance[i], distance[i + 1] + 1) }
                if y + 1 < height {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        distance[i] = min(distance[i], distance[(y + 1) * width + nx] + 1)
                    }
                }
            }
        }

        // 积分图计算局部密度，避免把弯曲食材的外接矩形空白误判为稀疏。
        let rowStride = width + 1
        var integral = [Int](repeating: 0, count: rowStride * (height + 1))
        for y in 0..<height {
            try Task.checkCancellation()
            var rowSum = 0
            for x in 0..<width {
                if labels[y * width + x] > 0 { rowSum += 1 }
                integral[(y + 1) * rowStride + x + 1] = integral[y * rowStride + x + 1] + rowSum
            }
        }
        var nearest = [Int](repeating: remoteRadius + 1, count: regions.count)
        var farPixels = [Int](repeating: 0, count: regions.count)
        var densitySum = [Double](repeating: 0, count: regions.count)
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width {
                let i = y * width + x
                let label = labels[i]
                guard label > 0, !anchorLabels.contains(label) else { continue }
                let region = Int(label) - 1
                nearest[region] = min(nearest[region], distance[i])
                if distance[i] > farRadius { farPixels[region] += 1 }
                let x0 = max(0, x - densityRadius), x1 = min(width, x + densityRadius + 1)
                let y0 = max(0, y - densityRadius), y1 = min(height, y + densityRadius + 1)
                let count = integral[y1 * rowStride + x1] - integral[y0 * rowStride + x1]
                    - integral[y1 * rowStride + x0] + integral[y0 * rowStride + x0]
                densitySum[region] += Double(count) / Double((x1 - x0) * (y1 - y0))
            }
        }
        var remove = [Bool](repeating: false, count: regions.count)
        for index in regions.indices where !anchorLabels.contains(Int32(index + 1)) {
            let area = Double(regions[index].area)
            let relativeArea = area / Double(subjectArea)
            let farFraction = Double(farPixels[index]) / area
            let density = densitySum[index] / area
            let tinyDetached = relativeArea <= 0.001 && nearest[index] > nearRadius
            let smallRemote = relativeArea <= 0.01 && nearest[index] > remoteRadius
            let sparseDetached = relativeArea <= 0.03 && nearest[index] > nearRadius
                && farFraction >= 0.8 && density < 0.35
            remove[index] = tinyDetached || smallRemote || sparseDetached
            // 新规则只检查小型独立区域，不放宽主体筛选或切断连接。
            if inspectShape, !remove[index], relativeArea <= 0.01, area >= 16, density < 0.35 {
                remove[index] = try isBrokenRegion(regions[index], label: Int32(index + 1),
                                                   labels: labels, width: width, height: height)
            }
        }
        let removedPixels = regions.indices.reduce(0) { $0 + (remove[$1] ? regions[$1].area : 0) }
        // 删除量异常时保留原图，避免分散摆盘被大面积清除。
        guard removedPixels > 0, Double(removedPixels) <= Double(foreground) * 0.05 else {
            return unchanged
        }
        var output = [UInt8](repeating: 0, count: pixels.count)
        for i in labels.indices {
            if i % width == 0 { try Task.checkCancellation() }
            if labels[i] > 0, !remove[Int(labels[i]) - 1] { output[i] = 255 }
        }
        return Result(alpha: Data(output), removedComponents: remove.filter { $0 }.count,
                      removedPixels: removedPixels)
    }

    /// 多个孔洞或双方向凹缺，必须同时伴随复杂轮廓。单个环形孔洞受到保护。
    private static func isBrokenRegion(_ region: Region, label: Int32,
                                       labels: [Int32], width: Int, height: Int) throws -> Bool {
        guard region.minX > 0, region.minY > 0,
              region.maxX < width - 1, region.maxY < height - 1 else { return false }
        let w = region.maxX - region.minX + 3
        let h = region.maxY - region.minY + 3
        var occupied = [Bool](repeating: false, count: w * h)
        var rowMin = [Int](repeating: w, count: h)
        var rowMax = [Int](repeating: -1, count: h)
        var colMin = [Int](repeating: h, count: w)
        var colMax = [Int](repeating: -1, count: w)
        var perimeter = 0
        for y in region.minY...region.maxY {
            try Task.checkCancellation()
            for x in region.minX...region.maxX where labels[y * width + x] == label {
                let lx = x - region.minX + 1, ly = y - region.minY + 1
                occupied[ly * w + lx] = true
                rowMin[ly] = min(rowMin[ly], lx); rowMax[ly] = max(rowMax[ly], lx)
                colMin[lx] = min(colMin[lx], ly); colMax[lx] = max(colMax[lx], ly)
                for neighbor in [y * width + x - 1, y * width + x + 1,
                                 (y - 1) * width + x, (y + 1) * width + x] {
                    if labels[neighbor] != label { perimeter += 1 }
                }
            }
        }
        let area = Double(region.area)
        guard Double(perimeter) / (4 * sqrt(area)) >= 3 else { return false }

        // 前景采用 8 邻域；背景采用 4 邻域，避免斜角连接同时被判为孔洞出口。
        var visited = occupied
        var queue = [Int]()
        var holePixels = 0
        var meaningfulHoles = 0
        let minimumHoleArea = max(2, Int(ceil(area * 0.01)))
        for start in occupied.indices where !visited[start] {
            if start % w == 0 { try Task.checkCancellation() }
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            visited[start] = true
            var cursor = 0
            var exterior = false
            while cursor < queue.count {
                if cursor % 4096 == 0 { try Task.checkCancellation() }
                let i = queue[cursor]
                cursor += 1
                let x = i % w, y = i / w
                if x == 0 || y == 0 || x == w - 1 || y == h - 1 { exterior = true }
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                    guard nx >= 0, nx < w, ny >= 0, ny < h else { continue }
                    let next = ny * w + nx
                    if !visited[next] { visited[next] = true; queue.append(next) }
                }
            }
            if !exterior {
                holePixels += queue.count
                if queue.count >= minimumHoleArea { meaningfulHoles += 1 }
            }
        }
        var rowSpan = 0, colSpan = 0
        for y in 0..<h where rowMax[y] >= rowMin[y] { rowSpan += rowMax[y] - rowMin[y] + 1 }
        for x in 0..<w where colMax[x] >= colMin[x] { colSpan += colMax[x] - colMin[x] + 1 }
        let rowNotches = Double(rowSpan - region.area - holePixels) / area
        let colNotches = Double(colSpan - region.area - holePixels) / area
        let porous = meaningfulHoles >= 3 && Double(holePixels) / area >= 0.15
        let ragged = holePixels == 0 && rowNotches >= 0.5 && colNotches >= 0.5
        return porous || ragged
    }

}
