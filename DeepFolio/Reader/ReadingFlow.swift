import CoreGraphics
import Foundation

struct Chapter: Identifiable, Equatable, Sendable {
    let title: String
    let page: Int
    var id: Int { page }
}

struct ChapterMap: Equatable, Sendable {
    let pageCount: Int
    let starts: [Int]
    let titles: [String]

    init(chapters: [Chapter], pageCount: Int) {
        self.pageCount = max(0, pageCount)
        var pages: [Int: String] = [:]
        for chapter in chapters where (0..<self.pageCount).contains(chapter.page) {
            if pages[chapter.page] == nil { pages[chapter.page] = chapter.title }
        }
        var sorted = pages.keys.sorted()
        if self.pageCount > 0 && !sorted.contains(0) {
            sorted.insert(0, at: 0)
            pages[0] = "Chapter 1"
        }
        if !pages.values.contains(where: { !$0.isEmpty }) && !sorted.isEmpty {
            for (number, page) in sorted.enumerated() { pages[page] = "Chapter \(number + 1)" }
        }
        starts = self.pageCount > 0 ? sorted : []
        titles = starts.map { pages[$0] ?? "Chapter" }
    }

    init(pageCount: Int) {
        self.init(chapters: [], pageCount: pageCount)
    }

    var isEmpty: Bool { starts.isEmpty }

    func chapter(containing page: Int) -> Int {
        starts.lastIndex(where: { $0 <= page }) ?? 0
    }

    func range(for index: Int) -> ClosedRange<Int> {
        guard !starts.isEmpty else { return 0...0 }
        let safe = min(max(index, 0), starts.count - 1)
        let lower = starts[safe]
        let upper = safe + 1 < starts.count ? starts[safe + 1] - 1 : max(lower, pageCount - 1)
        return lower...upper
    }

    func progress(page: Int) -> Double {
        guard pageCount > 0 else { return 0 }
        let index = chapter(containing: page)
        let range = range(for: index)
        let count = Double(range.upperBound - range.lowerBound + 1)
        return min(1, max(0, Double(page - range.lowerBound + 1) / count))
    }

    func remainingPages(from page: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        let index = chapter(containing: page)
        return range(for: index).upperBound - page + 1
    }

    func title(page: Int) -> String {
        guard !titles.isEmpty else { return "Chapter 1" }
        return titles[min(max(chapter(containing: page), 0), titles.count - 1)]
    }
}

struct ReadingStats: Codable, Equatable, Sendable {
    var seconds: Double
    var pages: Int

    init(seconds: Double = 0, pages: Int = 0) {
        self.seconds = seconds.isFinite ? max(0, seconds) : 0
        self.pages = max(0, pages)
    }

    mutating func record(seconds: Double, pages: Int) {
        guard seconds.isFinite, seconds > 0 else { return }
        self.seconds += seconds
        self.pages += max(0, pages)
    }

    var secondsPerPage: Double? {
        guard pages >= 2, seconds >= 5 else { return nil }
        return seconds / Double(pages)
    }

    func estimatedTime(remainingPages: Int) -> TimeInterval? {
        guard remainingPages > 0, let secondsPerPage else { return nil }
        return secondsPerPage * Double(remainingPages)
    }

    func estimateText(remainingPages: Int) -> String? {
        guard let time = estimatedTime(remainingPages: remainingPages) else { return nil }
        if time < 60 { return "< 1 min left" }
        return "≈ \(Int((time / 60).rounded())) min left"
    }
}

enum WordLookup {
    static func word(in text: String, at offset: Int) -> String? {
        let string = text as NSString
        guard offset >= 0, offset < string.length else { return nil }
        func isLetter(_ value: unichar) -> Bool {
            guard let scalar = UnicodeScalar(value) else { return false }
            return CharacterSet.letters.contains(scalar)
        }
        func isWord(_ value: unichar) -> Bool {
            let character = UnicodeScalar(value)
            if isLetter(value) { return true }
            return character == "'" || character == "’" || character == "-"
        }
        var index = offset
        if !isWord(string.character(at: index)) {
            guard index > 0, isWord(string.character(at: index - 1)) else { return nil }
            index -= 1
        }
        var start = index
        var end = index
        while start > 0 && isWord(string.character(at: start - 1)) { start -= 1 }
        while end < string.length && isWord(string.character(at: end)) { end += 1 }
        let value = string.substring(with: NSRange(location: start, length: end - start))
            .trimmingCharacters(in: CharacterSet(charactersIn: "'’-"))
        guard (1...40).contains(value.count), value.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else {
            return nil
        }
        return value
    }
}

struct ReaderNote: Identifiable, Equatable, Sendable {
    let marker: String
    let text: String
    var id: String { marker + ":" + text }
}

enum FootnoteScanner {
    private static let pattern = #"^(\[\d{1,3}\]|[¹²³⁴⁵⁶⁷⁸⁹⁰]+|[*†‡])\s+"#

    static func notes(in page: ReflowPage) -> [ReaderNote] {
        page.blocks.compactMap { block in
            guard block.role != .heading else { return nil }
            let value = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let range = value.range(of: pattern, options: .regularExpression) else { return nil }
            let marker = String(value[range]).trimmingCharacters(in: .whitespaces)
            let text = String(value[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !marker.isEmpty, !text.isEmpty else { return nil }
            return ReaderNote(marker: marker, text: text)
        }
    }
}

enum BrightnessControl {
    static let range: ClosedRange<CGFloat> = 0.05...1.0

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(range.upperBound, max(range.lowerBound, value))
    }

    static func adjusted(from original: CGFloat, drag: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0, drag.isFinite else { return clamp(original) }
        return clamp(original - drag / height * 0.7)
    }

    static func shouldRestore(current: CGFloat, applied: CGFloat) -> Bool {
        abs(current - applied) < 0.015
    }
}
