import CoreText
import OSLog
import SwiftUI

@MainActor
private struct TextRun {
    let layout: BookLayout
    let range: Range<Int>
    let origin: CGFloat
}

@MainActor
private final class ReadingScrollView: UIScrollView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

struct EnlargedFigure: Identifiable {
    let id = UUID()
    let page: Int
    let region: CGRect
    let image: UIImage
}

struct FigureViewer: View {
    let figure: EnlargedFigure
    let engine: ReflowEngine
    let close: () -> Void
    @State private var detail: UIImage?
    @State private var reducedMemory = false

    var body: some View {
        ZoomableFigure(image: detail ?? figure.image, close: close)
            .task(id: reducedMemory) {
                guard !reducedMemory else { return }
                let image = try? await engine.renderFigure(page: figure.page, region: figure.region)
                if !Task.isCancelled && !reducedMemory { detail = image }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                reducedMemory = true
                detail = nil
            }
    }
}

private struct ZoomableFigure: UIViewRepresentable {
    let image: UIImage
    let close: () -> Void

    func makeUIView(context: Context) -> FigureScrollView {
        let scroll = FigureScrollView(image: image)
        scroll.close = close
        return scroll
    }

    func updateUIView(_ view: FigureScrollView, context: Context) {
        view.replaceImage(image)
    }
}

final class FigureScrollView: UIScrollView, UIScrollViewDelegate {
    private let picture: UIImageView
    private var fittedSize = CGSize.zero
    var close: (() -> Void)?

