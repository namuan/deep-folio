import PDFKit
import XCTest
@testable import DeepFolio

@MainActor
final class LibraryTests: XCTestCase {
    private let base = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var root: URL { base.appending(path: "Library") }

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: base)
    }

    func testHighlightsSpanPagesPersistExportAndCascade() async throws {
        let source = base.appending(path: "test.pdf")
        try SampleBook.make().write(to: source)
        let store = try LibraryStore(root: root)
        let book = try await store.importPDF(source)
        func page(_ number: Int, _ text: String) -> ReflowPage {
            let line = SourceLine(page: number, range: NSRange(location: 0, length: text.utf16.count),
                                  bounds: .zero, font: nil, size: 12, text: text)
            return ReflowPage(index: number, bounds: .zero, blocks: [.init(role: .paragraph, lines: [line])])
        }
        let pages = [page(0, "🌱 The garden"), page(1, "is quiet today.")]
        let selection = SelectionText(pages: pages)
        let range = (selection.text as NSString).range(of: "garden\n\nis quiet")
        let mark = try XCTUnwrap(selection.highlight(range))
        XCTAssertEqual(mark.parts.count, 2)
        XCTAssertEqual(mark.parts[0].anchor.offset, 7)
        for width in [CGFloat(65), CGFloat(320)] {
            let layout = BookLayout(page: pages[0], size: CGSize(width: width, height: 80), typography: Typography())
            XCTAssertEqual(layout.highlightRanges([mark])[0], [NSRange(location: 7, length: 6)])
            let next = BookLayout(page: pages[1], size: CGSize(width: width, height: 80), typography: Typography())
            XCTAssertEqual(next.highlightRanges([mark])[0], [NSRange(location: 0, length: 8)])
        }
        var shifted = pages[0]
        shifted.blocks.insert(page(0, "A title").blocks[0], at: 0)
        let rebuilt = BookLayout(page: shifted, size: CGSize(width: 300, height: 600), typography: Typography())
        XCTAssertEqual(rebuilt.highlightRanges([mark])[1], [NSRange(location: 7, length: 6)])
        XCTAssertNil(selection.highlight(NSRange(location: 0, length: 0)))
        XCTAssertNil(selection.highlight(NSRange(location: NSNotFound, length: 1)))
        try store.saveHighlight(mark, for: book.id)
        try store.saveHighlight(try XCTUnwrap(selection.highlight(range)), for: book.id)
        let reopened = try LibraryStore(root: root)
        XCTAssertEqual(try reopened.highlights(for: book.id), [mark])
        let output = BookHighlight.markdown([mark], title: "Garden", chapters: ChapterMap(chapters: [Chapter(title: "Spring", page: 0)], pageCount: 3))
        XCTAssertTrue(output.contains("# Garden"))
        XCTAssertTrue(output.contains("Spring"))
        XCTAssertTrue(output.contains("Pages 1–2"))
        XCTAssertTrue(output.contains("> garden\n> \n> is quiet"))
        try reopened.deleteHighlight(mark.id, for: book.id)
        XCTAssertTrue(try store.highlights(for: book.id).isEmpty)
        try store.saveHighlight(mark, for: book.id)
        try await store.remove(book)
        XCTAssertTrue(try reopened.highlights(for: book.id).isEmpty)
    }

    func testReimportAndRestartPreserveProgressAndOriginal() async throws {
        let source = base.appending(path: "first.pdf")
        let renamed = base.appending(path: "another.pdf")
        let bytes = SampleBook.make()
        try bytes.write(to: source)
        try bytes.write(to: renamed)
        let store = try LibraryStore(root: root)
        let first = try await store.importPDF(source)
        XCTAssertEqual(first.pageCount, 3)
        let cover = try await store.cover(for: first)
        XCTAssertNotNil(cover.flatMap { UIImage(data: $0) })
        try store.savePage(2, for: first.id, count: 3)
        try FileManager.default.removeItem(at: source)
        let restarted = try LibraryStore(root: root)
        let duplicate = try await restarted.importPDF(renamed)
        XCTAssertEqual(duplicate.id, first.id)
        XCTAssertEqual(duplicate.pageIndex, 2)
        XCTAssertEqual(try Data(contentsOf: restarted.file(for: duplicate)), bytes)
        let shelf = try await restarted.books()
        XCTAssertEqual(shelf.count, 1)
        try await restarted.remove(duplicate)
        try store.savePage(1, for: first.id, count: 3)
        let afterDelete = try LibraryStore(root: root)
        let empty = try await afterDelete.books()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file(for: first).path))
        XCTAssertEqual(try Data(contentsOf: renamed), bytes)
        let fresh = try await afterDelete.importPDF(renamed)
        XCTAssertNotEqual(fresh.id, first.id)
        XCTAssertEqual(fresh.pageIndex, 0)
    }

    func testMissingOriginalCanBeRepairedWithoutLosingProgress() async throws {
        let store = try LibraryStore(root: root)
        let source = base.appending(path: "lost.pdf")
        try SampleBook.make().write(to: source)
        let item = try await store.importPDF(source)
        try store.savePage(1, for: item.id, count: 3)
        try FileManager.default.removeItem(at: store.file(for: item))
        let restored = try await store.importPDF(source)
        XCTAssertEqual(restored.id, item.id)
        XCTAssertEqual(restored.pageIndex, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.file(for: item).path))
    }

    func testRejectsInvalidFileAndRecoversAbandonedCopies() async throws {
        let store = try LibraryStore(root: root)
        let source = base.appending(path: "broken.pdf")
        try Data("not PDF".utf8).write(to: source)
        do {
            _ = try await store.importPDF(source)
            XCTFail("Invalid file was imported")
        } catch OpenDocument.OpenError.unreadable {}
        for folder in ["Staging", "Originals"] {
            let directory = root.appending(path: folder)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
            try Data().write(to: directory.appending(path: UUID().uuidString + ".pdf"))
        }
        let restarted = try LibraryStore(root: root)
        let shelf = try await restarted.books()
        XCTAssertTrue(shelf.isEmpty)
        for folder in ["Staging", "Originals"] {
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: folder).path).isEmpty)
        }
    }

    func testRestartPublishesValidatedImportOnlyOnce() async throws {
        let store = try LibraryStore(root: root)
        let source = base.appending(path: "interrupted.pdf")
        try SampleBook.make().write(to: source)
        let checkpoint = try await store.stage(source)
        XCTAssertNotNil(checkpoint.staged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file(for: checkpoint).path))
        try FileManager.default.removeItem(at: source)
        let resumed = try LibraryStore(root: root)
        let shelf = try await resumed.books()
        XCTAssertEqual(shelf.map(\.id), [checkpoint.id])
        XCTAssertNil(shelf.first?.staged)
        XCTAssertEqual(PDFDocument(url: resumed.file(for: checkpoint))?.pageCount, 3)
        let secondLaunch = try LibraryStore(root: root)
        let again = try await secondLaunch.books()
        XCTAssertEqual(again.map(\.id), [checkpoint.id])
    }

    func testCancelledImportLeavesNoBookOrStagingFile() async throws {
        let store = try LibraryStore(root: root)
        let source = base.appending(path: "cancel.pdf")
        try SampleBook.make().write(to: source)
        let job = Task { try await store.importPDF(source) }
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("Cancelled import succeeded")
        } catch is CancellationError {}
        let shelf = try await store.books()
        XCTAssertTrue(shelf.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Staging").path).isEmpty)
    }

    func testLockedBookRequiresPasswordEveryTimeAndHasNoCover() async throws {
        let store = try LibraryStore(root: root)
        let source = base.appending(path: "locked.pdf")
        let pdf = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        let options: [PDFDocumentWriteOption: String] = [.userPasswordOption: "secret", .ownerPasswordOption: "owner"]
        try XCTUnwrap(pdf.dataRepresentation(options: options)).write(to: source)
        let item = try await store.importPDF(source)
        XCTAssertTrue(item.locked)
        let anchor = Passage(page: 0, block: 0, offset: 0, sourcePage: 0, rect: nil, context: "Private")
        let mark = BookHighlight(id: UUID(), parts: [.init(anchor: anchor, lastPage: 0, text: "Private")])
        XCTAssertThrowsError(try store.saveHighlight(mark, for: item.id))
        XCTAssertTrue(try store.highlights(for: item.id).isEmpty)
        let cover = try await store.cover(for: item)
        XCTAssertNil(cover)
        let file = store.file(for: item)
        XCTAssertThrowsError(try OpenDocument(file: file, book: item, password: "wrong"))
        let unlocked = try OpenDocument(file: file, book: item, password: "secret")
        XCTAssertEqual(unlocked.pdf.pageCount, 3)
        XCTAssertThrowsError(try OpenDocument(file: file, book: item))
        XCTAssertTrue(try XCTUnwrap(PDFDocument(url: file)).isLocked)
    }

    func testTagsNormalizePersistAndCascadeOnBookRemoval() async throws {
        let store = try LibraryStore(root: root)
        let firstSource = base.appending(path: "first-tagged.pdf")
        let secondSource = base.appending(path: "second-tagged.pdf")
        let firstDocument = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        var firstAttributes = firstDocument.documentAttributes ?? [:]
        firstAttributes[PDFDocumentAttribute.titleAttribute] = "First tagged book"
        firstDocument.documentAttributes = firstAttributes
        try XCTUnwrap(firstDocument.dataRepresentation()).write(to: firstSource)
        let secondDocument = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        var secondAttributes = secondDocument.documentAttributes ?? [:]
        secondAttributes[PDFDocumentAttribute.titleAttribute] = "Second tagged book"
        secondDocument.documentAttributes = secondAttributes
        try XCTUnwrap(secondDocument.dataRepresentation()).write(to: secondSource)
        let first = try await store.importPDF(firstSource)
        let second = try await store.importPDF(secondSource)
        XCTAssertNotEqual(first.id, second.id)
        try await store.setTags([" Reading ", "research", "reading", "", " Research "], for: first.id)
        try await store.setTags(["Archive"], for: second.id)
        let firstTags = try await store.tags(for: first.id)
        XCTAssertEqual(firstTags, ["Reading", "research"])
        let restarted = try LibraryStore(root: root)
        let index = try await restarted.tagIndex()
        XCTAssertEqual(index[first.id], ["Reading", "research"])
        XCTAssertEqual(index[second.id], ["Archive"])
        try await restarted.remove(first)
        let afterDelete = try await restarted.tagIndex()
        XCTAssertNil(afterDelete[first.id])
        XCTAssertEqual(afterDelete[second.id], ["Archive"])
    }
}
