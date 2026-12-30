import PDFKit

struct ReflowExtraction: Sendable {
    let index: Int
    let bounds: CGRect
    var lines: [SourceLine] = []
    var fallback: ReflowPage.Fallback?
    private(set) var imageRegions: [CGRect] = []

    init(page: PDFPage, index: Int) throws {
        self.index = index
        bounds = page.bounds(for: .cropBox)
        guard page.document?.allowsCopying == true else { fallback = .protected; return }
        guard page.numberOfCharacters > 0 else { fallback = .noText; return }
        guard page.rotation == 0, !bounds.isEmpty, page.numberOfCharacters < 50_000 else { fallback = .complex; return }
        let graphics = Self.scanImages(page)
        let images = graphics ?? []
        let extraction = PageExtraction(page: page)
        if graphics == nil {
            fallback = .complex
            guard !extraction.text.unicodeScalars.contains(where: { $0 == "\u{FFFD}" || $0.properties.generalCategory == .privateUse }),
                  let regions = Self.framedRegions(page, bounds: bounds), !regions.isEmpty else { return }
            for selection in extraction.lines {
                try Task.checkCancellation()
                let box = selection.bounds(for: page)
                if regions.contains(where: { $0.contains(box) }) { continue }
                guard !regions.contains(where: { $0.intersects(box) }), !box.isEmpty,
                      let value = selection.attributedString, value.length > 0,
                      selection.numberOfTextRanges(on: page) > 0 else { return }
                let text = value.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                let font = value.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
                lines.append(SourceLine(page: index, range: selection.range(at: 0, on: page), bounds: box,
                                        font: font?.fontName, size: font?.pointSize ?? box.height, text: text))
            }
            guard !lines.isEmpty, lines.count < 600 else { return }
            let ordered = lines.sorted { $0.bounds.midY > $1.bounds.midY }
            for (first, second) in zip(ordered, ordered.dropFirst()) {
                if first.bounds.midY - second.bounds.midY < min(first.size, second.size) * 0.5,
                   first.bounds.midY < bounds.maxY - 0.09 * bounds.height,
                   second.bounds.midY > bounds.minY + 0.09 * bounds.height,
                   first.text != "•", second.text != "•" { return }
            }
            fallback = nil
            organizeRegions(regions)
            return
        }
        guard !extraction.text.isEmpty else { fallback = .noText; return }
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
        organizeRegions(images)
    }

    private mutating func extractTables() -> [CGRect] {
        var rows: [[SourceLine]] = []
        for line in lines.sorted(by: { $0.bounds.midY > $1.bounds.midY }) {
            if let first = rows.last?.first, abs(first.bounds.midY - line.bounds.midY) < min(first.size, line.size) * 0.45 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        var tables: [CGRect] = []
        var cells = Set<NSRange>()
        var start = 0
        while start < rows.count {
            let first = rows[start].sorted { $0.bounds.minX < $1.bounds.minX }
            guard first.count >= 3 else { start += 1; continue }
            var end = start + 1
            while end < rows.count, rows[end].count == first.count {
                let row = rows[end].sorted { $0.bounds.minX < $1.bounds.minX }
                guard rows[end - 1][0].bounds.midY - row[0].bounds.midY <= 3 * first[0].size,
                      zip(first, row).allSatisfy({ abs($0.bounds.minX - $1.bounds.minX) < first[0].size * 0.6 }) else { break }
                end += 1
            }
            if end - start >= 3 {
                let group = rows[start..<end].flatMap { $0 }
                cells.formUnion(group.map(\.range))
                tables.append(group.reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -4, dy: -4))
            }
            start = end
        }
        lines.removeAll { cells.contains($0.range) }
        return tables
    }