    init(image: UIImage) {
        picture = UIImageView(image: image)
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "Enlarged figure"
        addSubview(picture)
        contentSize = image.size
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(dismissFigure))
        swipe.direction = .down
        addGestureRecognizer(swipe)
        panGestureRecognizer.require(toFail: swipe)
    }

    required init?(coder: NSCoder) { nil }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UISwipeGestureRecognizer { return zoomScale <= minimumZoomScale + 0.001 }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != fittedSize, !bounds.isEmpty else { return }
        fittedSize = bounds.size
        let fit = min(bounds.width / picture.bounds.width, bounds.height / picture.bounds.height)
        maximumZoomScale = max(minimumZoomScale, fit * 6)
        minimumZoomScale = fit
        maximumZoomScale = fit * 6
        zoomScale = fit
        scrollViewDidZoom(self)
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    func replaceImage(_ image: UIImage) {
        if picture.image !== image { picture.image = image }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let x = max(0, (bounds.width - picture.frame.width) / 2)
        let y = max(0, (bounds.height - picture.frame.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    @objc private func dismissFigure() { close?() }
    @objc private func doubleTap(_ tap: UITapGestureRecognizer) {
        toggleZoom(at: tap.location(in: picture), animated: true)
    }

    func toggleZoom(at point: CGPoint, animated: Bool) {
        if zoomScale > minimumZoomScale + 0.001 {
            setZoomScale(minimumZoomScale, animated: animated)
        } else {
            let width = bounds.width / (minimumZoomScale * 3)
            let height = bounds.height / (minimumZoomScale * 3)
            zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: animated)
        }
    }
}

@MainActor
final class FigureLocator {
    weak var canvas: ReadingCanvas?

    func figure(at point: CGPoint, viewport: CGSize) -> EnlargedFigure? {
        guard let canvas else { return nil }
        let y = point.y - (viewport.height - canvas.bounds.height) / 2
        for run in canvas.runs {
            for index in run.range {
                let line = run.layout.lines[index]
                if (line.top...line.bottom).contains(y - run.origin), run.layout.page.blocks[line.block].role == .figure,
                   let region = run.layout.page.blocks[line.block].lines.first?.bounds,
                   abs(point.x - viewport.width / 2) <= (line.bottom - line.top) * region.width / region.height / 2,
                   let image = run.layout.figure(at: line.block) {
                    return EnlargedFigure(page: run.layout.page.index, region: region, image: image)
                }
            }
        }
        return nil
    }
}

@MainActor
final class ReadingCanvas: UIView {
    fileprivate static let logger = Logger(subsystem: "app.deepfolio.reader", category: "ReadingCanvas")
    fileprivate var runs: [TextRun] = []
    var ink = UIColor.label
    var paper = UIColor.systemBackground
    var grainOpacity: CGFloat = 0
    var increaseContrast = false
    var highlight: Passage?
    var marks: [Int: [Int: [NSRange]]] = [:]
    var selectBlock: ((ParagraphFocus.Key) -> Void)?

    @objc func selectPassage(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let y = gesture.location(in: self).y
        for run in runs {
            guard let index = run.range.first(where: {
                let line = run.layout.lines[$0]
                return (line.top...line.bottom).contains(y - run.origin)
            }) else { continue }
            let block = run.layout.lines[index].block
            guard run.layout.page.blocks[block].role != .figure else { return }
            selectBlock?(.init(page: run.layout.page.index, block: block))
            return
        }
    }
    var highlightColor = UIColor.systemYellow.withAlphaComponent(0.24)
    var focusTint = UIColor.systemYellow
    var focusPosition = ParagraphFocus.defaultFocusYFraction {
        didSet {
            if oldValue != focusPosition { activeFocusCenter = nil }
        }
    }
    var focusBoldness = ParagraphFocus.defaultFocusBoldness
    var focusBackgroundOpacity = ParagraphFocus.defaultFocusBackgroundOpacity
    var focusFontScale = ParagraphFocus.defaultFocusFontScale
    var cinematic = false

    private struct FocusFrame {
        let activation: CGFloat
        let weights: [ParagraphFocus.Key: CGFloat]
    }

    private var activeFocusCenter: ParagraphFocus.Key?
    private var currentFocusActivation: CGFloat = 0
    private var targetFocusActivation: CGFloat = 0
    private var animationStartFocusActivation: CGFloat = 0
    private var currentFocusWeights: [ParagraphFocus.Key: CGFloat] = [:]
    private var targetFocusWeights: [ParagraphFocus.Key: CGFloat] = [:]
    private var animationStartWeights: [ParagraphFocus.Key: CGFloat] = [:]
    private var inkSource: ParagraphFocus.Key?
    private var inkProgress: CGFloat = 1
    private var focusAnimationStartedAt: CFTimeInterval = 0
    private var focusDisplayLink: CADisplayLink?
    private var hasInitializedFocus = false
    private var lastDrawDiagnostic = ""

    private var focusGroup: ParagraphFocus.Group? {
        var candidates: [ParagraphFocus.Candidate] = []
        var candidateIndexes: [ParagraphFocus.Key: Int] = [:]
        for run in runs {
            for index in run.range {
                let line = run.layout.lines[index]
                let role = run.layout.page.blocks[line.block].role
                guard role != .heading, role != .figure else { continue }
                let top = run.origin + line.top
                let bottom = run.origin + line.bottom
                guard bottom > 0, top < bounds.height else { continue }
                let key = ParagraphFocus.Key(page: run.layout.page.index, block: line.block)
                if let candidateIndex = candidateIndexes[key] {
                    candidates[candidateIndex].top = min(candidates[candidateIndex].top, top)
                    candidates[candidateIndex].bottom = max(candidates[candidateIndex].bottom, bottom)
                } else {
                    candidateIndexes[key] = candidates.count
                    candidates.append(ParagraphFocus.Candidate(key: key, top: top, bottom: bottom))
                }
            }
        }
        let group = ParagraphFocus.group(centerY: bounds.height * focusPosition, candidates: candidates,
                                         previousCenter: activeFocusCenter, hysteresis: 12)
        activeFocusCenter = group?.center
        return group
    }

    private func focusFrame() -> FocusFrame {
        let group = focusGroup
        let nextWeights = ParagraphFocus.weights(for: group, cinematic: cinematic)
        let nextActivation: CGFloat = group == nil ? 0 : 1
        let now = CACurrentMediaTime()
        if !hasInitializedFocus {
            currentFocusActivation = nextActivation
            targetFocusActivation = nextActivation
            currentFocusWeights = nextWeights
            targetFocusWeights = nextWeights
            hasInitializedFocus = true
        } else if nextWeights != targetFocusWeights || nextActivation != targetFocusActivation {
            advanceFocusAnimation(at: now)
            inkSource = cinematic && group != nil && targetFocusWeights.count == 1 ? targetFocusWeights.keys.first : nil
            inkProgress = inkSource == nil ? 1 : 0
            targetFocusWeights = nextWeights
            targetFocusActivation = nextActivation
            animationStartWeights = currentFocusWeights
            animationStartFocusActivation = currentFocusActivation
            focusAnimationStartedAt = now
            if UIAccessibility.isReduceMotionEnabled {
                currentFocusWeights = nextWeights
                currentFocusActivation = nextActivation
                inkProgress = 1
                stopFocusDisplayLink()
            } else {
                startFocusDisplayLink()
            }
        }
        return FocusFrame(activation: currentFocusActivation, weights: currentFocusWeights)
    }

    private func advanceFocusAnimation(at time: CFTimeInterval) {
        let elapsed = max(time - focusAnimationStartedAt, 0)
        inkProgress = inkSource == nil ? 1 : min(elapsed / 0.65, 1)
        let progress = min(elapsed / ParagraphFocus.transitionDuration, 1)
        let eased = progress * progress * (3 - 2 * progress)
        currentFocusWeights = ParagraphFocus.interpolatedWeights(from: animationStartWeights,
                                                                  to: targetFocusWeights, progress: eased)
        currentFocusActivation = animationStartFocusActivation
            + (targetFocusActivation - animationStartFocusActivation) * eased
        if progress >= 1 && inkProgress >= 1 {
            currentFocusWeights = targetFocusWeights
            currentFocusActivation = targetFocusActivation
            animationStartWeights = [:]
            stopFocusDisplayLink()
        }
    }

    private func startFocusDisplayLink() {
        guard focusDisplayLink == nil else { return }
        let displayLink = CADisplayLink(target: self, selector: #selector(advanceFocus(_:)))
        focusDisplayLink = displayLink
        displayLink.add(to: .main, forMode: .common)
    }

    private func stopFocusDisplayLink() {
        focusDisplayLink?.invalidate()
        focusDisplayLink = nil
    }

    @objc private func advanceFocus(_ displayLink: CADisplayLink) {
        advanceFocusAnimation(at: displayLink.timestamp)
        setNeedsDisplay()
    }

    private func fittedLine(for line: BookLayout.Line, strength: CGFloat, activation: CGFloat) -> ParagraphFocus.FittedLine {
        let width = CGFloat(CTLineGetTypographicBounds(line.drawing, nil, nil, nil))
        return ParagraphFocus.fittedLine(lineWidth: width, idealCenterX: line.indent + width / 2,
                                         boundsWidth: bounds.width,
                                         requested: ParagraphFocus.scale(for: strength, activation: activation,
                                                                         focusedSize: focusFontScale))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsDisplay()
    }

    func word(at point: CGPoint) -> String? {
        let frame = focusFrame()
        for run in runs {
            for index in run.range {
                let line = run.layout.lines[index]
                let top = run.origin + line.top
                let bottom = run.origin + line.bottom
                guard point.y >= top, point.y <= bottom else { continue }
                guard run.layout.page.blocks[line.block].role != .figure else { return nil }
                let width = CGFloat(CTLineGetTypographicBounds(line.drawing, nil, nil, nil))
                let key = ParagraphFocus.Key(page: run.layout.page.index, block: line.block)
                let strength = frame.weights[key] ?? 0
                let fitted = fittedLine(for: line, strength: strength, activation: frame.activation)
                let x = (point.x - fitted.centerX) / fitted.scale + width / 2
                guard x >= 0, x <= width else { return nil }
                let position = CTLineGetStringIndexForPosition(line.drawing, CGPoint(x: x, y: 0))
                guard position != kCFNotFound, position >= line.offset else { return nil }
                return WordLookup.word(in: line.text, at: position - line.offset)
            }
        }
        return nil
    }

    private func drawInk(in rect: CGRect, from source: ParagraphFocus.Key, to target: ParagraphFocus.Key,
                         context: CGContext) {
        let front = ParagraphFocus.inkFront(in: rect, from: source, to: target, progress: inkProgress)
        let colors = [focusBackgroundOpacity, focusBackgroundOpacity * 1.65, 0].map {
            focusTint.withAlphaComponent($0).cgColor
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                        locations: [0, 0.52, 1]) else { return }
        context.saveGState()
        UIBezierPath(roundedRect: rect, cornerRadius: 10).addClip()
        context.drawLinearGradient(gradient, start: front.start, end: front.end, options: .drawsBeforeStartLocation)
        context.restoreGState()
    }

    private func drawFocusBackgrounds(_ frame: FocusFrame, in context: CGContext) {
        guard focusBackgroundOpacity > 0 else { return }
        for run in runs {
            var order: [ParagraphFocus.Key] = []
            var rectangles: [ParagraphFocus.Key: CGRect] = [:]
            for index in run.range {
                let line = run.layout.lines[index]
                let top = run.origin + line.top
                let bottom = run.origin + line.bottom
                guard bottom > 0, top < bounds.height else { continue }
                let key = ParagraphFocus.Key(page: run.layout.page.index, block: line.block)
                let baseRect = CGRect(x: 4, y: top, width: max(0, bounds.width - 8), height: bottom - top)
                let strength = frame.weights[key] ?? 0
                let scale = ParagraphFocus.scale(for: strength, activation: frame.activation,
                                                 focusedSize: focusFontScale)
                let lineRect = ParagraphFocus.scaledLineRect(baseRect, baseline: run.origin + line.baseline,
                                                             scale: scale).insetBy(dx: 0, dy: -4)
                if let existing = rectangles[key] {
                    rectangles[key] = existing.union(lineRect)
                } else {
                    order.append(key)
                    rectangles[key] = lineRect
                }
            }
            for key in order {
                let strength = frame.weights[key] ?? 0
                let opacity = ParagraphFocus.backgroundOpacity(for: strength, maximumOpacity: focusBackgroundOpacity)
                guard let rect = rectangles[key] else { continue }
                if cinematic, key == activeFocusCenter, let source = inkSource, inkProgress < 1 {
                    drawInk(in: rect, from: source, to: key, context: context)
                    continue
                }
                guard opacity > 0 else { continue }
                focusTint.withAlphaComponent(opacity).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 10).fill()
            }
        }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else {
            Self.logger.error("Reflow canvas draw aborted: no graphics context width=\(self.bounds.width, privacy: .public) height=\(self.bounds.height, privacy: .public)")
            return
        }
        let frame = focusFrame()
        let cinematicDimming = cinematic ? ParagraphFocus.cinematicDimming(
            ink: ink.resolvedColor(with: traitCollection), paper: paper.resolvedColor(with: traitCollection),
            grainOpacity: grainOpacity, increaseContrast: increaseContrast
        ) : 0
        var drawnLineCount = 0
        drawFocusBackgrounds(frame, in: context)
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
        var elements: [UIAccessibilityElement] = []
        for run in runs {
            var lastBlock: Int?
            for index in run.range {
                let line = run.layout.lines[index]
                let top = run.origin + line.top
                if top >= bounds.height { break }
                if run.origin + line.bottom <= 0 { continue }
                if let image = run.layout.figure(at: line.block), let bitmap = image.cgImage {
                    let height = line.bottom - line.top
                    let width = height * image.size.width / image.size.height
                    let x = (bounds.width - width) / 2
                    context.draw(bitmap, in: CGRect(x: x, y: bounds.height - top - height, width: width, height: height))
                    let element = UIAccessibilityElement(accessibilityContainer: self)
                    element.accessibilityLabel = "Source figure, page \(run.layout.page.index + 1)"
                    element.accessibilityTraits = .image
                    element.accessibilityFrameInContainerSpace = CGRect(x: x, y: top, width: width, height: height)
                    elements.append(element)
                    drawnLineCount += 1
                    lastBlock = nil
                    continue
                }
                let width = CGFloat(CTLineGetTypographicBounds(line.drawing, nil, nil, nil))
                let key = ParagraphFocus.Key(page: run.layout.page.index, block: line.block)
                let strength = frame.weights[key] ?? 0
                let fitted = fittedLine(for: line, strength: strength, activation: frame.activation)
                context.saveGState()
                context.translateBy(x: fitted.centerX, y: bounds.height - run.origin - line.baseline)
                context.scaleBy(x: fitted.scale,
                                y: ParagraphFocus.scale(for: strength, activation: frame.activation,
                                                        focusedSize: focusFontScale))
                for range in marks[key.page]?[key.block] ?? [] {
                    let hit = NSIntersectionRange(range, NSRange(location: line.offset, length: line.text.utf16.count))
                    guard hit.length > 0 else { continue }
                    let x1 = CTLineGetOffsetForStringIndex(line.drawing, hit.location, nil)
                    let x2 = CTLineGetOffsetForStringIndex(line.drawing, NSMaxRange(hit), nil)
                    let rect = CGRect(x: min(x1, x2) - width / 2, y: line.baseline - line.bottom + 2,
                                      width: abs(x2 - x1), height: line.bottom - line.top - 4)
                    context.setFillColor(UIColor.systemYellow.withAlphaComponent(0.18).cgColor)
                    context.fill(rect)
                    context.setFillColor(UIColor.systemOrange.cgColor)
                    context.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1.5))
                }
                let textInk = ParagraphFocus.emphasizedInk(from: ink, strength: strength, boldness: focusBoldness)
                if cinematic {
                    context.setAlpha(ParagraphFocus.cinematicOpacity(
                        dimming: cinematicDimming, activation: frame.activation, strength: strength,
                        isHeading: run.layout.page.blocks[line.block].role == .heading
                    ))
                }
                textInk.setFill()
                let strokeWidth = ParagraphFocus.strokeWidth(for: strength, boldness: focusBoldness)
                if strokeWidth > 0 {
                    textInk.setStroke()
                    context.setLineWidth(strokeWidth)
                    context.setTextDrawingMode(.fillStroke)
                } else {
                    context.setTextDrawingMode(.fill)
                }
                context.textPosition = CGPoint(x: -width / 2, y: 0)
                CTLineDraw(line.drawing, context)
                drawnLineCount += 1
                context.restoreGState()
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
        let runSummary = runs.map { "\($0.layout.page.index):\($0.range.count)/\($0.layout.lines.count)" }.joined(separator: ",")
        let state = drawnLineCount == 0 ? "empty" : "rendered"
        let diagnostic = "\(Int(bounds.width))x\(Int(bounds.height))|\(runSummary)|\(state)"
        if diagnostic != lastDrawDiagnostic {
            lastDrawDiagnostic = diagnostic
            if drawnLineCount == 0 {
                Self.logger.error("Reflow canvas drew no visible lines bounds=\(self.bounds.width, privacy: .public)x\(self.bounds.height, privacy: .public) runs=\(runSummary, privacy: .public)")
            } else {
                Self.logger.notice("Reflow canvas drew lines=\(drawnLineCount, privacy: .public) bounds=\(self.bounds.width, privacy: .public)x\(self.bounds.height, privacy: .public) runs=\(runSummary, privacy: .public) inkAlpha=\(self.ink.cgColor.alpha, privacy: .public)")
            }
        }
    }
}

struct PagedText: UIViewRepresentable {
    let layout: BookLayout
    let sheet: Int
    let ink: Color
    let paper: Color
    let grainOpacity: Double
    let increaseContrast: Bool
    let highlight: Passage?
    let highlightColor: Color
    let focusTint: Color
    let focusPosition: Double
    let focusBoldness: Double
    let focusBackgroundOpacity: Double
    let focusFontScale: Double
    let cinematic: Bool

    var figures: FigureLocator? = nil
    var highlights: [BookHighlight] = []
    var selectBlock: ((ParagraphFocus.Key) -> Void)? = nil

    func makeUIView(context: Context) -> ReadingCanvas {
        let view = ReadingCanvas()
        if selectBlock != nil {
            view.addGestureRecognizer(UILongPressGestureRecognizer(target: view, action: #selector(ReadingCanvas.selectPassage(_:))))
        }
        view.isOpaque = false
        view.contentMode = .redraw
        return view
    }

    func updateUIView(_ view: ReadingCanvas, context: Context) {
        guard layout.sheets.indices.contains(sheet) else {
            ReadingCanvas.logger.error("Paged reflow update has invalid sheet page=\(layout.page.index, privacy: .public) sheet=\(sheet, privacy: .public) sheetCount=\(layout.sheets.count, privacy: .public) layoutLines=\(layout.lines.count, privacy: .public)")
            view.runs = []
            view.setNeedsDisplay()
            return
        }
        let range = layout.sheets[sheet]
        guard !range.isEmpty, layout.lines.indices.contains(range.lowerBound) else {
            ReadingCanvas.logger.error("Paged reflow update has empty line range page=\(layout.page.index, privacy: .public) sheet=\(sheet, privacy: .public) rangeStart=\(range.lowerBound, privacy: .public) rangeEnd=\(range.upperBound, privacy: .public) layoutLines=\(layout.lines.count, privacy: .public)")
            view.runs = []
            view.setNeedsDisplay()
            return
        }
        view.runs = [TextRun(layout: layout, range: range, origin: -layout.lines[range.lowerBound].top)]
        ReadingCanvas.logger.notice("Paged reflow update page=\(layout.page.index, privacy: .public) sheet=\(sheet, privacy: .public) rangeStart=\(range.lowerBound, privacy: .public) rangeEnd=\(range.upperBound, privacy: .public) layoutLines=\(layout.lines.count, privacy: .public) canvasWidth=\(view.bounds.width, privacy: .public) canvasHeight=\(view.bounds.height, privacy: .public)")
        figures?.canvas = view
        view.selectBlock = selectBlock
        view.marks = [layout.page.index: layout.highlightRanges(highlights)]
        view.ink = UIColor(ink)
        view.paper = UIColor(paper)
        view.grainOpacity = CGFloat(grainOpacity)
        view.increaseContrast = increaseContrast
        view.highlight = highlight
        view.highlightColor = UIColor(highlightColor)
        view.focusTint = UIColor(focusTint)
        view.focusPosition = CGFloat(focusPosition)
        view.focusBoldness = CGFloat(focusBoldness)
        view.focusBackgroundOpacity = CGFloat(focusBackgroundOpacity)
        view.focusFontScale = CGFloat(focusFontScale)
        view.cinematic = cinematic
        view.setNeedsDisplay()
    }
}

struct ContinuousText: UIViewRepresentable {
    let layouts: [Int: BookLayout]
    let size: CGSize
    let position: ReadingPosition
    let ink: Color
    let paper: Color
    let grainOpacity: Double
    let increaseContrast: Bool
    let highlight: Passage?
    let highlightColor: Color
    let focusTint: Color
    let focusPosition: Double
    let focusBoldness: Double
    let focusBackgroundOpacity: Double
    let focusFontScale: Double
    let cinematic: Bool
    let onRead: (Passage) -> Void
    let onLookup: (String) -> Void
    let figures: FigureLocator
    let highlights: [BookHighlight]
    let selectBlock: ((ParagraphFocus.Key) -> Void)?

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = ReadingScrollView(frame: CGRect(origin: .zero, size: size))
        let coordinator = context.coordinator
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.accessibilityIdentifier = "continuous"
        scroll.delegate = coordinator
        scroll.showsVerticalScrollIndicator = false
        scroll.addSubview(coordinator.canvas)
        if selectBlock != nil {
            scroll.addGestureRecognizer(UILongPressGestureRecognizer(target: coordinator.canvas, action: #selector(ReadingCanvas.selectPassage(_:))))
        }
        scroll.onLayout = { [weak coordinator, weak scroll] in
            guard let scroll else { return }
            coordinator?.layoutChanged(scroll)
        }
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
        private var lastPaintDiagnostic = ""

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
            guard let layout = reader.layouts[page] else {
                ReadingCanvas.logger.debug("Continuous reflow update waiting for layout page=\(page, privacy: .public) availableLayouts=\(reader.layouts.count, privacy: .public)")
                return
            }
            updating = true
            defer { updating = false }
            scrollView = scroll
            updateAnchor = reader.onRead
            updateLookup = reader.onLookup
            reader.figures.canvas = canvas
            canvas.selectBlock = reader.selectBlock
            canvas.marks = reader.layouts.mapValues { $0.highlightRanges(reader.highlights) }
            canvas.ink = UIColor(reader.ink)
            canvas.paper = UIColor(reader.paper)
            canvas.grainOpacity = CGFloat(reader.grainOpacity)
            canvas.increaseContrast = reader.increaseContrast
            canvas.highlight = reader.highlight
            canvas.highlightColor = UIColor(reader.highlightColor)
            canvas.focusTint = UIColor(reader.focusTint)
            canvas.focusPosition = CGFloat(reader.focusPosition)
            canvas.focusBoldness = CGFloat(reader.focusBoldness)
            canvas.focusBackgroundOpacity = CGFloat(reader.focusBackgroundOpacity)
            canvas.focusFontScale = CGFloat(reader.focusFontScale)
            canvas.cinematic = reader.cinematic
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
            guard let selected = runs.first(where: { $0.layout === layout }), let last = runs.last else {
                ReadingCanvas.logger.error("Continuous reflow update has no selected run page=\(page, privacy: .public) layoutLines=\(layout.lines.count, privacy: .public) availableLayouts=\(reader.layouts.count, privacy: .public) assembledRuns=\(self.runs.count, privacy: .public)")
                return
            }
            let target = reader.position.anchor.flatMap { layout.lineIndex(for: $0) } ?? 0
            let height = last.origin + max(last.layout.height, reader.size.height)
            let restored = min(selected.origin + layout.lines[target].top, height - reader.size.height)
            let top = preserve ? selected.origin + offset : restored
            let size = CGSize(width: reader.size.width, height: height)
            if scroll.contentSize != size { scroll.contentSize = size }
            if abs(scroll.contentOffset.y - top) > 0.1 { scroll.contentOffset.y = top }
            reported = reader.position.anchor
            current = layout
            ReadingCanvas.logger.notice("Continuous reflow update page=\(page, privacy: .public) layoutLines=\(layout.lines.count, privacy: .public) runCount=\(self.runs.count, privacy: .public) targetLine=\(target, privacy: .public) viewportWidth=\(reader.size.width, privacy: .public) viewportHeight=\(reader.size.height, privacy: .public) contentHeight=\(height, privacy: .public) offset=\(top, privacy: .public)")
            paint(scroll)
        }

        func layoutChanged(_ scroll: UIScrollView) {
            guard !runs.isEmpty, scroll.bounds.width > 0, scroll.bounds.height > 0,
                  canvas.frame != scroll.bounds else { return }
            paint(scroll)
        }

        private func paint(_ scroll: UIScrollView) {
            guard scroll.bounds.width > 0, scroll.bounds.height > 0 else {
                let diagnostic = "\(Int(scroll.bounds.width))x\(Int(scroll.bounds.height))"
                if diagnostic != lastPaintDiagnostic {
                    lastPaintDiagnostic = diagnostic
                    ReadingCanvas.logger.debug("Continuous reflow paint deferred until layout bounds are nonzero bounds=\(scroll.bounds.width, privacy: .public)x\(scroll.bounds.height, privacy: .public)")
                }
                return
            }
            lastPaintDiagnostic = ""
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
