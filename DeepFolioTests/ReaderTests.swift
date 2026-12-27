import PDFKit
import XCTest
@testable import DeepFolio

@MainActor
final class ReaderTests: XCTestCase {
    private func chapter() -> ReflowPage {
        let text = String(repeating: "A long walk through the hills. Café, 👨‍👧, 日本語 and naïve words. ", count: 18)
        var page = ReflowPage(index: 1, bounds: CGRect(x: 0, y: 0, width: 400, height: 600))
        for (index, value) in ["Into the hills", text, "An ending.", text].enumerated() {
            let line = SourceLine(page: 1, range: NSRange(location: index * 2000, length: value.utf16.count), bounds: CGRect(x: 30, y: 450 - index * 50, width: 300, height: 30), font: nil, size: 16, text: value)
            page.blocks.append(ReflowBlock(role: index == 0 ? .heading : .paragraph, lines: [line]))
        }
        return page
    }

    func testEveryCharacterAppearsOnceAndTurnsAreReversible() throws {
        let page = chapter()
        for size in [CGSize(width: 330, height: 440), CGSize(width: 610, height: 160), CGSize(width: 241, height: 110)] {
            let layout = BookLayout(page: page, size: size, typography: Typography())
            XCTAssertGreaterThan(layout.sheets.count, 1)
            XCTAssertEqual(layout.sheets.flatMap { Array($0) }, Array(layout.lines.indices))
            for (block, original) in page.blocks.enumerated() {
                let lines = layout.lines.filter { $0.block == block }
                XCTAssertEqual(lines.map(\.text).joined(), original.text)
                XCTAssertEqual(lines.first?.offset, 0)
            }
            for sheet in layout.sheets.indices.reversed() {
                let range = layout.sheets[sheet]
                XCTAssertFalse(range.isEmpty)
                XCTAssertEqual(layout.sheet(containing: layout.anchor(at: range.lowerBound)), sheet)
                let first = layout.lines[range.lowerBound]
                let last = layout.lines[range.upperBound - 1]
                XCTAssertLessThanOrEqual(last.bottom - first.top, size.height + 0.5)
            }
        }
    }

    func testPassageSurvivesFontChangeRotationAndRebuiltBlocks() throws {
        var page = chapter()
        let initial = BookLayout(page: page, size: CGSize(width: 330, height: 480), typography: Typography())
        let anchor = initial.anchor(at: initial.sheets[2].lowerBound)
        XCTAssertGreaterThan(anchor.offset, 0)
        XCTAssertFalse(anchor.context.isEmpty)
        XCTAssertNotNil(anchor.rect)
        var type = Typography()
        type.points = 28
        type.spacing = 1.6
        let changed = BookLayout(page: page, size: CGSize(width: 560, height: 180), typography: type)
        let index = try XCTUnwrap(changed.lineIndex(for: anchor))
        let line = changed.lines[index]
        XCTAssertEqual(line.block, anchor.block)
        XCTAssertTrue((line.offset..<(line.offset + line.text.utf16.count)).contains(anchor.offset))
        XCTAssertTrue(changed.sheets[changed.sheet(containing: anchor)].contains(index))
        page.blocks.removeFirst()
        let rebuilt = BookLayout(page: page, size: CGSize(width: 330, height: 480), typography: type)
        let remapped = try XCTUnwrap(rebuilt.lineIndex(for: anchor))
        XCTAssertEqual(rebuilt.lines[remapped].block, anchor.block - 1)
        page.blocks.removeFirst()
        let missing = BookLayout(page: page, size: CGSize(width: 330, height: 480), typography: type)
        XCTAssertNil(missing.lineIndex(for: anchor))
    }

    func testCrossPageLineHasOriginalSourceAndStableOwner() throws {
        var page = chapter()
        let text = "over the water and out of sight."
        page.blocks[3].lines.append(SourceLine(page: 2, range: NSRange(location: 1, length: text.utf16.count), bounds: CGRect(x: 20, y: 520, width: 150, height: 20), font: nil, size: 16, text: text))
        let layout = BookLayout(page: page, size: CGSize(width: 160, height: 180), typography: Typography())
        let anchor = layout.anchor(at: layout.lines.count - 1)
        XCTAssertEqual(anchor.page, 1)
        XCTAssertEqual(anchor.sourcePage, 2)
        XCTAssertEqual(anchor.rect, page.blocks[3].lines.last?.bounds)
    }

    func testTwoLineParagraphStartsOnNextScreenRatherThanStrandingOneLine() throws {
        var page = chapter()
        page.blocks.removeLast(2)
        let layout = BookLayout(page: page, size: CGSize(width: 340, height: 172), typography: Typography())
        for range in layout.sheets.dropLast() {
            let last = layout.lines[range.upperBound - 1]
            XCTAssertNotEqual(page.blocks[last.block].role, .heading)
            XCTAssertGreaterThanOrEqual(range.filter { layout.lines[$0].block == last.block }.count, 2)
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(layout.sheets.last).count, 2)
    }

    func testProtectedBooksNeverAutoOpenOrPersistPassageText() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let file = root.appending(path: "locked.pdf")
        let pdf = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        let options: [PDFDocumentWriteOption: String] = [.userPasswordOption: "secret", .ownerPasswordOption: "owner"]
        try XCTUnwrap(pdf.dataRepresentation(options: options)).write(to: file)
        let book = try await store.importPDF(file)
        let layout = BookLayout(page: chapter(), size: CGSize(width: 320, height: 420), typography: Typography())
        let position = ReadingPosition(page: 1, anchor: layout.anchor(at: 1))
        let unlocked = try OpenDocument(file: store.file(for: book), book: book, password: "secret")
        try store.saveReading(position, preferences: ReaderPreferences(), for: book.id, pageCount: unlocked.pdf.pageCount)
        let refreshed = try await store.books()
        XCTAssertEqual(refreshed.first?.pageCount, 3)
        XCTAssertNil(try store.activeBookID())
        XCTAssertNil(try store.position(for: book.id)?.anchor)
        XCTAssertEqual(try store.position(for: book.id)?.page, 1)
    }

    func testSavedReaderResumesOnlyWhileOpenAndCascadesOnRemoval() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let source = root.appending(path: "before.pdf")
        try SampleBook.make().write(to: source)
        let book = try await store.importPDF(source)
        try store.savePage(1, for: book.id, count: 3)
        XCTAssertNil(try store.activeBookID())
        let layout = BookLayout(page: chapter(), size: CGSize(width: 300, height: 300), typography: Typography())
        var position = ReadingPosition(page: 1)
        position.anchor = layout.anchor(at: layout.sheets[1].lowerBound)
        var preferences = ReaderPreferences()
        preferences.theme = .dark
        preferences.typography.points = 23
        preferences.scrolling = true
        try store.saveReading(position, preferences: preferences, for: book.id, pageCount: book.pageCount)
        let reopened = try LibraryStore(root: root)
        XCTAssertEqual(try reopened.activeBookID(), book.id)
        XCTAssertEqual(try reopened.position(for: book.id), position)
        XCTAssertEqual(try reopened.preferences(), preferences)
        try reopened.closeReader()
        XCTAssertNil(try reopened.activeBookID())
        XCTAssertEqual(try reopened.position(for: book.id), position)
        try reopened.saveReading(position, preferences: preferences, for: book.id, pageCount: book.pageCount)
        try await reopened.remove(book)
        XCTAssertNil(try reopened.position(for: book.id))
        XCTAssertNil(try reopened.activeBookID())
        XCTAssertEqual(try reopened.preferences(), preferences)
    }
}
