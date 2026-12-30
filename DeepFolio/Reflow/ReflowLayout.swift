import Foundation

enum ReflowLayout {
    static func build(_ page: ReflowExtraction, neighbors: [ReflowExtraction]) -> ReflowPage {
        var result = ReflowPage(index: page.index, bounds: page.bounds, fallback: page.fallback)
        guard page.fallback == nil else { return result }
        let center = page.bounds.insetBy(dx: 0, dy: page.bounds.height * 0.09)
        let interior = page.lines.filter { center.minY...center.maxY ~= $0.bounds.midY }
        let sizes = (interior.isEmpty ? page.lines : interior).map(\.size).sorted()
        guard !sizes.isEmpty else { result.fallback = .noText; return result }
        let body = sizes[(sizes.count - 1) / 2]
        let opening = page.index == 0 || page.lines.contains {
            $0.size > body * 1.35 && $0.bounds.midY > page.bounds.midY
        }
        var lines: [SourceLine] = []
        for line in page.lines.sorted(by: { $0.bounds.midY > $1.bounds.midY }) {
            if !opening, line.size <= body * 1.05, let key = marginKey(line, in: page.bounds),
               neighbors.filter({ other in
                   other.lines.contains {
                       $0.font == line.font && abs($0.size - line.size) <= 1 && marginKey($0, in: other.bounds) == key
                   }
               }).count >= 2 {
                result.excluded.append(line)
            } else {
                lines.append(line)
            }
        }
        if !page.imageRegions.isEmpty {
            for bullet in lines.filter({ $0.text == "•" }) {
                guard let marker = lines.firstIndex(of: bullet),
                      let index = lines.firstIndex(where: {
                          $0.bounds.minX >= bullet.bounds.maxX - 1 && abs($0.bounds.midY - bullet.bounds.midY) < $0.size * 0.6
                      }) else { continue }
                let item = lines[index]
                lines[index] = SourceLine(page: item.page, range: NSUnionRange(bullet.range, item.range),
                                          bounds: item.bounds.union(bullet.bounds), font: item.font, size: item.size,
                                          text: "• " + item.text)
                lines.remove(at: marker)
            }
            for region in page.imageRegions {
                let above = lines.prefix { $0.bounds.minY >= region.maxY }
                guard let groups = readingOrder(Array(above), bounds: page.bounds) else {
                    return ReflowPage(index: page.index, bounds: page.bounds, fallback: .complex)
                }
                result.blocks += groups.flatMap { paragraphs($0, body: body) }
                lines.removeFirst(above.count)
                let figure = SourceLine(page: page.index, range: NSRange(location: 0, length: 0), bounds: region,
                                        font: nil, size: 0, text: "Source figure")
                result.blocks.append(ReflowBlock(role: .figure, lines: [figure]))
            }
            guard let groups = readingOrder(lines, bounds: page.bounds) else {
                return ReflowPage(index: page.index, bounds: page.bounds, fallback: .complex)
            }
            result.blocks += groups.flatMap { paragraphs($0, body: body) }
            return result
        }
        guard !lines.isEmpty, let groups = readingOrder(lines, bounds: page.bounds) else {
            result.fallback = .unreliable
            return result
        }
        result.blocks = groups.flatMap { paragraphs($0, body: body) }
        return result
    }

    private static func marginKey(_ line: SourceLine, in page: CGRect) -> String? {
        let position = (line.bounds.midY - page.minY) / page.height
        guard position < 0.09 || position > 0.91, line.text.count <= 80 else { return nil }
        let text = line.text.lowercased()
        guard text.range(of: #"^(chapter|part|section|book)\b"#, options: .regularExpression) == nil else { return nil }
        let normalized = text.replacingOccurrences(of: #"^\d+$|^page \d+(?: of \d+)?$"#, with: "#", options: .regularExpression)
        return (position < 0.09 ? "bottom:" : "top:") + normalized
    }

    private static func readingOrder(_ lines: [SourceLine], bounds: CGRect) -> [[SourceLine]]? {
        var rows: [[SourceLine]] = []
        for line in lines {
            if let last = rows.last?.first, abs(last.bounds.midY - line.bounds.midY) < min(last.size, line.size) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        let pairs = rows.indices.filter { rows[$0].count > 1 }
        guard let first = pairs.first, let last = pairs.last else {
            let disjoint = zip(lines, lines.dropFirst()).filter { a, b in
                let close = a.bounds.midY - b.bounds.midY < max(a.size, b.size) * 1.6
                return close && (a.bounds.maxX < b.bounds.minX || b.bounds.maxX < a.bounds.minX)
            }
            return disjoint.count >= 2 ? nil : [lines]
        }
        guard pairs.count >= 2, pairs.allSatisfy({ rows[$0].count == 2 }) else { return nil }
        var leftEdge = bounds.minX
        var rightEdge = bounds.maxX
        for i in pairs {
            let pair = rows[i].sorted { $0.bounds.minX < $1.bounds.minX }
            leftEdge = max(leftEdge, pair[0].bounds.maxX)
            rightEdge = min(rightEdge, pair[1].bounds.minX)
        }
        let split = (leftEdge + rightEdge) / 2
        guard rightEdge - leftEdge > bounds.width * 0.025, abs(split - bounds.midX) < bounds.width * 0.17 else { return nil }
        var left: [SourceLine] = []
        var right: [SourceLine] = []
        var before: [SourceLine] = []
        var after: [SourceLine] = []
        for (i, row) in rows.enumerated() {
            for line in row {
                let spanning = line.bounds.maxX > split && line.bounds.minX < split
                let above = line.bounds.midY - rows[first][0].bounds.midY > line.size * 2
                let below = rows[last][0].bounds.midY - line.bounds.midY > line.size * 3
                if i < first && (above || spanning) {
                    before.append(line)
                } else if i > last && (below || spanning) {
                    after.append(line)
                } else if line.bounds.maxX <= split {
                    left.append(line)
                } else if line.bounds.minX >= split {
                    right.append(line)
                } else {
                    return nil
                }
            }
        }
        guard left.count > 1, right.count > 1, left.contains(where: { $0.text.count >= 12 }),
              right.contains(where: { $0.text.count >= 12 }) else { return nil }
        return [before, left, right, after]
    }

    private static func paragraphs(_ lines: [SourceLine], body: CGFloat) -> [ReflowBlock] {
        var blocks: [ReflowBlock] = []
        let margin = lines.map(\.bounds.minX).min() ?? 0
        let right = lines.map(\.bounds.maxX).max() ?? 0
        for line in lines {
            let role: ReflowBlock.Role
            if line.size >= body * 1.22 {
                role = .heading
            } else if line.text.range(of: #"^(?:[•◦▪‣–-]|\d{1,3}[.)])\s+"#, options: .regularExpression) != nil {
                role = .listItem
            } else {
                role = .paragraph
            }
            if let block = blocks.last, let previous = block.lines.last,
               role == .paragraph, block.role != .heading,
               abs(previous.size - line.size) < 0.15 * line.size,
               previous.bounds.midY - line.bounds.midY < 1.9 * line.size,
               line.bounds.minX - margin < 0.8 * line.size || block.role == .listItem || line.bounds.minX <= previous.bounds.minX,
               right - previous.bounds.maxX < 2.5 * line.size || previous.text.last == "-" || previous.text.last == "\u{00AD}" || previous.text.last?.isPunctuation == false {
                blocks[blocks.count - 1].lines.append(line)
            } else {
                blocks.append(ReflowBlock(role: role, lines: [line]))
            }
        }
        return blocks
    }
}
