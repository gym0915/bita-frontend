import SwiftUI

/// 将计时控件作为正文的最后一个片段排版；空间不足时从正文左侧另起一行。
struct CookingTimerFlowLayout: Layout {
    let controlSpacing: CGFloat
    let lineSpacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let lines = makeLines(sizes: sizes, maximumWidth: proposal.width ?? .infinity)
        let width = lines.map { lineWidth($0, sizes: sizes) }.max() ?? 0
        let height = lines.enumerated().reduce(CGFloat.zero) { result, item in
            result + lineHeight(item.element, sizes: sizes) + (item.offset == 0 ? 0 : lineSpacing)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let lines = makeLines(sizes: sizes, maximumWidth: bounds.width)
        var y = bounds.minY

        for line in lines {
            let height = lineHeight(line, sizes: sizes)
            var x = bounds.minX
            for (offset, index) in line.enumerated() {
                if offset > 0 { x += spacing(before: index, count: sizes.count) }
                let size = sizes[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width
            }
            y += height + lineSpacing
        }
    }

    static func tokens(for text: String) -> [String] {
        var result: [String] = []
        var word = ""
        var openingPunctuation = ""

        func flushWord() {
            guard !word.isEmpty else { return }
            result.append(openingPunctuation + word)
            openingPunctuation = ""
            word = ""
        }

        for character in text {
            if character == "\n" {
                flushWord()
                continue
            }
            if isWordCharacter(character) {
                word.append(character)
            } else if character.isWhitespace {
                flushWord()
                if result.isEmpty {
                    openingPunctuation.append(character)
                } else {
                    result[result.count - 1].append(character)
                }
            } else if openingCharacters.contains(character) {
                flushWord()
                openingPunctuation.append(character)
            } else if closingCharacters.contains(character) {
                flushWord()
                if result.isEmpty {
                    result.append(openingPunctuation + String(character))
                    openingPunctuation = ""
                } else {
                    result[result.count - 1].append(contentsOf: openingPunctuation + String(character))
                    openingPunctuation = ""
                }
            } else {
                flushWord()
                result.append(openingPunctuation + String(character))
                openingPunctuation = ""
            }
        }
        flushWord()
        if !openingPunctuation.isEmpty { result.append(openingPunctuation) }
        return result
    }

    private func makeLines(sizes: [CGSize], maximumWidth: CGFloat) -> [[Int]] {
        guard !sizes.isEmpty else { return [] }
        var lines: [[Int]] = [[]]
        var currentWidth: CGFloat = 0

        for index in sizes.indices {
            let spacing = lines[lines.count - 1].isEmpty ? 0 : spacing(before: index, count: sizes.count)
            let requiredWidth = spacing + sizes[index].width
            if currentWidth > 0, currentWidth + requiredWidth > maximumWidth {
                lines.append([index])
                currentWidth = sizes[index].width
            } else {
                lines[lines.count - 1].append(index)
                currentWidth += requiredWidth
            }
        }
        return lines
    }

    private func lineWidth(_ line: [Int], sizes: [CGSize]) -> CGFloat {
        line.enumerated().reduce(CGFloat.zero) { result, item in
            result + (item.offset == 0 ? 0 : spacing(before: item.element, count: sizes.count))
                + sizes[item.element].width
        }
    }

    private func lineHeight(_ line: [Int], sizes: [CGSize]) -> CGFloat {
        line.map { sizes[$0].height }.max() ?? 0
    }

    private func spacing(before index: Int, count: Int) -> CGFloat {
        index == count - 1 ? controlSpacing : 0
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            scalar.value < 128 && (CharacterSet.alphanumerics.contains(scalar) || "'-_".unicodeScalars.contains(scalar))
        }
    }

    private static let openingCharacters = Set<Character>("（【《“‘([{<")
    private static let closingCharacters = Set<Character>("，。！？；：、）】》”’)]}>.,!?;:")
}
