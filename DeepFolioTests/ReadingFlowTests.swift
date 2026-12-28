import PDFKit
import XCTest
@testable import DeepFolio

@MainActor
final class ReadingFlowTests: XCTestCase {
    func testChapterMapProgressTitlesAndRemainingPages() {
        let map = ChapterMap(chapters: [
            Chapter(title: "One", page: 0),
            Chapter(title: "Two", page: 5),
            Chapter(title: "Three", page: 10)
        ], pageCount: 12)
        XCTAssertEqual(map.starts, [0, 5, 10])
        XCTAssertEqual(map.chapter(containing: 0), 0)
        XCTAssertEqual(map.chapter(containing: 4), 0)
        XCTAssertEqual(map.chapter(containing: 5), 1)
        XCTAssertEqual(map.chapter(containing: 11), 2)
        XCTAssertEqual(map.title(page: 7), "Two")
        XCTAssertEqual(map.progress(page: 0), 0.2, accuracy: 0.001)
        XCTAssertEqual(map.progress(page: 4), 1.0, accuracy: 0.001)
        XCTAssertEqual(map.progress(page: 7), 0.6, accuracy: 0.001)
        XCTAssertEqual(map.progress(page: 11), 1.0, accuracy: 0.001)
        XCTAssertEqual(map.remainingPages(from: 7), 3)
        let fallback = ChapterMap(pageCount: 3)
        XCTAssertEqual(fallback.starts, [0])
        XCTAssertEqual(fallback.progress(page: 2), 1.0, accuracy: 0.001)
        XCTAssertTrue(ChapterMap(pageCount: 0).isEmpty)
    }