    private mutating func organizeRegions(_ images: [CGRect]) {
        let tables = extractTables()
        var equations: [CGRect] = []
        lines.removeAll { line in
            let math = line.text.contains { "∫∬∮∏∑√∂∇∞≠≤≥≈".contains($0) }
                || (line.text.contains("=") && line.text.contains { "+−-*/^²³×÷".contains($0) })
            guard math, line.text.count <= 120,
                  line.text.range(of: #"\p{L}{4,}|\p{L}+\s+\p{L}{2,}\s+\p{L}+"#, options: .regularExpression) == nil else { return false }
            equations.append(line.bounds.insetBy(dx: -6, dy: -max(4, line.size * 0.3)))
            return true
        }
        if !images.isEmpty || !equations.isEmpty || !tables.isEmpty {
            fallback = .complex
            guard !lines.isEmpty else { return }
            let ordered = (images + equations + tables).sorted { $0.maxY > $1.maxY }
            for (index, region) in ordered.enumerated() {
                guard bounds.contains(region), region.width >= 24, region.height >= 12,
                      index == 0 || ordered[index - 1].minY > region.maxY,
                      lines.allSatisfy({ $0.bounds.minY > region.maxY || $0.bounds.maxY < region.minY }) else { return }
            }
            imageRegions = ordered
            fallback = nil
        }
    }

    private static func framedRegions(_ page: PDFPage, bounds: CGRect) -> [CGRect]? {
        guard let source = page.pageRef, bounds.width >= 100, bounds.height >= 100,
              bounds.width <= 1200, bounds.height <= 1600 else { return nil }
        let width = Int(ceil(bounds.width * 2)), height = Int(ceil(bounds.height * 2))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let buffer = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        context.drawPDFPage(source)
        var regions: [CGRect] = []
        var start = 0, left = width, right = 0
        for row in 0...height {
            if row < height {
                let pixels = UnsafeBufferPointer(start: buffer.advanced(by: row * width), count: width)
                if let first = pixels.firstIndex(where: { $0 < 254 }), let last = pixels.lastIndex(where: { $0 < 254 }) {
                    left = min(left, first)
                    right = max(right, last)
                    continue
                }
            }
            if row - start > 90 {
                guard right - left > width / 2, row - start < height * 4 / 5 else { return nil }
                let rect = CGRect(x: bounds.minX + CGFloat(left) / 2, y: bounds.minY + CGFloat(height - row) / 2,
                                  width: CGFloat(right + 1 - left) / 2, height: CGFloat(row - start) / 2)
                regions.append(rect.insetBy(dx: -2, dy: -2).intersection(bounds))
            }
            start = row + 1
            left = width
            right = 0
        }
        return regions
    }

    private static func split(_ range: NSRange, text: NSString, page: PDFPage, size: CGFloat) -> [NSRange] {
        var start = range.location
        var previous: Int?
        var runs: [NSRange] = []
        for offset in range.location..<NSMaxRange(range) {
            if let scalar = UnicodeScalar(text.character(at: offset)), CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if let previous, offset > previous + 1 {
                let a = page.selection(for: NSRange(location: previous, length: 1))?.bounds(for: page) ?? page.characterBounds(at: previous)
                let b = page.selection(for: NSRange(location: offset, length: 1))?.bounds(for: page) ?? page.characterBounds(at: offset)
                if !a.isEmpty, !b.isEmpty, b.minX - a.maxX > size * 1.3 || b.minX - a.minX > size * 2.5 {
                    runs.append(NSRange(location: start, length: offset - start))
                    start = offset
                }
            }
            previous = offset
        }
        runs.append(NSRange(location: start, length: NSMaxRange(range) - start))
        return runs
    }

    private final class GraphicsScan {
        var transform = CGAffineTransform.identity
        var stack: [CGAffineTransform] = []
        var images: [CGRect] = []
        var unsupported = false
        var clipped = false

        static func state(_ info: UnsafeMutableRawPointer?) -> GraphicsScan? {
            info.map { Unmanaged<GraphicsScan>.fromOpaque($0).takeUnretainedValue() }
        }

        func concatenate(_ scanner: CGPDFScannerRef) {
            var values = [CGPDFReal](repeating: 0, count: 6)
            for index in values.indices.reversed() {
                guard CGPDFScannerPopNumber(scanner, &values[index]), values[index].isFinite else {
                    unsupported = true
                    return
                }
            }
            transform = CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3],
                                          tx: values[4], ty: values[5]).concatenating(transform)
        }

        func draw(_ scanner: CGPDFScannerRef) {
            var name: UnsafePointer<CChar>?
            var stream: CGPDFStreamRef?
            var subtype: UnsafePointer<CChar>?
            guard images.count < 64, CGPDFScannerPopName(scanner, &name), let name,
                  let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype,
                  String(cString: subtype) == "Image", transform.b == 0, transform.c == 0 else {
                unsupported = true
                return
            }
            images.append(CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform).standardized)
        }
    }

    private static func scanImages(_ page: PDFPage) -> [CGRect]? {
        guard let reference = page.pageRef, let operators = CGPDFOperatorTableCreate() else { return nil }
        defer { CGPDFOperatorTableRelease(operators) }
        for operation in ["BI", "sh", "S", "s", "B", "B*", "b", "b*", "c", "l"] {
            CGPDFOperatorTableSetCallback(operators, operation) { _, info in GraphicsScan.state(info)?.unsupported = true }
        }
        for operation in ["W", "W*", "f", "F", "f*"] {
            CGPDFOperatorTableSetCallback(operators, operation) { _, info in GraphicsScan.state(info)?.clipped = true }
        }
        CGPDFOperatorTableSetCallback(operators, "q") { _, info in
            guard let state = GraphicsScan.state(info), !state.unsupported else { return }
            guard state.stack.count < 128 else { state.unsupported = true; return }
            state.stack.append(state.transform)
        }
        CGPDFOperatorTableSetCallback(operators, "Q") { _, info in
            guard let state = GraphicsScan.state(info), !state.unsupported else { return }
            guard let saved = state.stack.popLast() else { state.unsupported = true; return }
            state.transform = saved
        }
        CGPDFOperatorTableSetCallback(operators, "cm") { scanner, info in
            GraphicsScan.state(info)?.concatenate(scanner)
        }
        CGPDFOperatorTableSetCallback(operators, "Do") { scanner, info in
            GraphicsScan.state(info)?.draw(scanner)
        }
        let state = GraphicsScan()
        let content = CGPDFContentStreamCreateWithPage(reference)
        defer { CGPDFContentStreamRelease(content) }
        let scanner = CGPDFScannerCreate(content, operators, Unmanaged.passUnretained(state).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        guard CGPDFScannerScan(scanner), !state.unsupported, state.stack.isEmpty,
              state.images.isEmpty || !state.clipped else { return nil }
        return state.images
    }
}
