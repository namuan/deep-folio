import PDFKit
import SQLite3
import XCTest
@testable import DeepFolio

@MainActor
final class ReflowTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDown() async throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func imported(_ data: Data) async throws -> (LibraryStore, Book) {
        let store = try LibraryStore(root: root)
        let url = root.appending(path: "fixture.pdf")
        try data.write(to: url)
        return (store, try await store.importPDF(url))
    }

    func testSampleHasParagraphsOrderedColumnsAndLocalScanFallback() async throws {
        let (store, book) = try await imported(SampleBook.make())
        let engine = ReflowEngine(store: store, book: book)
        let prose = try await engine.page(at: 0)
        XCTAssertNil(prose.fallback)
        XCTAssertTrue(prose.blocks.contains { $0.role == .heading && $0.text == "The quiet hour" })
        let first = try XCTUnwrap(prose.blocks.first { $0.text.hasPrefix("At six") })
        XCTAssertTrue(first.text.hasSuffix("outside the bakery."), first.text)
        XCTAssertGreaterThan(first.lines.count, 1)
        XCTAssertTrue(first.lines.allSatisfy { $0.page == 0 && !$0.bounds.isEmpty && $0.range.length > 0 })
        XCTAssertTrue(prose.blocks.contains { $0.text.hasPrefix("She opened") && $0.text.hasSuffix("miles away.") })
        let columns = try await engine.page(at: 1)
        XCTAssertNil(columns.fallback)
        let text = columns.blocks.map(\.text).joined(separator: " ")
        XCTAssertTrue(text.contains("First, read down this column. The path winds along the ridge, through silver grass and over a low stone wall. At the last bend, it turns east. Next, read down this column."), text)
        XCTAssertEqual(columns.blocks.flatMap(\.lines).map(\.range).count, Set(columns.blocks.flatMap(\.lines).map(\.range)).count)
        let scan = try await engine.page(at: 2)
        XCTAssertEqual(scan.fallback, .noText)
        XCTAssertTrue(scan.blocks.isEmpty)
    }

    func testEmptyCachedReflowPageUsesOriginalFallback() async throws {
        let (store, book) = try await imported(SampleBook.make())
        try store.cache(ReflowPage(index: 1, bounds: .zero), for: book.id)
        let page = try await ReflowEngine(store: store, book: book).readingPage(at: 1)
        XCTAssertEqual(page.fallback, .noText)
        XCTAssertTrue(page.blocks.isEmpty)
    }

    func testRepeatedMarginsAndCrossPageJoinsRespectSourcePages() async throws {
        let (store, book) = try await imported(fixture())
        let engine = ReflowEngine(store: store, book: book)
        let title = try await engine.page(at: 0)
        XCTAssertTrue(title.blocks.contains { $0.text == "Field notes" })
        let page = try await engine.page(at: 1)
        XCTAssertNil(page.fallback)
        XCTAssertEqual(page.excluded.map(\.text), ["Field notes", "2"])
        XCTAssertTrue(page.blocks.contains { $0.text == "An extraordinary day began." })
        XCTAssertTrue(page.blocks.contains { $0.text == "A well-known road." })
        XCTAssertEqual(page.blocks.filter { $0.role == .listItem }.count, 2)
        let continuation = try await engine.page(at: 2)
        XCTAssertEqual(continuation.blocks.map(\.role), [.paragraph, .paragraph], String(describing: continuation))
        XCTAssertTrue(page.joins(continuation), "\(String(describing: page.blocks.last)) → \(String(describing: continuation.blocks.first))")
        let reading = try await engine.readingPage(at: 1)
        let tail = try XCTUnwrap(reading.blocks.last)
        XCTAssertEqual(tail.text, "The sun rose over the water.")
        XCTAssertEqual(tail.lines.map(\.page), [1, 2])
        let next = try await engine.readingPage(at: 2)
        XCTAssertTrue(next.continuesPrevious)
        XCTAssertFalse(next.blocks.contains { $0.text.contains("over the water") })
        XCTAssertTrue(next.blocks.contains { $0.text == "Another paragraph starts here." })
        let last = try await engine.page(at: 3)
        XCTAssertTrue(last.blocks.contains { $0.text == "A new chapter" && $0.role == .heading })
    }

    func testSpecKeepsComplexPagesAvailableAsOriginals() async throws {
        let spec = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Evidence-Based-Mobile-PDF-Reader-Spec", withExtension: "pdf"))
        let (store, book) = try await imported(Data(contentsOf: spec))
        let engine = ReflowEngine(store: store, book: book)
        let diagram = try await engine.page(at: 1)
        XCTAssertNotNil(diagram.fallback)
        let wireframes = try await engine.page(at: 2)
        XCTAssertNotNil(wireframes.fallback)
        let document = try OpenDocument(file: store.file(for: book), book: book)
        XCTAssertEqual(document.pdf.pageCount, 4)
    }

    func testPageCheckpointsSurviveRestartAndDoNotOutliveBook() async throws {
        let (store, book) = try await imported(SampleBook.make())
        try store.savePage(1, for: book.id, count: 3)
        let engine = ReflowEngine(store: store, book: book)
        let first = try await engine.page(at: 0)
        let restarted = try LibraryStore(root: root)
        XCTAssertEqual(try restarted.cachedPage(0, for: book.id), first)
        XCTAssertNil(try restarted.cachedPage(1, for: book.id))
        let resumed = ReflowEngine(store: restarted, book: book)
        try await resumed.prepare()
        XCTAssertEqual(try restarted.cachedPage(2, for: book.id)?.fallback, .noText)
        let shelf = try await restarted.books()
        XCTAssertEqual(shelf.first?.pageIndex, 1)
        try await restarted.remove(book)
        XCTAssertNil(try restarted.cachedPage(0, for: book.id))
        try store.cache(first, for: book.id)
        XCTAssertNil(try store.cachedPage(0, for: book.id))
    }

    func testLibraryUpgradeAndParserRefreshPreserveUserData() async throws {
        let bytes = SampleBook.make()
        let id: String
        do {
            let (store, book) = try await imported(bytes)
            id = book.id
            try store.savePage(2, for: id, count: 3)
        }
        try execute("DROP TABLE reflowPage; DELETE FROM grdb_migrations WHERE identifier = 'reflow-v1'")
        do {
            let upgraded = try LibraryStore(root: root)
            let books = try await upgraded.books()
            let book = try XCTUnwrap(books.first)
            XCTAssertEqual(book.id, id)
            XCTAssertEqual(book.pageIndex, 2)
            try await ReflowEngine(store: upgraded, book: book).prepare()
        }
        try execute("UPDATE reflowPage SET version = 0 WHERE page = 0; UPDATE reflowPage SET content = X'00' WHERE page = 1")
        let restarted = try LibraryStore(root: root)
        let books = try await restarted.books()
        let book = try XCTUnwrap(books.first)
        XCTAssertNil(try restarted.cachedPage(0, for: id))
        XCTAssertNil(try restarted.cachedPage(1, for: id))
        let engine = ReflowEngine(store: restarted, book: book)
        let prose = try await engine.readingPage(at: 0)
        XCTAssertNil(prose.fallback)
        XCTAssertEqual(try restarted.cachedIndices(for: id), [0, 1, 2])
        XCTAssertNotNil(try restarted.cachedPage(1, for: id))
        XCTAssertEqual(try Data(contentsOf: restarted.file(for: book)), bytes)
        XCTAssertEqual(book.pageIndex, 2)
    }

    private func execute(_ sql: String) throws {
        var db: OpaquePointer?
        let opened = sqlite3_open_v2(root.appending(path: "Library.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil)
        defer { sqlite3_close(db) }
        XCTAssertEqual(opened, SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    func testMixedGraphicsAndAmbiguousTablesDoNotBecomeIncompleteText() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 580)).pdfData { context in
            context.beginPage()
            ("Chart results" as NSString).draw(at: CGPoint(x: 36, y: 90), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            let chart = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 140)).image { image in
                image.fill(CGRect(x: 10, y: 20, width: 40, height: 100))
            }
            chart.draw(at: CGPoint(x: 40, y: 180))
            context.beginPage()
            for row in 0..<3 {
                for column in 0..<3 {
                    ("Cell \(row),\(column)" as NSString).draw(at: CGPoint(x: 30 + column * 130, y: 100 + row * 32), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
                }
            }
            context.beginPage()
            ("A displayed equation" as NSString).draw(at: CGPoint(x: 30, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            ("∫ f(x) dx = F(x) + C" as NSString).draw(at: CGPoint(x: 90, y: 130), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            context.beginPage()
            for row in 0..<4 {
                ("Left-hand text" as NSString).draw(at: CGPoint(x: 30, y: 100 + row * 24), withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
                ("Right-hand text" as NSString).draw(at: CGPoint(x: 230, y: 112 + row * 24), withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
            }
        }
        let (store, book) = try await imported(data)
        let engine = ReflowEngine(store: store, book: book)
        let graphic = try await engine.page(at: 0)
        XCTAssertEqual(graphic.fallback, .complex)
        let table = try await engine.page(at: 1)
        XCTAssertNotNil(table.fallback, String(describing: table))
        let equation = try await engine.page(at: 2)
        XCTAssertNotNil(equation.fallback)
        let staggered = try await engine.page(at: 3)
        XCTAssertNotNil(staggered.fallback, "Never interleave staggered columns")
    }

    func testCancelledPreparationLeavesNoCacheAndCanResume() async throws {
        let (store, book) = try await imported(SampleBook.make())
        let engine = ReflowEngine(store: store, book: book)
        let work = Task { try await engine.prepare() }
        work.cancel()
        do {
            try await work.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertTrue(try store.cachedIndices(for: book.id).isEmpty)
        try await engine.prepare()
        XCTAssertEqual(try store.cachedIndices(for: book.id), [0, 1, 2])
    }

    func testNoPlaintextCacheForLockedBook() async throws {
        let pdf = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        let options: [PDFDocumentWriteOption: String] = [.userPasswordOption: "test", .ownerPasswordOption: "owner"]
        let (store, book) = try await imported(XCTUnwrap(pdf.dataRepresentation(options: options)))
        let engine = ReflowEngine(store: store, book: book)
        let page = try await engine.page(at: 0)
        XCTAssertEqual(page.fallback, .protected)
        XCTAssertNil(try store.cachedPage(0, for: book.id))
    }

    private func fixture() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 580)).pdfData { context in
            func line(_ text: String, _ y: CGFloat, size: CGFloat = 16) {
                (text as NSString).draw(at: CGPoint(x: 36, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: size)])
            }
            for index in 0..<4 {
                context.beginPage()
                line("Field notes", 12, size: 11)
                line(String(index + 1), 550, size: 11)
                switch index {
                case 0: line("A journey", 140, size: 30)
                case 1:
                    line("An extraor-", 90)
                    line("dinary day began.", 112)
                    line("A well-", 160)
                    line("known road.", 182)
                    line("• Bring water", 240)
                    line("• Bring food", 262)
                    line("The sun rose", 488)
                case 2:
                    line("over the water.", 68)
                    line("Another paragraph starts here.", 140)
                default:
                    line("A new chapter", 54, size: 28)
                    line("Here we are.", 130)
                }
            }
        }
    }
}
