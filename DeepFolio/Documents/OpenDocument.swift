import PDFKit

@MainActor
final class OpenDocument: Identifiable {
    enum OpenError: LocalizedError {
        case unreadable, locked, wrongPassword, missing

        var errorDescription: String? {
            switch self {
            case .unreadable: "This file has no readable PDF pages. Try another copy."
            case .locked: "Enter the password to open this book."
            case .wrongPassword: "That password didn’t unlock the book. Try again."
            case .missing: "The local copy is missing. Import the same PDF again to restore it and keep your place."
            }
        }
    }

    let pdf: PDFDocument
    let title: String
    let initialPage: Int
    let chapters: [Chapter]

    convenience init(file: URL, book: Book, password: String? = nil) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { throw OpenError.missing }
        try self.init(pdf: PDFDocument(url: file), title: book.title, pageIndex: book.pageIndex, password: password)
    }

    convenience init(sample data: Data) throws {
        try self.init(pdf: PDFDocument(data: data), title: "The quiet hour", pageIndex: 0, password: nil)
    }

    private init(pdf: PDFDocument?, title: String, pageIndex: Int, password: String?) throws {
        guard let pdf else { throw OpenError.unreadable }
        if pdf.isLocked {
            guard let password else { throw OpenError.locked }
            guard pdf.unlock(withPassword: password) else { throw OpenError.wrongPassword }
        }
        guard pdf.pageCount > 0, pdf.page(at: 0) != nil else { throw OpenError.unreadable }
        self.pdf = pdf
        self.title = title
        initialPage = min(max(pageIndex, 0), pdf.pageCount - 1)
        chapters = Self.chapters(in: pdf)
    }

    static func chapters(in pdf: PDFDocument) -> [Chapter] {
        guard let root = pdf.outlineRoot else { return [] }
        var result: [Chapter] = []
        func visit(_ outline: PDFOutline) {
            for offset in 0..<outline.numberOfChildren {
                guard let child = outline.child(at: offset) else { continue }
                let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !label.isEmpty, let page = child.destination?.page {
                    let index = pdf.index(for: page)
                    if index >= 0 && index < pdf.pageCount { result.append(Chapter(title: label, page: index)) }
                }
                visit(child)
            }
        }
        visit(root)
        return result
    }
}

struct PageExtraction {
    let text: String
    let lines: [PDFSelection]

    init(page: PDFPage) {
        guard page.document?.allowsCopying == true, page.numberOfCharacters > 0 else {
            text = ""
            lines = []
            return
        }
        text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let range = NSRange(location: 0, length: page.numberOfCharacters)
        lines = page.selection(for: range)?.selectionsByLine().filter {
            let bounds = $0.bounds(for: page)
            return !bounds.isEmpty && bounds.intersects(page.bounds(for: .cropBox))
        } ?? []
    }
}
