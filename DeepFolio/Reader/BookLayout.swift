import Combine
import CoreText
import UIKit

struct Typography: Codable, Equatable {
    var points: CGFloat = 20
    var spacing: CGFloat = 1.45
    var margin: CGFloat = 24
    var face = Face.georgia
    var letterSpacing: CGFloat = 0
    var wordSpacing: CGFloat = 0
    var paragraphSpacing: CGFloat = 0.55

    enum Face: String, Codable, CaseIterable {
        case georgia = "Georgia", palatino = "Palatino", newYork = "New York", charter = "Charter"
        case avenir = "Avenir", baskerville = "Baskerville"

        @MainActor func font(size: CGFloat, bold: Bool) -> UIFont {
            let system = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            if self == .newYork, let descriptor = system.fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: descriptor, size: size)
            }
            let name = switch self {
            case .palatino: bold ? "Palatino-Bold" : "Palatino-Roman"
            case .charter: bold ? "Charter-Bold" : "Charter-Roman"
            case .avenir: bold ? "Avenir-Heavy" : "Avenir-Book"
            default: rawValue + (bold ? "-Bold" : "")
            }
            return UIFont(name: name, size: size) ?? system
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decodeIfPresent(CGFloat.self, forKey: .points) ?? points
        spacing = try c.decodeIfPresent(CGFloat.self, forKey: .spacing) ?? spacing
        margin = try c.decodeIfPresent(CGFloat.self, forKey: .margin) ?? margin
        face = try c.decodeIfPresent(Face.self, forKey: .face) ?? face
        letterSpacing = try c.decodeIfPresent(CGFloat.self, forKey: .letterSpacing) ?? letterSpacing
        wordSpacing = try c.decodeIfPresent(CGFloat.self, forKey: .wordSpacing) ?? wordSpacing
        paragraphSpacing = try c.decodeIfPresent(CGFloat.self, forKey: .paragraphSpacing) ?? paragraphSpacing
    }
}

enum ParagraphFocus {
    struct Key: Hashable {
        let page: Int
        let block: Int
    }

    struct Candidate {
        let key: Key
        var top: CGFloat
        var bottom: CGFloat
    }

    struct Group: Equatable {
        let center: Key
        let neighbors: Set<Key>
    }

    struct FittedLine: Equatable {
        let scale: CGFloat
        let centerX: CGFloat
    }

    enum Level {
        case center, neighbor, context, none
    }

    static func selected(centerY: CGFloat, candidates: [Candidate]) -> Key? {
        candidates.min {
            abs(($0.top + $0.bottom) / 2 - centerY) < abs(($1.top + $1.bottom) / 2 - centerY)
        }?.key
    }

    static func group(centerY: CGFloat, candidates: [Candidate], previousCenter: Key? = nil,
                      hysteresis: CGFloat = 0) -> Group? {
        guard let nearest = selected(centerY: centerY, candidates: candidates),
              let nearestCandidate = candidates.first(where: { $0.key == nearest }) else { return nil }
        var center = nearest
        if let previousCenter, let previousCandidate = candidates.first(where: { $0.key == previousCenter }) {
            let previousDistance = abs((previousCandidate.top + previousCandidate.bottom) / 2 - centerY)
            let nearestDistance = abs((nearestCandidate.top + nearestCandidate.bottom) / 2 - centerY)
            if previousDistance <= nearestDistance + hysteresis { center = previousCenter }
        }
        guard let index = candidates.firstIndex(where: { $0.key == center }) else { return nil }
        var neighbors: Set<Key> = []
        if candidates.indices.contains(index - 1) { neighbors.insert(candidates[index - 1].key) }
        if candidates.indices.contains(index + 1) { neighbors.insert(candidates[index + 1].key) }
        return Group(center: center, neighbors: neighbors)
    }

    static let strokeWidth: CGFloat = 0.22
    static let neighborStrokeWidth: CGFloat = 0.12
    static let lineHeightScale: CGFloat = 1.05
    static let neighborWeight: CGFloat = 0.625
    static let transitionDuration: TimeInterval = 0.22
    static let defaultFocusYFraction: CGFloat = 0.4
    static let defaultFocusBoldness: CGFloat = 1
    static let defaultFocusBackgroundOpacity: CGFloat = 0.14
    static let defaultFocusFontScale: CGFloat = 1.05