    func testReadingStatsNeedEnoughHistoryForEstimate() {
        var stats = ReadingStats()
        XCTAssertNil(stats.secondsPerPage)
        XCTAssertNil(stats.estimatedTime(remainingPages: 3))
        stats.record(seconds: 60, pages: 1)
        XCTAssertNil(stats.secondsPerPage)
        stats.record(seconds: 60, pages: 1)
        XCTAssertEqual(stats.secondsPerPage ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(stats.estimatedTime(remainingPages: 3) ?? 0, 180, accuracy: 0.001)
        XCTAssertEqual(stats.estimateText(remainingPages: 3), "≈ 3 min left")
        XCTAssertNil(stats.estimateText(remainingPages: 0))
        stats.record(seconds: -10, pages: 5)
        XCTAssertEqual(stats.pages, 2)
        var short = ReadingStats(seconds: 20, pages: 2)
        XCTAssertEqual(short.estimateText(remainingPages: 1), "< 1 min left")
        short.record(seconds: .nan, pages: 1)
        XCTAssertEqual(short.seconds, 20, accuracy: 0.001)
    }

    func testPreferencesIgnoreRemovedKeysInSavedPayload() throws {
        let old = #"{"typography":{"points":22,"spacing":1.5,"margin":20},"theme":"dark","scrolling":true,"returnSweep":true}"#
        let preferences = try JSONDecoder().decode(ReaderPreferences.self, from: Data(old.utf8))
        XCTAssertEqual(preferences.typography.points, 22)
        XCTAssertEqual(preferences.theme, .dark)
        XCTAssertTrue(preferences.scrolling)
        XCTAssertFalse(preferences.autoAppearance)
        XCTAssertTrue(preferences.contextTint)
        XCTAssertFalse(preferences.edgeBrightness)
        XCTAssertEqual(preferences.focusPosition, 0.4, accuracy: 0.001)
        XCTAssertEqual(preferences.focusBoldness, 1, accuracy: 0.001)
        XCTAssertEqual(preferences.focusBackgroundOpacity, 0.14, accuracy: 0.001)
        XCTAssertEqual(preferences.focusFontScale, 1.05, accuracy: 0.001)
        let encoded = try JSONEncoder().encode(preferences)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(payload["returnSweep"])
        let roundTrip = try JSONDecoder().decode(ReaderPreferences.self, from: encoded)
        XCTAssertEqual(roundTrip, preferences)
    }

    func testFocusSettingsPersistAndRoundTrip() throws {
        var preferences = ReaderPreferences()
        preferences.focusPosition = 0.35
        preferences.focusBoldness = 1.6
        preferences.focusBackgroundOpacity = 0.22
        preferences.focusFontScale = 1.18

        let encoded = try JSONEncoder().encode(preferences)
        let decoded = try JSONDecoder().decode(ReaderPreferences.self, from: encoded)

        XCTAssertEqual(decoded, preferences)
        XCTAssertEqual(ReaderPreferences(focusFontScale: 2).focusFontScale, 1.35, accuracy: 0.001)
    }

    func testWordLookupHandlesPunctuationAccentsAndUnavailableTerms() {
        let text = "The café’s light, and 日本語 words."
        func word(containing needle: String) -> String? {
            let range = (text as NSString).range(of: needle)
            return WordLookup.word(in: text, at: range.location)
        }
        XCTAssertEqual(word(containing: "café"), "café’s")
        XCTAssertEqual(word(containing: "light"), "light")
        XCTAssertEqual(word(containing: "日本語"), "日本語")
        XCTAssertEqual(word(containing: ","), "light")
        XCTAssertNil(WordLookup.word(in: ", word", at: 0))
        XCTAssertNil(WordLookup.word(in: "👨‍👧 word", at: 0))
        XCTAssertNil(WordLookup.word(in: "word", at: 99))
        let long = String(repeating: "a", count: 41)
        XCTAssertNil(WordLookup.word(in: long, at: 2))
    }

    func testFootnoteScannerFindsCommonMarkersOnly() {
        func line(_ text: String) -> SourceLine {
            SourceLine(page: 0, range: NSRange(location: 0, length: text.utf16.count),
                        bounds: CGRect(x: 0, y: 0, width: 200, height: 20), font: nil, size: 12, text: text)
        }
        let page = ReflowPage(index: 0, bounds: CGRect(x: 0, y: 0, width: 400, height: 600), blocks: [
            ReflowBlock(role: .heading, lines: [line("[1] Not a note")]),
            ReflowBlock(role: .paragraph, lines: [line("[1] First note")]),
            ReflowBlock(role: .paragraph, lines: [line("² Second note")]),
            ReflowBlock(role: .paragraph, lines: [line("* Third note")]),
            ReflowBlock(role: .paragraph, lines: [line("Normal paragraph.")]),
            ReflowBlock(role: .paragraph, lines: [line("[x] Not numeric")])
        ])
        XCTAssertEqual(FootnoteScanner.notes(in: page), [
            ReaderNote(marker: "[1]", text: "First note"),
            ReaderNote(marker: "²", text: "Second note"),
            ReaderNote(marker: "*", text: "Third note")
        ])
    }

    func testBrightnessIsBoundedAndRestoresOnlyWhenUntouched() {
        XCTAssertEqual(BrightnessControl.clamp(-1), BrightnessControl.range.lowerBound)
        XCTAssertEqual(BrightnessControl.clamp(2), 1)
        XCTAssertEqual(BrightnessControl.adjusted(from: 0.5, drag: -100, height: 1000), 0.57, accuracy: 0.0001)
        XCTAssertEqual(BrightnessControl.adjusted(from: 0.5, drag: 1000, height: 100), 0.05, accuracy: 0.0001)
        XCTAssertEqual(BrightnessControl.adjusted(from: 0.9, drag: -1000, height: 100), 1, accuracy: 0.0001)
        XCTAssertTrue(BrightnessControl.shouldRestore(current: 0.57, applied: 0.57))
        XCTAssertTrue(BrightnessControl.shouldRestore(current: 0.571, applied: 0.57))
        XCTAssertFalse(BrightnessControl.shouldRestore(current: 0.58, applied: 0.57))
        XCTAssertFalse(BrightnessControl.shouldRestore(current: 0.80, applied: 0.57))
    }

    func testPageLayoutResolvesTappedWord() throws {
        let text = String(repeating: "A long walk through the hills. ", count: 12)
        let line = SourceLine(page: 0, range: NSRange(location: 0, length: text.utf16.count),
                               bounds: CGRect(x: 20, y: 500, width: 300, height: 28), font: nil, size: 16, text: text)
        let page = ReflowPage(index: 0, bounds: CGRect(x: 0, y: 0, width: 400, height: 600),
                               blocks: [ReflowBlock(role: .paragraph, lines: [line])])
        let layout = BookLayout(page: page, size: CGSize(width: 300, height: 400), typography: Typography())
        let first = try XCTUnwrap(layout.lines.first)
        let point = CGPoint(x: first.indent + 2, y: (first.bottom - first.top) / 2)
        XCTAssertEqual(layout.word(at: point, sheet: 0), "A")
        let later = try XCTUnwrap(layout.lines.dropFirst().first { $0.offset > 0 })
        let expected = later.text.split(separator: " ").first.map(String.init)
        let laterPoint = CGPoint(x: later.indent + 2, y: (later.top + later.bottom) / 2)
        XCTAssertEqual(layout.word(at: laterPoint, sheet: 0), expected)
    }

    func testReadingStatsPersistAndCascadeWithBookRemoval() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let source = root.appending(path: "sample.pdf")
        try SampleBook.make().write(to: source)
        let book = try await store.importPDF(source)
        XCTAssertEqual(try store.readingStats(for: book.id), ReadingStats())
        try store.addReading(seconds: 60, pages: 2, for: book.id)
        try store.addReading(seconds: 30, pages: 1, for: book.id)
        try store.addReading(seconds: -4, pages: 9, for: book.id)
        let saved = try store.readingStats(for: book.id)
        XCTAssertEqual(saved.seconds, 90, accuracy: 0.001)
        XCTAssertEqual(saved.pages, 3)
        XCTAssertEqual(try LibraryStore(root: root).readingStats(for: book.id), saved)
        try await store.remove(book)
        XCTAssertEqual(try store.readingStats(for: book.id), ReadingStats())
    }

    func testOutlineBecomesChapters() throws {
        let source = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        let root = PDFOutline()
        let first = PDFOutline()
        first.label = "Opening"
        first.destination = PDFDestination(page: try XCTUnwrap(source.page(at: 0)), at: CGPoint(x: 0, y: 580))
        let second = PDFOutline()
        second.label = "The ridge"
        second.destination = PDFDestination(page: try XCTUnwrap(source.page(at: 1)), at: CGPoint(x: 0, y: 580))
        root.insertChild(first, at: 0)
        root.insertChild(second, at: 1)
        source.outlineRoot = root
        let chapters = OpenDocument.chapters(in: source)
        XCTAssertEqual(chapters, [Chapter(title: "Opening", page: 0),
                                   Chapter(title: "The ridge", page: 1)])
        let map = ChapterMap(chapters: chapters, pageCount: source.pageCount)
        XCTAssertEqual(map.title(page: 2), "The ridge")
    }
}
