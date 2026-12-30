import PDFKit

enum FigureRaster {
    static func draw(_ source: CGPDFPage, region: CGRect, detail: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.preferredRange = .standard
        let longest = max(region.width, region.height)
        format.scale = detail ? min(300.0 / 72, 3000 / longest) : min(3, 1400 / longest)
        return UIGraphicsImageRenderer(size: region.size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(origin: .zero, size: region.size))
            context.translateBy(x: -region.minX, y: region.maxY)
            context.scaleBy(x: 1, y: -1)
            context.drawPDFPage(source)
        }
    }
}

actor ReflowEngine {
    static let version = 3
    private let store: LibraryStore
    private let book: Book
    private var document: PDFDocument?
    private var window: [Int: ReflowExtraction] = [:]
    private var preparationID: UUID?

    init(store: LibraryStore, book: Book) {
        self.store = store
        self.book = book
    }

    func prepare() async throws {
        guard !book.locked else { return }
        let request = UUID()
        preparationID = request
        defer {
            if preparationID == request { releaseResources() }
        }
        let cached = try store.cachedIndices(for: book.id)
        for offset in 0..<book.pageCount {
            try Task.checkCancellation()
            guard preparationID == request else { return }
            let index = (book.pageIndex + offset) % book.pageCount
            if cached.contains(index) { continue }
            let prepared = try page(at: index)
            if prepared.fallback == .protected { break }
            await Task.yield()
        }
    }

    func releaseResources() {
        preparationID = nil
        window.removeAll()
        document = nil
    }

    func renderFigure(page index: Int, region: CGRect) throws -> UIImage {
        try Task.checkCancellation()
        guard !book.locked, (0..<book.pageCount).contains(index), !region.isEmpty, !region.isInfinite,
              let pdf = CGPDFDocument(store.file(for: book) as CFURL), !pdf.isEncrypted, pdf.allowsCopying,
              let source = pdf.page(at: index + 1), source.getBoxRect(.cropBox).contains(region) else {
            throw OpenDocument.OpenError.unreadable
        }
        let image = autoreleasepool { FigureRaster.draw(source, region: region, detail: true) }
        try Task.checkCancellation()
        return image
    }

    func readingPage(at index: Int) throws -> ReflowPage {
        var current = try page(at: index)
        guard current.fallback == nil else { return current }
        if index > 0, try page(at: index - 1).joins(current) {
            current.blocks.removeFirst()
            current.continuesPrevious = true
        }
        if index + 1 < book.pageCount {
            let next = try page(at: index + 1)
            if current.joins(next) {
                current.blocks[current.blocks.count - 1].lines += next.blocks[0].lines
            }
        }
        if current.blocks.isEmpty { current.fallback = .noText }
        return current
    }

    func page(at index: Int) throws -> ReflowPage {
        try Task.checkCancellation()
        guard !book.locked else { return ReflowPage(index: index, bounds: .zero, fallback: .protected) }
        guard (0..<book.pageCount).contains(index) else { throw OpenDocument.OpenError.unreadable }
        if let cached = try store.cachedPage(index, for: book.id) { return cached }
        if document == nil { document = PDFDocument(url: store.file(for: book)) }
        guard let document else { throw OpenDocument.OpenError.unreadable }
        guard !document.isEncrypted, document.allowsCopying else {
            return ReflowPage(index: index, bounds: .zero, fallback: .protected)
        }
        let range = max(0, index - 3)...min(book.pageCount - 1, index + 3)
        window = window.filter { range.contains($0.key) }
        for number in range where window[number] == nil {
            try Task.checkCancellation()
            window[number] = try autoreleasepool {
                guard let page = document.page(at: number) else { return nil }
                return try ReflowExtraction(page: page, index: number)
            }
        }
        guard let source = window[index] else { return ReflowPage(index: index, bounds: .zero, fallback: .unavailable) }
        let result = ReflowLayout.build(source, neighbors: window.values.filter { $0.index != index && $0.fallback == nil })
        try Task.checkCancellation()
        try store.cache(result, for: book.id)
        return result
    }
}
