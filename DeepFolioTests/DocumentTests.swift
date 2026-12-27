import PDFKit
import XCTest
@testable import DeepFolio

@MainActor
final class DocumentTests: XCTestCase {
    func testSampleTextAndBounds() throws {
        let book = try OpenDocument(sample: SampleBook.make())
        XCTAssertEqual(book.pdf.pageCount, 3)
        let page = try XCTUnwrap(book.pdf.page(at: 0))
        let result = PageExtraction(page: page)
        XCTAssertTrue(result.text.contains("The quiet hour"))
        XCTAssertTrue(result.text.contains("window"))
        XCTAssertGreaterThan(result.lines.count, 3)
        for line in result.lines {
            XCTAssertTrue(page.bounds(for: .cropBox).intersects(line.bounds(for: page)))
        }
        let scan = PageExtraction(page: try XCTUnwrap(book.pdf.page(at: 2)))
        XCTAssertTrue(scan.text.isEmpty)
        XCTAssertTrue(scan.lines.isEmpty)
    }

    func testInvalidAndEmptyDocumentsFail() {
        XCTAssertThrowsError(try OpenDocument(sample: Data("not a PDF".utf8)))
        XCTAssertThrowsError(try OpenDocument(sample: Data()))
    }

    func testSpecImportAndCleanup() async throws {
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Evidence-Based-Mobile-PDF-Reader-Spec", withExtension: "pdf"))
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let item = try await store.importPDF(source)
        let url = store.file(for: item)
        let book = try OpenDocument(file: url, book: item)
        XCTAssertEqual(book.pdf.pageCount, 4)
        for (index, phrase) in ["Private Long-Form", "Key Parsing Rules", "Core User Flows", "Validation Roadmap"].enumerated() {
            let page = try XCTUnwrap(book.pdf.page(at: index))
            let result = PageExtraction(page: page)
            XCTAssertTrue(result.text.contains(phrase), "Missing \(phrase)")
            XCTAssertFalse(result.lines.isEmpty)
        }
        try await store.remove(item)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testLockedDocumentRequiresPassword() throws {
        let original = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        let options: [PDFDocumentWriteOption: String] = [.userPasswordOption: "sample", .ownerPasswordOption: "owner"]
        let data = try XCTUnwrap(original.dataRepresentation(options: options))
        XCTAssertThrowsError(try OpenDocument(sample: data)) { error in
            XCTAssertEqual(error as? OpenDocument.OpenError, .locked)
        }
    }
}
