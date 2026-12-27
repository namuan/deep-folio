import CryptoKit
import PDFKit

enum PDFImport {
    static func copy(_ source: URL, to destination: URL) throws -> String {
        guard source.isFileURL else { throw OpenDocument.OpenError.unreadable }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<String, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            result = Result { try stream(url, to: destination) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw OpenDocument.OpenError.unreadable }
        return try result.get()
    }

    private static func stream(_ source: URL, to destination: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try Data().write(to: destination, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var hash = SHA256()
        while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            try output.write(contentsOf: chunk)
            hash.update(data: chunk)
        }
        try output.synchronize()
        return Data(hash.finalize()).base64EncodedString()
    }

    static func inspect(_ url: URL, source: URL, digest: String) throws -> Book {
        guard let pdf = PDFDocument(url: url), pdf.isLocked || (pdf.pageCount > 0 && pdf.page(at: 0) != nil) else {
            throw OpenDocument.OpenError.unreadable
        }
        let title = (pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = source.deletingPathExtension().lastPathComponent
        return Book(id: UUID().uuidString, digest: digest, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? fallback,
                    locked: pdf.isLocked, pageCount: pdf.isLocked ? 0 : pdf.pageCount, pageIndex: 0,
                    touched: Date(), staged: url.lastPathComponent)
    }
}