    static func weights(for group: Group?, cinematic: Bool = false) -> [Key: CGFloat] {
        guard let group else { return [:] }
        if cinematic { return [group.center: 1] }
        var result: [Key: CGFloat] = [group.center: 1]
        for key in group.neighbors { result[key] = neighborWeight }
        return result
    }

    static func interpolatedWeights(from: [Key: CGFloat], to: [Key: CGFloat], progress: CGFloat) -> [Key: CGFloat] {
        let amount = min(max(progress, 0), 1)
        let keys = Set(from.keys).union(to.keys)
        return Dictionary(uniqueKeysWithValues: keys.map { key in
            let start = from[key] ?? 0
            let end = to[key] ?? 0
            return (key, start + (end - start) * amount)
        })
    }

    static func scale(for strength: CGFloat, activation: CGFloat,
                      focusedSize: CGFloat = defaultFocusFontScale) -> CGFloat {
        let focus = min(max(activation, 0), 1)
        let emphasis = min(max(strength, 0), 1)
        let size = min(max(focusedSize, 1), 1.35)
        return 1 + focus * (-0.03 + emphasis * (size - 0.97))
    }

    static func inkFront(in rect: CGRect, from previous: Key, to current: Key,
                         progress: CGFloat) -> (start: CGPoint, end: CGPoint) {
        let down = (previous.page, previous.block) < (current.page, current.block)
        let feather = min(32, rect.height * 0.32)
        let distance = (rect.height + feather) * min(max(progress, 0), 1)
        let y = down ? rect.minY + distance : rect.maxY - distance
        return (CGPoint(x: rect.midX, y: y + (down ? -feather : feather)), CGPoint(x: rect.midX, y: y))
    }

    static func scaledLineRect(_ rect: CGRect, baseline: CGFloat, scale: CGFloat) -> CGRect {
        let factor = max(0.01, scale)
        let top = baseline - (baseline - rect.minY) * factor
        let bottom = baseline + (rect.maxY - baseline) * factor
        return CGRect(x: rect.minX, y: top, width: rect.width, height: bottom - top)
    }

    static func strokeWidth(for strength: CGFloat, boldness: CGFloat = defaultFocusBoldness) -> CGFloat {
        strokeWidth * min(max(strength, 0), 1) * min(max(boldness, 0), 2)
    }

    static func backgroundOpacity(for strength: CGFloat,
                                  maximumOpacity: CGFloat = defaultFocusBackgroundOpacity) -> CGFloat {
        min(max(maximumOpacity, 0), 0.3) * min(max(strength, 0), 1)
    }

    static func level(for key: Key, group: Group?) -> Level {
        guard let group else { return .none }
        if key == group.center { return .center }
        return group.neighbors.contains(key) ? .neighbor : .context
    }

    static func scale(for level: Level) -> CGFloat {
        switch level {
        case .center: 1.05
        case .neighbor: 1.02
        case .context: 0.97
        case .none: 1
        }
    }

    static func scale(isFocused: Bool) -> CGFloat {
        scale(for: isFocused ? .center : .context)
    }

    static func strokeWidth(for level: Level) -> CGFloat {
        switch level {
        case .center: strokeWidth
        case .neighbor: neighborStrokeWidth
        case .context, .none: 0
        }
    }

    static func emphasizedInk(from color: UIColor) -> UIColor {
        emphasizedInk(from: color, level: .center)
    }

    static func emphasizedInk(from color: UIColor, level: Level) -> UIColor {
        switch level {
        case .center: emphasizedInk(from: color, strength: 1)
        case .neighbor: emphasizedInk(from: color, strength: 0.5)
        case .context, .none: color
        }
    }

