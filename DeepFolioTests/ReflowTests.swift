import PDFKit
import SQLite3
import SwiftUI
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

    func testEmptyCachedReflowPageRebuildsFromOriginal() async throws {
        let (store, book) = try await imported(SampleBook.make())
        try store.cache(ReflowPage(index: 1, bounds: .zero), for: book.id)
        let page = try await ReflowEngine(store: store, book: book).readingPage(at: 1)
        XCTAssertNil(page.fallback)
        XCTAssertTrue(page.blocks.contains { $0.text.contains("Two columns") })
        XCTAssertEqual(try store.cachedPage(1, for: book.id)?.blocks, page.blocks)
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

    func testFigureBudgetEvictionAndBackgroundRendering() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Evidence-Based-Mobile-PDF-Reader-Spec", withExtension: "pdf"))
        let (store, book) = try await imported(Data(contentsOf: url))
        let engine = ReflowEngine(store: store, book: book)
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        let page = try await engine.page(at: 0)
        let layout = BookLayout(page: page, size: CGSize(width: 350, height: 650), typography: Typography(),
                                source: pdf.page(at: 0)?.pageRef)
        let blocks = page.blocks.indices.filter { page.blocks[$0].role == .figure }
        XCTAssertEqual(layout.previewBytes, 0)
        for block in blocks {
            let preview = try XCTUnwrap(layout.figure(at: block))
            XCTAssertTrue(preview === layout.figure(at: block))
            XCTAssertGreaterThan(layout.previewBytes, 0)
            XCTAssertLessThanOrEqual(layout.previewBytes, BookLayout.previewBudget)
        }
        let first = try XCTUnwrap(blocks.first)
        let region = try XCTUnwrap(page.blocks[first].lines.first?.bounds)
        let before = try XCTUnwrap(layout.figure(at: first))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: UIApplication.shared)
        XCTAssertEqual(layout.previewBytes, 0)
        XCTAssertFalse(before === layout.figure(at: first))
        let rendered = try await engine.renderFigure(page: 0, region: region)
        let detail = try XCTUnwrap(rendered.cgImage)
        XCTAssertEqual(CGFloat(detail.width) / region.width * 72, 300, accuracy: 1)
        XCTAssertLessThanOrEqual(detail.bytesPerRow * detail.height, 36 * 1024 * 1024)
        XCTAssertGreaterThan(detail.width, try XCTUnwrap(before.cgImage).width)
        let viewer = FigureScrollView(image: before)
        viewer.frame = CGRect(x: 0, y: 0, width: 350, height: 650)
        viewer.layoutIfNeeded()
        viewer.toggleZoom(at: .zero, animated: false)
        let zoom = viewer.zoomScale
        viewer.replaceImage(rendered)
        viewer.layoutIfNeeded()
        XCTAssertEqual(viewer.zoomScale, zoom)
        viewer.replaceImage(before)
        XCTAssertEqual(viewer.zoomScale, zoom)
        var dense = page
        dense.blocks = Array(repeating: page.blocks[first], count: 6)
        let many = BookLayout(page: dense, size: viewer.bounds.size, typography: Typography(), source: pdf.page(at: 0)?.pageRef)
        let oldest = try XCTUnwrap(many.figure(at: 0))
        for index in 1..<6 {
            XCTAssertNotNil(many.figure(at: index))
            XCTAssertLessThanOrEqual(many.previewBytes, BookLayout.previewBudget)
        }
        XCTAssertFalse(oldest === many.figure(at: 0))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: UIApplication.shared)
        XCTAssertEqual(many.previewBytes, 0)
        XCTAssertEqual(layout.previewBytes, 0)
        await engine.releaseResources()
        let afterPressure = try await engine.page(at: 0)
        XCTAssertEqual(afterPressure, page)
        let cancelled = Task { try await engine.renderFigure(page: 0, region: region) }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled render delivered a result") } catch is CancellationError {}
    }

    func testSpecRendersInlineSourceFigures() async throws {
        let spec = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Evidence-Based-Mobile-PDF-Reader-Spec", withExtension: "pdf"))
        let (store, book) = try await imported(Data(contentsOf: spec))
        let engine = ReflowEngine(store: store, book: book)
        let pdf = try XCTUnwrap(PDFDocument(url: spec))
        for index in 0..<4 {
            let page = try await engine.readingPage(at: index)
            let layout = BookLayout(page: page, size: CGSize(width: 350, height: 650), typography: Typography(),
                                    source: pdf.page(at: index)?.pageRef)
            for block in page.blocks.indices where page.blocks[block].role == .figure {
                let image = try XCTUnwrap(layout.figure(at: block))
                let attachment = XCTAttachment(image: image)
                attachment.name = "Spec page \(index + 1) figure \(block)"
                attachment.lifetime = .keepAlways
                add(attachment)
                let line = try XCTUnwrap(layout.lines.firstIndex { $0.block == block })
                XCTAssertEqual(layout.lineIndex(for: layout.anchor(at: line)), line)
                XCTAssertLessThanOrEqual(layout.lines[line].bottom - layout.lines[line].top, 650)
            }
            let locator = FigureLocator()
            for sheet in layout.sheets.indices {
                let view = PagedText(layout: layout, sheet: sheet, ink: .black, paper: .white,
                                     grainOpacity: 0, increaseContrast: false, highlight: nil,
                                     highlightColor: .clear, focusTint: .orange, focusPosition: 0.4,
                                     focusBoldness: 0.5, focusBackgroundOpacity: 0.2, focusFontScale: 1.05,
                                     cinematic: true, figures: locator)
                let host = UIHostingController(rootView: view.frame(width: 350, height: 650).ignoresSafeArea())
                let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
                let window = UIWindow(windowScene: scene)
                window.rootViewController = host
                window.isHidden = false
                defer { window.isHidden = true }
                host.view.frame = CGRect(x: 0, y: 0, width: 350, height: 650)
                host.view.layoutIfNeeded()
                let canvas = try XCTUnwrap(locator.canvas)
                XCTAssertEqual(canvas.bounds.size, CGSize(width: 350, height: 650))
                let image = UIGraphicsImageRenderer(size: canvas.bounds.size).image { renderer in
                    UIColor.white.setFill()
                    renderer.fill(canvas.bounds)
                    canvas.layer.render(in: renderer.cgContext)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Reader \(index + 1) sheet \(sheet + 1)"
                attachment.lifetime = .keepAlways
                add(attachment)
                let range = layout.sheets[sheet]
                for line in layout.lines[range] where page.blocks[line.block].role == .figure {
                    let y = (line.top + line.bottom) / 2 - layout.lines[range.lowerBound].top
                    let figure = try XCTUnwrap(locator.figure(at: CGPoint(x: 175, y: y), viewport: canvas.bounds.size))
                    XCTAssertEqual(figure.page, index)
                    XCTAssertEqual(figure.region, page.blocks[line.block].lines.first?.bounds)
                    let viewer = FigureScrollView(image: figure.image)
                    viewer.frame = canvas.bounds
                    viewer.layoutIfNeeded()
                    XCTAssertLessThanOrEqual(viewer.contentSize.width, 351)
                    XCTAssertLessThanOrEqual(viewer.contentSize.height, 651)
                    viewer.toggleZoom(at: .zero, animated: false)
                    XCTAssertGreaterThan(viewer.zoomScale, viewer.minimumZoomScale)
                    viewer.toggleZoom(at: .zero, animated: false)
                    XCTAssertEqual(viewer.zoomScale, viewer.minimumZoomScale)
                }
            }
            XCTAssertNil(page.fallback, "Page \(index + 1)")
            XCTAssertEqual(page.blocks.filter { $0.role == .figure }.count, [3, 1, 1, 2][index], "Page \(index + 1): \(page.blocks.map(\.text))")
        }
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
            let engine = ReflowEngine(store: upgraded, book: book)
            try await engine.prepare()
            let page = try await engine.page(at: 0)
            let selection = SelectionText(pages: [page])
            let mark = try XCTUnwrap(selection.highlight((selection.text as NSString).range(of: "first light")))
            try upgraded.saveHighlight(mark, for: id)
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
        let marks = try restarted.highlights(for: id)
        XCTAssertEqual(marks.count, 1)
        let layout = BookLayout(page: prose, size: CGSize(width: 350, height: 650), typography: Typography())
        XCTAssertFalse(layout.highlightRanges(marks).isEmpty)
        XCTAssertEqual(try Data(contentsOf: restarted.file(for: book)), bytes)
        XCTAssertEqual(book.pageIndex, 2)
    }

    func testReflowPerformanceCorpus() async throws {
        let spec = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Evidence-Based-Mobile-PDF-Reader-Spec", withExtension: "pdf"))
        let store = try LibraryStore(root: root)
        let size = CGSize(width: 350, height: 650)
        var cold: [Double] = [], warm: [Double] = [], full: [Double] = []
        var pageCount = 0
        var fallbackCount = 0
        for index in 0...30 {
            let url = root.appending(path: "fixture-\(index).pdf")
            let data = try index == 30 ? Data(contentsOf: spec) : performanceFixture(index)
            try data.write(to: url)
            let book = try await store.importPDF(url)
            let engine = ReflowEngine(store: store, book: book)
            let start = CACurrentMediaTime()
            let page = try await engine.readingPage(at: 0)
            let first = BookLayout(page: page, size: size, typography: Typography())
            cold.append((CACurrentMediaTime() - start) * 1000)
            try await engine.prepare()
            full.append((CACurrentMediaTime() - start) * 1000)
            let reopened = ReflowEngine(store: store, book: book)
            let cachedStart = CACurrentMediaTime()
            let restored = try await reopened.readingPage(at: 0)
            let second = BookLayout(page: restored, size: size, typography: Typography())
            warm.append((CACurrentMediaTime() - cachedStart) * 1000)
            XCTAssertEqual(first.sheets, second.sheets)
            XCTAssertEqual(page, restored)
            for number in 0..<book.pageCount {
                let result = try XCTUnwrap(store.cachedPage(number, for: book.id))
                pageCount += 1
                if result.fallback != nil { fallbackCount += 1 }
                if index == 30 {
                    XCTAssertNil(result.fallback)
                } else if index % 5 == 4 {
                    XCTAssertEqual(result.fallback, .noText)
                } else {
                    XCTAssertNil(result.fallback, "Fixture \(index) page \(number)")
                    let content = result.blocks.map(\.text).joined(separator: " ")
                    XCTAssertTrue(content.contains("Start marker \(index):\(number)"))
                    XCTAssertTrue(content.contains("End marker \(index):\(number)"))
                    XCTAssertEqual(result.blocks.filter { $0.role == .figure }.count, index % 5 == 0 ? 0 : 1)
                }
            }
        }
        var db: OpaquePointer?, query: OpaquePointer?
        defer { sqlite3_finalize(query); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(root.appending(path: "Library.sqlite").path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT SUM(length(content)) FROM reflowPage", -1, &query, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(query), SQLITE_ROW)
        let bytes = sqlite3_column_int64(query, 0)
        var usage = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &usage), 0)
        func p95(_ samples: [Double]) -> String {
            String(format: "%.2f", samples.sorted()[Int(ceil(Double(samples.count) * 0.95)) - 1])
        }
        let report = "documents=\(cold.count) pages=\(pageCount) fallbacks=\(fallbackCount) coldLayoutP95ms=\(p95(cold)) warmLayoutP95ms=\(p95(warm)) prepareP95ms=\(p95(full)) cacheBytes=\(bytes) processPeakRSSBytes=\(usage.ru_maxrss)"
        print("ReflowBenchmark \(report)")
        let attachment = XCTAttachment(string: report)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func performanceFixture(_ index: Int) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 580)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            let variant = index / 5
            let font = UIFont.systemFont(ofSize: CGFloat(12 + variant))
            let image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { renderer in
                renderer.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            }
            for number in 0..<(variant + 2) {
                context.beginPage()
                if index % 5 == 4 { image.draw(in: bounds); continue }
                func draw(_ text: String, _ x: Int, _ y: Int) {
                    (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font])
                }
                draw("Start marker \(index):\(number)", 32, 80)
                switch index % 5 {
                case 1: image.draw(at: CGPoint(x: 90, y: 150))
                case 2: draw("a² + b² = c²", 110, 190)
                case 3:
                    for row in 0..<3 {
                        for col in 0..<3 { draw("Item \(row).\(col)", 32 + col * 125, 150 + row * 30) }
                    }
                default:
                    for row in 0..<10 { draw("Light stretched across the quiet valley.", 32, 130 + row * 28) }
                }
                draw("End marker \(index):\(number)", 32, 460)
            }
        }
    }

    private func execute(_ sql: String) throws {
        var db: OpaquePointer?
        let opened = sqlite3_open_v2(root.appending(path: "Library.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil)
        defer { sqlite3_close(db) }
        XCTAssertEqual(opened, SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    func testStandaloneImageRegionsUsePDFCoordinatesAndRejectOverlaps() throws {
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 580)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for (index, y) in [180, 90, 180, 180].enumerated() {
                context.beginPage()
                for top in [90, 370] {
                    ("A paragraph of sample prose." as NSString).draw(at: CGPoint(x: 36, y: top), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
                }
                image.draw(in: CGRect(x: 40, y: y, width: 180, height: 140))
                if index == 2 { image.draw(in: CGRect(x: 50, y: 200, width: 100, height: 80)) }
                if index == 3 { context.cgContext.stroke(CGRect(x: 0, y: 0, width: 120, height: 50)) }
            }
            context.beginPage()
            image.draw(in: bounds)
        }
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        func extract(_ index: Int) throws -> ReflowExtraction {
            try ReflowExtraction(page: XCTUnwrap(pdf.page(at: index)), index: index)
        }
        let mixed = try extract(0)
        XCTAssertEqual(mixed.imageRegions, [CGRect(x: 40, y: 260, width: 180, height: 140)])
        XCTAssertNil(mixed.fallback)
        XCTAssertEqual(ReflowLayout.build(mixed, neighbors: []).blocks.map(\.role), [.paragraph, .figure, .paragraph])
        XCTAssertTrue(try extract(1).imageRegions.isEmpty)
        for index in 2...3 {
            let page = try extract(index)
            XCTAssertTrue(page.imageRegions.isEmpty)
            XCTAssertEqual(page.fallback, .complex)
        }
        XCTAssertEqual(try extract(4).fallback, .noText)
    }

    func testEquationBoundariesAndOrdinaryProse() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 580)).pdfData { context in
            for group in [["E = mc²", "The body of the page.", "a² + b² = c²"],
                          ["We use x = y + 1 here.", "The next paragraph."],
                          ["E = mc²"]] {
                context.beginPage()
                for (index, text) in group.enumerated() {
                    (text as NSString).draw(at: CGPoint(x: 45, y: 60 + index * 80), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
                }
            }
        }
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        func layout(_ index: Int) throws -> ReflowPage {
            let page = try ReflowExtraction(page: XCTUnwrap(pdf.page(at: index)), index: index)
            return ReflowLayout.build(page, neighbors: [])
        }
        XCTAssertEqual(try layout(0).blocks.map(\.role), [.figure, .paragraph, .figure])
        XCTAssertEqual(try layout(1).blocks.first?.text, "We use x = y + 1 here.")
        XCTAssertEqual(try layout(2).fallback, .complex)
    }

    func testUnruledTableStaysBetweenParagraphs() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 580)).pdfData { context in
            context.beginPage()
            func draw(_ text: String, _ x: Int, _ y: Int) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
            draw("The results are below.", 30, 40)
            for row in 0..<3 {
                for column in 0..<3 { draw("Cell \(row),\(column)", 30 + column * 130, 100 + row * 32) }
            }
            draw("The discussion follows.", 30, 230)
        }
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let extraction = try ReflowExtraction(page: XCTUnwrap(pdf.page(at: 0)), index: 0)
        let page = ReflowLayout.build(extraction, neighbors: [])
        XCTAssertEqual(page.blocks.map(\.role), [.paragraph, .figure, .paragraph], "\(extraction.lines.map(\.text))")
        let region = try XCTUnwrap(extraction.imageRegions.first)
        XCTAssertTrue(region.contains(CGPoint(x: 31, y: 470)))
        XCTAssertTrue(region.contains(CGPoint(x: 330, y: 405)))
        XCTAssertEqual(page.blocks.last?.text, "The discussion follows.")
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
            ("The explanation follows." as NSString).draw(at: CGPoint(x: 30, y: 185), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            context.beginPage()
            for row in 0..<4 {
                ("Left-hand text" as NSString).draw(at: CGPoint(x: 30, y: 100 + row * 24), withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
                ("Right-hand text" as NSString).draw(at: CGPoint(x: 230, y: 112 + row * 24), withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
            }
        }
        let (store, book) = try await imported(data)
        let engine = ReflowEngine(store: store, book: book)
        let graphic = try await engine.page(at: 0)
        XCTAssertNil(graphic.fallback)
        XCTAssertEqual(graphic.blocks.map(\.role), [.paragraph, .figure])
        let table = try await engine.page(at: 1)
        XCTAssertNotNil(table.fallback, String(describing: table))
        let equation = try await engine.page(at: 2)
        XCTAssertNil(equation.fallback)
        XCTAssertEqual(equation.blocks.map(\.role), [.paragraph, .figure, .paragraph])
        XCTAssertEqual(equation.blocks.last?.text, "The explanation follows.")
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
