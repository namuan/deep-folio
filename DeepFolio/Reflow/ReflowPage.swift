import Foundation

struct SourceLine: Codable, Equatable, Sendable {
    let page: Int
    let range: NSRange
    let bounds: CGRect
    let font: String?
    let size: CGFloat
    let text: String
}

struct ReflowBlock: Codable, Equatable, Sendable {
    enum Role: String, Codable {
        case heading, paragraph, listItem, figure
    }

    let role: Role
    var lines: [SourceLine]

    private static let compounds: Set<String> = [
        "well", "long", "short", "high", "low", "self", "non", "full", "part", "half", "state", "real", "world",
        "time", "first", "second", "third", "ever", "cross", "double", "single", "open", "multi", "pre", "post",
        "anti", "follow", "mother", "father", "sister", "brother", "twenty", "thirty", "forty", "fifty"
    ]

    var text: String { joined.text }

    var joined: (text: String, starts: [Int]) {
        var result = ""
        var starts: [Int] = []
        for line in lines {
            let next = line.text
            if result.last == "\u{00AD}" {
                result.removeLast()
            } else if result.last == "-", next.first?.isLowercase == true {
                let left = result.dropLast().reversed().prefix(while: \.isLetter).reversed()
                if left.count >= 3 && !Self.compounds.contains(String(left).lowercased()) && !left.allSatisfy(\.isUppercase) {
                    result.removeLast()
                }
            } else if !result.isEmpty {
                result.append(" ")
            }
            starts.append(result.utf16.count)
            result += next
        }
        return (result, starts)
    }
}

struct ReflowPage: Codable, Equatable, Sendable {
    enum Fallback: String, Codable {
        case noText = "No selectable text"
        case protected = "Protected PDF"
        case complex = "Complex layout"
        case unreliable = "Uncertain text order"
        case unavailable = "Reflow unavailable"
    }

    let index: Int
    let bounds: CGRect
    var blocks: [ReflowBlock] = []
    var excluded: [SourceLine] = []
    var fallback: Fallback?
    var continuesPrevious = false

    func joins(_ next: ReflowPage) -> Bool {
        guard next.index == index + 1, next.blocks.count > 1,
              let end = blocks.last, let start = next.blocks.first,
              end.role == .paragraph, start.role == .paragraph,
              let tail = end.lines.last, let head = start.lines.first,
              tail.bounds.midY < bounds.minY + bounds.height * 0.25,
              head.bounds.midY > next.bounds.minY + next.bounds.height * 0.75,
              tail.font == head.font, abs(tail.size - head.size) < tail.size * 0.12,
              abs((tail.bounds.minX - bounds.minX) - (head.bounds.minX - next.bounds.minX)) < tail.size * 1.5,
              let last = tail.text.last, last.isLetter || [",", "-", "\u{00AD}"].contains(last),
              head.text.first?.isLowercase == true else { return false }
        return true
    }
}