    static func emphasizedInk(from color: UIColor, strength: CGFloat,
                              boldness: CGFloat = defaultFocusBoldness) -> UIColor {
        let amount = min(max(strength, 0), 1) * min(max(boldness, 0), 2)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return color }
        let factor = 1 - 0.08 * amount
        return UIColor(red: red * factor, green: green * factor, blue: blue * factor, alpha: alpha)
    }

    // Cap the extra cinematic fade against the actual chosen paper and ink, rather
    // than applying a fixed alpha on top of the user's Text contrast setting.
    static func cinematicDimming(ink: UIColor, paper: UIColor, grainOpacity: CGFloat,
                                 increaseContrast: Bool) -> CGFloat {
        guard let ink = ContrastRGB(ink), let paper = ContrastRGB(paper) else { return 0 }
        let preferred: CGFloat = increaseContrast ? 0.35 : 0.62
        let target: CGFloat = increaseContrast ? 7 : 4.5
        let grain = min(max(grainOpacity, 0), 1)
        // The grain is a translucent grayscale image. Check both extremes as
        // well as the flat paper, so it cannot consume the contrast budget.
        let backgrounds = [paper, paper.mixed(with: .black, amount: grain),
                           paper.mixed(with: .white, amount: grain)]
        let maximum = backgrounds.map { background -> CGFloat in
            func ratio(at dimming: CGFloat) -> CGFloat {
                ink.mixed(with: background, amount: dimming).contrast(against: background)
            }
            // Respect an intentionally low-contrast preset: do not rewrite the
            // ink selection, but do not dim it further if it is already below target.
            guard ratio(at: 0) >= target else { return 0 }
            if ratio(at: preferred) >= target { return preferred }
            var low: CGFloat = 0
            var high = preferred
            for _ in 0..<16 {
                let middle = (low + high) / 2
                if ratio(at: middle) >= target { low = middle } else { high = middle }
            }
            return low
        }.min() ?? 0
        return maximum
    }

    static func cinematicOpacity(dimming: CGFloat, activation: CGFloat, strength: CGFloat,
                                 isHeading: Bool) -> CGFloat {
        // Headings never participate in focus selection, so keep them legible.
        if isHeading { return 1 }
        return 1 - dimming * max(0, activation - strength)
    }

    private struct ContrastRGB {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat

        static let black = ContrastRGB(red: 0, green: 0, blue: 0)
        static let white = ContrastRGB(red: 1, green: 1, blue: 1)

        init(red: CGFloat, green: CGFloat, blue: CGFloat) {
            self.red = min(max(red, 0), 1)
            self.green = min(max(green, 0), 1)
            self.blue = min(max(blue, 0), 1)
        }

        init?(_ color: UIColor) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard color.getRed(&r, green: &g, blue: &b, alpha: &a), a == 1 else { return nil }
            self.init(red: r, green: g, blue: b)
        }

        func mixed(with other: Self, amount: CGFloat) -> Self {
            Self(red: red + (other.red - red) * amount,
                 green: green + (other.green - green) * amount,
                 blue: blue + (other.blue - blue) * amount)
        }

        private var luminance: CGFloat {
            func linear(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        func contrast(against other: Self) -> CGFloat {
            let a = luminance, b = other.luminance
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
    }

    static func fittedLine(lineWidth: CGFloat, idealCenterX: CGFloat, boundsWidth: CGFloat,
                           requested: CGFloat, inset: CGFloat = 4) -> FittedLine {
        guard lineWidth > 0 else { return FittedLine(scale: 1, centerX: idealCenterX) }
        let scale = min(requested, max(0.01, (boundsWidth - inset * 2) / lineWidth))
        let halfWidth = lineWidth * scale / 2
        let centerX = min(max(idealCenterX, inset + halfWidth), boundsWidth - inset - halfWidth)
        return FittedLine(scale: scale, centerX: centerX)
    }
}

struct Passage: Codable, Equatable {
    let page: Int
    let block: Int
    let offset: Int
    let sourcePage: Int
    let rect: CGRect?
    let context: String
}

struct ReadingPosition: Codable, Equatable {
    enum Mode: String, Codable { case pdf, reflow, text }
    var page: Int
    var anchor: Passage?
    var mode = Mode.reflow
    var originalPage: Int { anchor?.sourcePage ?? page }
}

struct ReaderPreferences: Codable, Equatable {
    enum Theme: String, Codable, CaseIterable { case sepia, light, dark, ivory, parchment, sage, mist, charcoal, midnight }
    var texture = false
    var contrast = 1.0
    var presets: [Preset] = []

    struct Preset: Codable, Equatable, Identifiable {
        let name: String
        var id: String { name }
        let typography: Typography
        let theme: Theme
        let autoAppearance: Bool
        let texture: Bool
        let contrast: Double
        let position, boldness, opacity, fontScale: Double
    }

    mutating func savePreset(named input: String) {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        presets.removeAll { $0.name == name }
        presets.append(Preset(name: name, typography: typography, theme: theme, autoAppearance: autoAppearance,
                              texture: texture, contrast: contrast, position: focusPosition, boldness: focusBoldness,
                              opacity: focusBackgroundOpacity, fontScale: focusFontScale))
    }

    mutating func apply(_ preset: Preset) {
        typography = preset.typography
        theme = preset.theme
        autoAppearance = preset.autoAppearance
        texture = preset.texture
        contrast = preset.contrast
        focusPosition = preset.position
        focusBoldness = preset.boldness
        focusBackgroundOpacity = preset.opacity
        focusFontScale = preset.fontScale
    }
    static let focusPositionRange = 0.25...0.55
    static let focusBoldnessRange = 0.0...2.0
    static let focusBackgroundOpacityRange = 0.0...0.3
    static let focusFontScaleRange = 1.0...1.35
    var typography = Typography()
    var theme = Theme.sepia
    var scrolling = false
    var autoAppearance = false
    var contextTint = true
    var edgeBrightness = false
    var focusPosition = Double(ParagraphFocus.defaultFocusYFraction)
    var focusBoldness = Double(ParagraphFocus.defaultFocusBoldness)
    var focusBackgroundOpacity = Double(ParagraphFocus.defaultFocusBackgroundOpacity)
    var focusFontScale = Double(ParagraphFocus.defaultFocusFontScale)

    init(typography: Typography = Typography(), theme: Theme = .sepia, scrolling: Bool = false,
         autoAppearance: Bool = false, contextTint: Bool = true, edgeBrightness: Bool = false,
         focusPosition: Double = Double(ParagraphFocus.defaultFocusYFraction),
         focusBoldness: Double = Double(ParagraphFocus.defaultFocusBoldness),
         focusBackgroundOpacity: Double = Double(ParagraphFocus.defaultFocusBackgroundOpacity),
         focusFontScale: Double = Double(ParagraphFocus.defaultFocusFontScale)) {
        self.typography = typography
        self.theme = theme
        self.scrolling = scrolling
        self.autoAppearance = autoAppearance
        self.contextTint = contextTint
        self.edgeBrightness = edgeBrightness
        self.focusPosition = Self.clamped(focusPosition, to: Self.focusPositionRange)
        self.focusBoldness = Self.clamped(focusBoldness, to: Self.focusBoldnessRange)
        self.focusBackgroundOpacity = Self.clamped(focusBackgroundOpacity, to: Self.focusBackgroundOpacityRange)
        self.focusFontScale = Self.clamped(focusFontScale, to: Self.focusFontScaleRange)
    }

    private enum CodingKeys: String, CodingKey {
        case typography, theme, scrolling, autoAppearance, contextTint, edgeBrightness
        case focusPosition, focusBoldness, focusBackgroundOpacity, focusFontScale, texture, contrast, presets
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            typography: try values.decodeIfPresent(Typography.self, forKey: .typography) ?? Typography(),
            theme: try values.decodeIfPresent(Theme.self, forKey: .theme) ?? .sepia,
            scrolling: try values.decodeIfPresent(Bool.self, forKey: .scrolling) ?? false,
            autoAppearance: try values.decodeIfPresent(Bool.self, forKey: .autoAppearance) ?? false,
            contextTint: try values.decodeIfPresent(Bool.self, forKey: .contextTint) ?? true,
            edgeBrightness: try values.decodeIfPresent(Bool.self, forKey: .edgeBrightness) ?? false,
            focusPosition: try values.decodeIfPresent(Double.self, forKey: .focusPosition)
                ?? Double(ParagraphFocus.defaultFocusYFraction),
            focusBoldness: try values.decodeIfPresent(Double.self, forKey: .focusBoldness)
                ?? Double(ParagraphFocus.defaultFocusBoldness),
            focusBackgroundOpacity: try values.decodeIfPresent(Double.self, forKey: .focusBackgroundOpacity)
                ?? Double(ParagraphFocus.defaultFocusBackgroundOpacity),
            focusFontScale: try values.decodeIfPresent(Double.self, forKey: .focusFontScale)
                ?? Double(ParagraphFocus.defaultFocusFontScale)
        )
        texture = try values.decodeIfPresent(Bool.self, forKey: .texture) ?? false
        contrast = try values.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        presets = try values.decodeIfPresent([Preset].self, forKey: .presets) ?? []
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

@MainActor
final class BookLayout {
    struct Line {
        let block: Int
        let offset: Int
        let text: String
        let top: CGFloat
        let bottom: CGFloat
        let baseline: CGFloat
        let indent: CGFloat
        let drawing: CTLine
    }

    let page: ReflowPage
    let lines: [Line]
    private let source: CGPDFPage?
    static let previewBudget = 8 * 1024 * 1024
    private var previews: [(block: Int, image: UIImage, bytes: Int)] = []
    private(set) var previewBytes = 0
    private var pressure: AnyCancellable?

    func discardPreviews() {
        previews.removeAll()
        previewBytes = 0
    }

    func figure(at block: Int) -> UIImage? {
        guard page.blocks[block].role == .figure, let source, let rect = page.blocks[block].lines.first?.bounds,
              !rect.isEmpty else { return nil }
        if let index = previews.firstIndex(where: { $0.block == block }) {
            let hit = previews.remove(at: index)
            previews.append(hit)
            return hit.image
        }
        let image = FigureRaster.draw(source, region: rect, detail: false)
        guard let bitmap = image.cgImage else { return image }
        let bytes = bitmap.bytesPerRow * bitmap.height
        guard bytes <= Self.previewBudget else { return image }
        while previewBytes + bytes > Self.previewBudget || previews.count >= 4 {
            previewBytes -= previews.removeFirst().bytes
        }
        if pressure == nil {
            pressure = NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
                .sink { [weak self] _ in self?.discardPreviews() }
        }
        previews.append((block, image, bytes))
        previewBytes += bytes
        return image
    }
    let sheets: [Range<Int>]
    private let content: [(text: String, starts: [Int])]
    var height: CGFloat { lines.last?.bottom ?? 0 }

    init(page: ReflowPage, size: CGSize, typography: Typography, source: CGPDFPage? = nil) {
        self.page = page
        self.source = source
        content = page.blocks.map(\.joined)
        var result: [Line] = []
        var top: CGFloat = 0
        for (index, block) in page.blocks.enumerated() {
            let heading = block.role == .heading
            let points = typography.points * (heading ? 1.32 : 1)
            let font = typography.face.font(size: points, bold: heading)
            let indent: CGFloat = block.role == .listItem ? 12 : 0
            let string = NSMutableAttributedString(string: content[index].text, attributes: [
                .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
            ])
            if typography.letterSpacing != 0 {
                string.addAttribute(.kern, value: typography.letterSpacing, range: NSRange(location: 0, length: string.length))
            }
            if typography.wordSpacing != 0 {
                for (offset, code) in content[index].text.utf16.enumerated() where code == 32 || code == 160 {
                    string.addAttribute(.kern, value: typography.letterSpacing + typography.wordSpacing,
                                        range: NSRange(location: offset, length: 1))
                }
            }
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            if !result.isEmpty { top += round(typography.points * (typography.paragraphSpacing + (heading ? 0.35 : 0))) }
            if block.role == .figure, let rect = block.lines.first?.bounds, !rect.isEmpty {
                let height = min(size.height, size.width * rect.height / rect.width, rect.height * max(1.5, points / 12))
                result.append(Line(block: index, offset: 0, text: string.string, top: top, bottom: top + height,
                                   baseline: top + height / 2, indent: 0, drawing: CTLineCreateWithAttributedString(string)))
                top += height
                continue
            }
            var offset = 0
            while offset < string.length {
                let width = max(1, size.width - indent)
                var count = CTTypesetterSuggestLineBreak(typesetter, offset, width)
                if count <= 0 {
                    count = (string.string as NSString).rangeOfComposedCharacterSequence(at: offset).length
                }
                let drawing = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                CTLineGetTypographicBounds(drawing, &ascent, &descent, nil)
                let height = ceil(max(points * typography.spacing, ascent + descent) * ParagraphFocus.lineHeightScale)
                let text = (string.string as NSString).substring(with: NSRange(location: offset, length: count))
                result.append(Line(block: index, offset: offset, text: text, top: top, bottom: top + height,
                                   baseline: top + (height + ascent - descent) / 2, indent: indent, drawing: drawing))
                top += height
                offset += count
            }
        }
        lines = result
        sheets = Self.paginate(result, blocks: page.blocks, height: size.height)
    }

    private static func paginate(_ lines: [Line], blocks: [ReflowBlock], height: CGFloat) -> [Range<Int>] {
        var sheets: [Range<Int>] = []
        var start = 0
        while start < lines.count {
            var end = start + 1
            while end < lines.count, lines[end].bottom - lines[start].top <= height { end += 1 }
            if end < lines.count && end - start > 1 {
                let block = lines[end - 1].block
                if blocks[block].role == .heading || (lines[end].block == block && lines[end - 2].block != block) {
                    end -= 1
                } else if end - start >= 3, lines[end].block == block, lines[end - 3].block == block,
                          end + 1 == lines.count || lines[end + 1].block != block {
                    end -= 1
                }
                while end > start + 1 && blocks[lines[end - 1].block].role == .heading { end -= 1 }
            }
            sheets.append(start..<end)
            start = end
        }
        return sheets
    }

    func anchor(at lineIndex: Int) -> Passage {
        let line = lines[lineIndex]
        let block = content[line.block]
        let source = block.starts.lastIndex(where: { $0 <= line.offset }).map { page.blocks[line.block].lines[$0] }
        let snippet = (block.text as NSString).substring(from: line.offset).prefix(32)
        return Passage(page: page.index, block: line.block, offset: line.offset, sourcePage: source?.page ?? page.index,
                       rect: source?.bounds, context: String(snippet))
    }

    func lineIndex(for anchor: Passage) -> Int? {
        guard let location = resolve(anchor) else { return nil }
        return lines.lastIndex { $0.block == location.block && $0.offset <= location.offset }
    }

    private func resolve(_ anchor: Passage) -> (block: Int, offset: Int)? {
        guard anchor.page == page.index, !anchor.context.isEmpty else { return nil }
        func matches(_ block: Int, _ offset: Int) -> Bool {
            let value = content[block]
            let text = value.text as NSString
            guard offset >= 0, offset < text.length, text.substring(from: offset).hasPrefix(anchor.context),
                  let sourceIndex = value.starts.lastIndex(where: { $0 <= offset }) else { return false }
            let source = page.blocks[block].lines[sourceIndex]
            return source.page == anchor.sourcePage && source.bounds == anchor.rect
        }
        if content.indices.contains(anchor.block), matches(anchor.block, anchor.offset) {
            return (anchor.block, anchor.offset)
        }
        let shifted = content.indices.filter { matches($0, anchor.offset) }
        if shifted.count == 1 { return (shifted[0], anchor.offset) }
        var match: (Int, Int)?
        for index in content.indices {
            let text = content[index].text as NSString
            var start = 0
            while start < text.length {
                let range = text.range(of: anchor.context, range: NSRange(location: start, length: text.length - start))
                guard range.location != NSNotFound else { break }
                if matches(index, range.location) {
                    guard match == nil else { return nil }
                    match = (index, range.location)
                }
                start = NSMaxRange(range)
            }
        }
        return match
    }

    func highlightRanges(_ marks: [BookHighlight]) -> [Int: [NSRange]] {
        var ranges: [Int: [NSRange]] = [:]
        for mark in marks {
            for part in mark.parts where part.anchor.page == page.index {
                guard let location = resolve(part.anchor) else { continue }
                let text = content[location.block].text as NSString
                let range = NSRange(location: location.offset, length: part.text.utf16.count)
                guard NSMaxRange(range) <= text.length, text.substring(with: range) == part.text else { continue }
                ranges[location.block, default: []].append(range)
            }
        }
        return ranges
    }

    func sheet(containing anchor: Passage?) -> Int {
        guard let anchor, let index = lineIndex(for: anchor) else { return 0 }
        return sheets.firstIndex { $0.contains(index) } ?? 0
    }

    func word(at point: CGPoint, sheet: Int) -> String? {
        guard sheets.indices.contains(sheet) else { return nil }
        let range = sheets[sheet]
        let offset = point.y + lines[range.lowerBound].top
        guard let line = lines[range].first(where: { offset >= $0.top && offset <= $0.bottom }) else { return nil }
        guard page.blocks[line.block].role != .figure else { return nil }
        let x = point.x - line.indent
        guard x >= 0 else { return nil }
        let position = CTLineGetStringIndexForPosition(line.drawing, CGPoint(x: x, y: 0))
        guard position != kCFNotFound, position >= line.offset else { return nil }
        return WordLookup.word(in: line.text, at: position - line.offset)
    }
}
