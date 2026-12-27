import CoreText
import SwiftUI

@MainActor
private struct TextRun {
    let layout: BookLayout
    let range: Range<Int>
    let origin: CGFloat
}

@MainActor
final class ReadingCanvas: UIView {
    fileprivate var runs: [TextRun] = []
    var ink = UIColor.label
    var highlight: Passage?
    var highlightColor = UIColor.systemYellow.withAlphaComponent(0.24)

    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsDisplay()
    }

    func word(at point: CGPoint) -> String? {
        for run in runs {
            for index in run.range {
                let line = run.layout.lines[index]
                let top = run.origin + line.top
                let bottom = run.origin + line.bottom
                guard point.y >= top, point.y <= bottom else { continue }
                let x = point.x - line.indent
                guard x >= 0 else { return nil }
                let position = CTLineGetStringIndexForPosition(line.drawing, CGPoint(x: x, y: 0))
                guard position != kCFNotFound, position >= line.offset else { return nil }
                return WordLookup.word(in: line.text, at: position - line.offset)
            }
        }
        return nil
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        if let highlight, let run = runs.first(where: { $0.layout.page.index == highlight.page }),
           let index = run.layout.lineIndex(for: highlight), run.range.contains(index) {
            let line = run.layout.lines[index]
            let box = CGRect(x: 5, y: run.origin + line.top, width: max(0, bounds.width - 10),
                              height: line.bottom - line.top)
            highlightColor.setFill()
            UIBezierPath(roundedRect: box, cornerRadius: 5).fill()
        }
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        ink.setFill()
        var elements: [UIAccessibilityElement] = []
        for run in runs {
            var lastBlock: Int?
            for index in run.range {
                let line = run.layout.lines[index]
                let top = run.origin + line.top
                if top >= bounds.height { break }
                if run.origin + line.bottom <= 0 { continue }
                context.textPosition = CGPoint(x: line.indent, y: bounds.height - run.origin - line.baseline)
                CTLineDraw(line.drawing, context)
                let area = CGRect(x: 0, y: top, width: bounds.width, height: line.bottom - line.top)
                if lastBlock == line.block, let element = elements.last {
                    element.accessibilityLabel = (element.accessibilityLabel ?? "") + line.text
                    element.accessibilityFrameInContainerSpace = element.accessibilityFrameInContainerSpace.union(area)
                } else {
                    let element = UIAccessibilityElement(accessibilityContainer: self)
                    element.accessibilityLabel = line.text
                    element.accessibilityTraits = .staticText
                    if run.layout.page.blocks[line.block].role == .heading {
                        element.accessibilityTraits.insert(.header)
                    }
                    element.accessibilityFrameInContainerSpace = area
                    elements.append(element)
                    lastBlock = line.block
                }
            }
        }
        for element in elements {
            element.accessibilityLabel = element.accessibilityLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        accessibilityElements = elements
    }
}

struct PagedText: UIViewRepresentable {
    let layout: BookLayout
    let sheet: Int
    let ink: Color
    let highlight: Passage?
    let highlightColor: Color

    func makeUIView(context: Context) -> ReadingCanvas {
        let view = ReadingCanvas()
        view.isOpaque = false
        view.contentMode = .redraw
        return view
    }

    func updateUIView(_ view: ReadingCanvas, context: Context) {
        let range = layout.sheets[sheet]
        view.runs = [TextRun(layout: layout, range: range, origin: -layout.lines[range.lowerBound].top)]
        view.ink = UIColor(ink)
        view.highlight = highlight
        view.highlightColor = UIColor(highlightColor)
        view.setNeedsDisplay()
    }
}

struct ContinuousText: UIViewRepresentable {
    let layouts: [Int: BookLayout]
    let size: CGSize
    let position: ReadingPosition
    let ink: Color
    let highlight: Passage?
    let highlightColor: Color
    let onRead: (Passage) -> Void
    let onLookup: (String) -> Void

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView(frame: CGRect(origin: .zero, size: size))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.accessibilityIdentifier = "continuous"
        scroll.delegate = context.coordinator
        scroll.showsVerticalScrollIndicator = false
        scroll.addSubview(context.coordinator.canvas)
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.update(scroll, reader: self)
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let canvas = ReadingCanvas()
        private var runs: [TextRun] = []
        private var reported: Passage?
        private var current: BookLayout?
        private var updateAnchor: ((Passage) -> Void)?
        private var updateLookup: ((String) -> Void)?
        private weak var scrollView: UIScrollView?
        private var updating = false

        override init() {
            super.init()
            canvas.isOpaque = false
            canvas.isUserInteractionEnabled = false
        }

        @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            guard let scroll = scrollView else { return }
            let point = recognizer.location(in: scroll)
            if let word = canvas.word(at: point) { updateLookup?(word) }
        }

        func update(_ scroll: UIScrollView, reader: ContinuousText) {
            let page = reader.position.page
            guard let layout = reader.layouts[page] else { return }
            updating = true
            defer { updating = false }
            scrollView = scroll
            updateAnchor = reader.onRead
            updateLookup = reader.onLookup
            canvas.ink = UIColor(reader.ink)
            canvas.highlight = reader.highlight
            canvas.highlightColor = UIColor(reader.highlightColor)
            let old = runs.first { $0.layout === layout }
            let offset = scroll.contentOffset.y - (old?.origin ?? 0)
            let preserve = old != nil && reported == reader.position.anchor
                && (current === layout || reported?.page == page)
            runs = []
            var origin: CGFloat = 0
            for number in (page - 1)...(page + 1) {
                guard let part = reader.layouts[number], !part.lines.isEmpty else { continue }
                runs.append(TextRun(layout: part, range: part.lines.indices, origin: origin))
                origin += part.height + 28
            }
            guard let selected = runs.first(where: { $0.layout === layout }), let last = runs.last else { return }
            let target = reader.position.anchor.flatMap { layout.lineIndex(for: $0) } ?? 0
            let height = last.origin + max(last.layout.height, reader.size.height)
            let restored = min(selected.origin + layout.lines[target].top, height - reader.size.height)
            let top = preserve ? selected.origin + offset : restored
            let size = CGSize(width: reader.size.width, height: height)
            if scroll.contentSize != size { scroll.contentSize = size }
            if abs(scroll.contentOffset.y - top) > 0.1 { scroll.contentOffset.y = top }
            reported = reader.position.anchor
            current = layout
            paint(scroll)
        }

        private func paint(_ scroll: UIScrollView) {
            canvas.frame = scroll.bounds
            canvas.runs = runs.map {
                TextRun(layout: $0.layout, range: $0.range, origin: $0.origin - scroll.contentOffset.y)
            }
            canvas.setNeedsDisplay()
        }

        func scrollViewDidScroll(_ scroll: UIScrollView) {
            guard !updating else { return }
            paint(scroll)
            guard scroll.isDragging || scroll.isDecelerating || scroll.isTracking,
                  let run = runs.last(where: { $0.origin <= scroll.contentOffset.y + 1 }) ?? runs.first else { return }
            let offset = scroll.contentOffset.y - run.origin
            let line = run.layout.lines.lastIndex(where: { $0.top <= offset + 1 }) ?? 0
            let anchor = run.layout.anchor(at: line)
            if anchor != reported {
                reported = anchor
                updateAnchor?(anchor)
            }
        }
    }
}
