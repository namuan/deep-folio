import PDFKit

struct ReflowExtraction: Sendable {
    let index: Int
    let bounds: CGRect
    var lines: [SourceLine] = []
    var fallback: ReflowPage.Fallback?

    init(page: PDFPage, index: Int) throws {
        self.index = index
        bounds = page.bounds(for: .cropBox)
        guard page.document?.allowsCopying == true else { fallback = .protected; return }
        guard page.numberOfCharacters > 0 else { fallback = .noText; return }
        guard page.rotation == 0, !bounds.isEmpty, page.numberOfCharacters < 50_000,
              !Self.hasGraphics(page) else { fallback = .complex; return }
        let extraction = PageExtraction(page: page)
        guard !extraction.text.isEmpty else { fallback = .noText; return }
        guard extraction.text.rangeOfCharacter(from: CharacterSet(charactersIn: "∫∬∮∏∑√∂∇∞≠≤≥≈")) == nil,
              !extraction.lines.contains(where: { line in
                  guard let text = line.string, text.contains("=") else { return false }
                  return text.contains(where: { "+−*/^²³".contains($0) })
              }) else { fallback = .complex; return }
        guard let string = page.string as NSString?, string.length == page.numberOfCharacters,
              !extraction.text.unicodeScalars.contains(where: { $0 == "\u{FFFD}" || $0.properties.generalCategory == .privateUse })
        else { fallback = .unreliable; return }

        for selection in extraction.lines {
            try Task.checkCancellation()
            let rect = selection.bounds(for: page)
            guard let attributed = selection.attributedString, attributed.length > 0 else { continue }
            let font = attributed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
            let size = font?.pointSize ?? rect.height
            guard size.isFinite, size > 0, !rect.isInfinite, rect.height < bounds.height / 4 else {
                fallback = .unreliable
                return
            }
            for item in 0..<selection.numberOfTextRanges(on: page) {
                let range = selection.range(at: item, on: page)
                guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= string.length else {
                    fallback = .unreliable
                    return
                }
                let runs = Self.split(range, text: string, page: page, size: size)
                for run in runs {
                    let text = string.substring(with: run).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let box = page.selection(for: run)?.bounds(for: page) ?? rect
                    guard !box.isEmpty, !box.isInfinite, bounds.intersects(box) else { fallback = .unreliable; return }
                    lines.append(SourceLine(page: index, range: run, bounds: box, font: font?.fontName, size: size, text: text))
                }
            }
        }
        let represented = lines.sorted { $0.range.location < $1.range.location }.map(\.text).joined()
        guard !lines.isEmpty, lines.count < 600,
              represented.filter({ !$0.isWhitespace }) == extraction.text.filter({ !$0.isWhitespace }) else {
            fallback = .unreliable
            return
        }
    }

    private static func split(_ range: NSRange, text: NSString, page: PDFPage, size: CGFloat) -> [NSRange] {
        var start = range.location
        var previous: Int?
        var runs: [NSRange] = []
        for offset in range.location..<NSMaxRange(range) {
            if let scalar = UnicodeScalar(text.character(at: offset)), CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if let previous, offset > previous + 1 {
                let a = page.characterBounds(at: previous)
                let b = page.characterBounds(at: offset)
                if !a.isEmpty, !b.isEmpty, b.minX - a.maxX > size * 1.3 {
                    runs.append(NSRange(location: start, length: offset - start))
                    start = offset
                }
            }
            previous = offset
        }
        runs.append(NSRange(location: start, length: NSMaxRange(range) - start))
        return runs
    }

    private static func hasGraphics(_ page: PDFPage) -> Bool {
        guard let reference = page.pageRef, let operators = CGPDFOperatorTableCreate() else { return true }
        defer { CGPDFOperatorTableRelease(operators) }
        for operation in ["Do", "BI", "sh", "S", "s", "B", "B*", "b", "b*", "c", "l"] {
            CGPDFOperatorTableSetCallback(operators, operation) { _, info in
                info?.assumingMemoryBound(to: Bool.self).pointee = true
            }
        }
        var found = false
        let content = CGPDFContentStreamCreateWithPage(reference)
        defer { CGPDFContentStreamRelease(content) }
        let scanned = withUnsafeMutablePointer(to: &found) { pointer in
            let scanner = CGPDFScannerCreate(content, operators, pointer)
            defer { CGPDFScannerRelease(scanner) }
            return CGPDFScannerScan(scanner)
        }
        return found || !scanned
    }
}
