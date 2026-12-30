import PDFKit
import SwiftUI
import XCTest
@testable import DeepFolio

@MainActor
final class ReaderTests: XCTestCase {
    private func chapter() -> ReflowPage {
        let text = String(repeating: "A long walk through the hills. Café, 👨‍👧, 日本語 and naïve words. ", count: 18)
        var page = ReflowPage(index: 1, bounds: CGRect(x: 0, y: 0, width: 400, height: 600))
        for (index, value) in ["Into the hills", text, "An ending.", text].enumerated() {
            let line = SourceLine(page: 1, range: NSRange(location: index * 2000, length: value.utf16.count), bounds: CGRect(x: 30, y: 450 - index * 50, width: 300, height: 30), font: nil, size: 16, text: value)
            page.blocks.append(ReflowBlock(role: index == 0 ? .heading : .paragraph, lines: [line]))
        }
        return page
    }

    func testComfortTypographyAndPresets() throws {
        var p = ReaderPreferences()
        let size = CGSize(width: 300, height: 500)
        let base = BookLayout(page: chapter(), size: size, typography: p.typography)
        p.typography.wordSpacing = 6
        let spaced = BookLayout(page: chapter(), size: size, typography: p.typography)
        XCTAssertGreaterThan(spaced.lines.count, base.lines.count)
        p.typography.letterSpacing = 2
        p.typography.paragraphSpacing = 1.2
        let wider = BookLayout(page: chapter(), size: size, typography: p.typography)
        XCTAssertGreaterThan(wider.lines.count, spaced.lines.count)
        XCTAssertGreaterThan(wider.lines[1].top, spaced.lines[1].top)
        XCTAssertEqual(wider.lines.map(\.text).joined(), base.lines.map(\.text).joined())
        for face in Typography.Face.allCases {
            XCTAssertNotEqual(face.font(size: 20, bold: false).familyName, UIFont.systemFont(ofSize: 20).familyName, face.rawValue)
        }
        p.typography.face = .palatino
        p.theme = .midnight
        p.texture = true
        p.contrast = 0.8
        p.focusPosition = 0.3
        p.savePreset(named: "Night")
        var restored = try JSONDecoder().decode(ReaderPreferences.self, from: JSONEncoder().encode(p))
        restored.typography = Typography()
        restored.theme = .light
        restored.contrast = 1
        restored.texture = false
        restored.focusPosition = 0.5
        restored.apply(try XCTUnwrap(restored.presets.first))
        XCTAssertEqual(restored, p)
        restored.savePreset(named: "Night")
        XCTAssertEqual(restored.presets.count, 1)
    }

    func testCinematicDimmingRespectsActualThemeAndTextContrast() {
        func rgb(_ color: UIColor) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
            return [r, g, b]
        }
        func blended(_ ink: [CGFloat], over paper: [CGFloat], opacity: CGFloat) -> [CGFloat] {
            zip(ink, paper).map { $0.0 * opacity + $0.1 * (1 - opacity) }
        }
        func luminance(_ rgb: [CGFloat]) -> CGFloat {
            let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        func contrast(_ foreground: [CGFloat], _ background: [CGFloat]) -> CGFloat {
            let a = luminance(foreground), b = luminance(background)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }

        for theme in ReaderPreferences.Theme.allCases {
            for textContrast in [0.75, 1.0, 1.25] {
                let ink = UIColor(theme.textInk(textContrast))
                let paper = UIColor(theme.background)
                for grain in [CGFloat(0), CGFloat(ReadingPaper.grainOpacity)] {
                    let backgrounds = [rgb(paper),
                                       blended([0, 0, 0], over: rgb(paper), opacity: grain),
                                       blended([1, 1, 1], over: rgb(paper), opacity: grain)]
                    for increased in [false, true] {
                        let dimming = ParagraphFocus.cinematicDimming(
                            ink: ink, paper: paper, grainOpacity: grain, increaseContrast: increased
                        )
                        let target: CGFloat = increased ? 7 : 4.5
                        let label = "\(theme.rawValue), contrast \(textContrast), grain \(grain), increased \(increased)"
                        XCTAssertGreaterThanOrEqual(dimming, 0, label)
                        XCTAssertLessThanOrEqual(dimming, increased ? 0.35 : 0.62, label)
                        for background in backgrounds {
                            let base = contrast(rgb(ink), background)
                            let rendered = blended(rgb(ink), over: background, opacity: 1 - dimming)
                            XCTAssertGreaterThanOrEqual(contrast(rendered, background),
                                                         min(base, target) - 0.001, label)
                        }
                    }
                }
            }
        }
    }

    func testCinematicDimmingPreservesFocusWithoutFadingHeadings() {
        let theme = ReaderPreferences.Theme.sepia
        let dimming = ParagraphFocus.cinematicDimming(
            ink: UIColor(theme.textInk(1)), paper: UIColor(theme.background), grainOpacity: 0, increaseContrast: false
        )
        XCTAssertGreaterThan(dimming, 0)
        XCTAssertLessThan(dimming, 0.62)
        XCTAssertEqual(ParagraphFocus.cinematicOpacity(dimming: dimming, activation: 1, strength: 0,
                                                        isHeading: false), 1 - dimming, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.cinematicOpacity(dimming: dimming, activation: 1, strength: 0.5,
                                                        isHeading: false), 1 - dimming / 2, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.cinematicOpacity(dimming: dimming, activation: 1, strength: 1,
                                                        isHeading: false), 1)
        XCTAssertEqual(ParagraphFocus.cinematicOpacity(dimming: dimming, activation: 0, strength: 0,
                                                        isHeading: false), 1)
        XCTAssertEqual(ParagraphFocus.cinematicOpacity(dimming: dimming, activation: 1, strength: 0,
                                                        isHeading: true), 1)

        let parchment = ReaderPreferences.Theme.parchment
        let lowContrast = ParagraphFocus.cinematicDimming(
            ink: UIColor(parchment.textInk(0.75)), paper: UIColor(parchment.background),
            grainOpacity: 0, increaseContrast: false
        )
        XCTAssertLessThan(lowContrast, dimming)
        let lowInk = UIColor(white: 0.7, alpha: 1)
        XCTAssertEqual(ParagraphFocus.cinematicDimming(ink: lowInk, paper: .white,
                                                       grainOpacity: 0, increaseContrast: false), 0)
    }

    func testParagraphFocusSelectsWholeParagraphNearestViewportCenter() {
        let above = ParagraphFocus.Key(page: 0, block: 0)
        let target = ParagraphFocus.Key(page: 0, block: 1)
        let below = ParagraphFocus.Key(page: 1, block: 0)
        let candidates = [
            ParagraphFocus.Candidate(key: above, top: 20, bottom: 80),
            ParagraphFocus.Candidate(key: target, top: 180, bottom: 240),
            ParagraphFocus.Candidate(key: below, top: 270, bottom: 330)
        ]

        XCTAssertEqual(ParagraphFocus.selected(centerY: 210, candidates: candidates), target)
        XCTAssertGreaterThan(ParagraphFocus.scale(isFocused: true), 1)
        XCTAssertLessThan(ParagraphFocus.scale(isFocused: false), 1)
    }

    func testFocusedParagraphHasDarkerInkBoldStrokeAndExpandedLineHeight() {
        let base = UIColor(red: 0.3, green: 0.4, blue: 0.5, alpha: 1)
        let focused = ParagraphFocus.emphasizedInk(from: base)
        var baseRed: CGFloat = 0
        var focusedRed: CGFloat = 0
        base.getRed(&baseRed, green: nil, blue: nil, alpha: nil)
        focused.getRed(&focusedRed, green: nil, blue: nil, alpha: nil)

        XCTAssertLessThan(focusedRed, baseRed)
        XCTAssertGreaterThan(ParagraphFocus.strokeWidth, 0)
        XCTAssertGreaterThan(ParagraphFocus.lineHeightScale, 1)
    }

    func testFocusGroupIncludesParagraphsBeforeAndAfterCenter() {
        let before = ParagraphFocus.Key(page: 0, block: 0)
        let center = ParagraphFocus.Key(page: 0, block: 1)
        let after = ParagraphFocus.Key(page: 0, block: 2)
        let candidates = [
            ParagraphFocus.Candidate(key: before, top: 40, bottom: 90),
            ParagraphFocus.Candidate(key: center, top: 180, bottom: 240),
            ParagraphFocus.Candidate(key: after, top: 280, bottom: 330)
        ]

        let group = ParagraphFocus.group(centerY: 210, candidates: candidates)
        XCTAssertEqual(group?.center, center)
        XCTAssertEqual(group?.neighbors, Set([before, after]))
        XCTAssertEqual(ParagraphFocus.weights(for: group, cinematic: true), [center: 1])
        XCTAssertEqual(ParagraphFocus.weights(for: group).count, 3)
        XCTAssertTrue(ParagraphFocus.weights(for: nil, cinematic: true).isEmpty)
        XCTAssertGreaterThan(ParagraphFocus.scale(for: .center), ParagraphFocus.scale(for: .neighbor))
        XCTAssertGreaterThan(ParagraphFocus.scale(for: .neighbor), ParagraphFocus.scale(for: .context))
    }

    func testFocusSelectionTargetsConfiguredViewportHeight() {
        let upper = ParagraphFocus.Key(page: 0, block: 0)
        let target = ParagraphFocus.Key(page: 0, block: 1)
        let center = ParagraphFocus.Key(page: 0, block: 2)
        let candidates = [
            ParagraphFocus.Candidate(key: upper, top: 160, bottom: 200),
            ParagraphFocus.Candidate(key: target, top: 220, bottom: 260),
            ParagraphFocus.Candidate(key: center, top: 280, bottom: 320)
        ]
        let focusPosition = ReaderPreferences().focusPosition

        XCTAssertEqual(focusPosition, 0.4, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.selected(centerY: 600 * CGFloat(focusPosition), candidates: candidates), target)
    }

    func testFocusWeightAndBackgroundSettingsScaleRendering() {
        XCTAssertEqual(ParagraphFocus.strokeWidth(for: 1, boldness: 0), 0, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.strokeWidth(for: 1, boldness: 0.5), 0.11, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.strokeWidth(for: 1, boldness: 2), 0.44, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.backgroundOpacity(for: 1, maximumOpacity: 0.26), 0.26, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.backgroundOpacity(for: 0.5, maximumOpacity: 0.26), 0.13, accuracy: 0.001)
    }

    func testFocusScaleAndBackgroundBoundsFollowConfiguredFontSize() {
        XCTAssertEqual(ParagraphFocus.scale(for: 1, activation: 1, focusedSize: 1.2), 1.2, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.scale(for: 0.625, activation: 1, focusedSize: 1.2), 1.11375, accuracy: 0.001)

        let rect = ParagraphFocus.scaledLineRect(CGRect(x: 4, y: 10, width: 100, height: 20),
                                                 baseline: 25, scale: 1.2)
        XCTAssertEqual(rect.minY, 7, accuracy: 0.001)
        XCTAssertEqual(rect.maxY, 31, accuracy: 0.001)
    }

    func testFocusSelectionUsesHysteresisNearParagraphBoundary() {
        let before = ParagraphFocus.Key(page: 0, block: 1)
        let after = ParagraphFocus.Key(page: 0, block: 2)
        let candidates = [
            ParagraphFocus.Candidate(key: before, top: 150, bottom: 210),
            ParagraphFocus.Candidate(key: after, top: 190, bottom: 250)
        ]

        XCTAssertEqual(ParagraphFocus.group(centerY: 200, candidates: candidates)?.center, before)
        XCTAssertEqual(ParagraphFocus.group(centerY: 205, candidates: candidates, previousCenter: before, hysteresis: 12)?.center, before)
        XCTAssertEqual(ParagraphFocus.group(centerY: 207, candidates: candidates, previousCenter: before, hysteresis: 12)?.center, after)
    }

    func testFocusBackgroundOpacityTracksFocusStrength() {
        XCTAssertEqual(ParagraphFocus.backgroundOpacity(for: 0), 0, accuracy: 0.001)
        XCTAssertEqual(ParagraphFocus.backgroundOpacity(for: 1), 0.14, accuracy: 0.001)
        XCTAssertGreaterThan(ParagraphFocus.backgroundOpacity(for: ParagraphFocus.neighborWeight), 0.08)
        XCTAssertLessThan(ParagraphFocus.backgroundOpacity(for: ParagraphFocus.neighborWeight), 0.10)
    }

    func testInkSpreadReversesAcrossPages() {
        let a = ParagraphFocus.Key(page: 0, block: 8)
        let b = ParagraphFocus.Key(page: 1, block: 0)
        let rect = CGRect(x: 4, y: 50, width: 300, height: 100)
        let down = ParagraphFocus.inkFront(in: rect, from: a, to: b, progress: 0.25)
        let up = ParagraphFocus.inkFront(in: rect, from: b, to: a, progress: 0.25)
        XCTAssertTrue(down.start.y < 75 && down.end.y > 75)
        XCTAssertTrue(up.start.y > 125 && up.end.y < 125)
        XCTAssertLessThanOrEqual(ParagraphFocus.inkFront(in: rect, from: a, to: b, progress: 0).end.y, rect.minY)
        XCTAssertGreaterThanOrEqual(ParagraphFocus.inkFront(in: rect, from: a, to: b, progress: 1).start.y, rect.maxY)
    }

    func testFocusWeightsInterpolateSmoothlyBetweenGroups() {
        let before = ParagraphFocus.Key(page: 0, block: 1)
        let after = ParagraphFocus.Key(page: 0, block: 2)
        let halfway = ParagraphFocus.interpolatedWeights(from: [before: 1], to: [after: 1], progress: 0.5)

        XCTAssertEqual(halfway[before] ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(halfway[after] ?? -1, 0.5, accuracy: 0.001)
    }

    func testFocusedLineScaleFitsInsideHorizontalBounds() {
        let width: CGFloat = 400
        let center: CGFloat = 200
        let fitted = ParagraphFocus.fittedLine(lineWidth: width, idealCenterX: center, boundsWidth: width, requested: 1.05)
        let short = ParagraphFocus.fittedLine(lineWidth: 40, idealCenterX: 20, boundsWidth: width, requested: 1.05)

        XCTAssertLessThan(fitted.scale, 1.05)
        XCTAssertGreaterThanOrEqual(fitted.centerX - width * fitted.scale / 2, 3.99)
        XCTAssertLessThanOrEqual(fitted.centerX + width * fitted.scale / 2, width - 3.99)
        XCTAssertEqual(short.scale, 1.05, accuracy: 0.001)
        XCTAssertEqual(short.centerX - 40 * short.scale / 2, 4, accuracy: 0.001)
    }

    func testEveryCharacterAppearsOnceAndTurnsAreReversible() throws {
        let page = chapter()
        for size in [CGSize(width: 330, height: 440), CGSize(width: 610, height: 160), CGSize(width: 241, height: 110)] {
            let layout = BookLayout(page: page, size: size, typography: Typography())
            XCTAssertGreaterThan(layout.sheets.count, 1)
            XCTAssertEqual(layout.sheets.flatMap { Array($0) }, Array(layout.lines.indices))
            for (block, original) in page.blocks.enumerated() {
                let lines = layout.lines.filter { $0.block == block }
                XCTAssertEqual(lines.map(\.text).joined(), original.text)
                XCTAssertEqual(lines.first?.offset, 0)
            }
            for sheet in layout.sheets.indices.reversed() {
                let range = layout.sheets[sheet]
                XCTAssertFalse(range.isEmpty)
                XCTAssertEqual(layout.sheet(containing: layout.anchor(at: range.lowerBound)), sheet)
                let first = layout.lines[range.lowerBound]
                let last = layout.lines[range.upperBound - 1]
                XCTAssertLessThanOrEqual(last.bottom - first.top, size.height + 0.5)
            }
        }
    }

    func testPassageSurvivesFontChangeRotationAndRebuiltBlocks() throws {
        var page = chapter()
        let initial = BookLayout(page: page, size: CGSize(width: 330, height: 480), typography: Typography())
        let anchor = initial.anchor(at: initial.sheets[2].lowerBound)
        XCTAssertGreaterThan(anchor.offset, 0)
        XCTAssertFalse(anchor.context.isEmpty)
        XCTAssertNotNil(anchor.rect)
        var type = Typography()
        type.points = 28
        type.spacing = 1.6
        let changed = BookLayout(page: page, size: CGSize(width: 560, height: 180), typography: type)
        let index = try XCTUnwrap(changed.lineIndex(for: anchor))
        let line = changed.lines[index]
        XCTAssertEqual(line.block, anchor.block)
        XCTAssertTrue((line.offset..<(line.offset + line.text.utf16.count)).contains(anchor.offset))
        XCTAssertTrue(changed.sheets[changed.sheet(containing: anchor)].contains(index))
        page.blocks.removeFirst()
        let rebuilt = BookLayout(page: page, size: CGSize(width: 330, height: 480), typography: type)
        let remapped = try XCTUnwrap(rebuilt.lineIndex(for: anchor))
        XCTAssertEqual(rebuilt.lines[remapped].block, anchor.block - 1)
        page.blocks.removeFirst()
        let missing = BookLayout(page: page, size: CGSize(width: 330, height: 480), typography: type)
        XCTAssertNil(missing.lineIndex(for: anchor))
    }

    func testCrossPageLineHasOriginalSourceAndStableOwner() throws {
        var page = chapter()
        let text = "over the water and out of sight."
        page.blocks[3].lines.append(SourceLine(page: 2, range: NSRange(location: 1, length: text.utf16.count), bounds: CGRect(x: 20, y: 520, width: 150, height: 20), font: nil, size: 16, text: text))
        let layout = BookLayout(page: page, size: CGSize(width: 160, height: 180), typography: Typography())
        let anchor = layout.anchor(at: layout.lines.count - 1)
        XCTAssertEqual(anchor.page, 1)
        XCTAssertEqual(anchor.sourcePage, 2)
        XCTAssertEqual(anchor.rect, page.blocks[3].lines.last?.bounds)
    }

    func testTwoLineParagraphStartsOnNextScreenRatherThanStrandingOneLine() throws {
        var page = chapter()
        page.blocks.removeLast(2)
        let layout = BookLayout(page: page, size: CGSize(width: 340, height: 172), typography: Typography())
        for range in layout.sheets.dropLast() {
            let last = layout.lines[range.upperBound - 1]
            XCTAssertNotEqual(page.blocks[last.block].role, .heading)
            XCTAssertGreaterThanOrEqual(range.filter { layout.lines[$0].block == last.block }.count, 2)
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(layout.sheets.last).count, 2)
    }

    func testProtectedBooksNeverAutoOpenOrPersistPassageText() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let file = root.appending(path: "locked.pdf")
        let pdf = try XCTUnwrap(PDFDocument(data: SampleBook.make()))
        let options: [PDFDocumentWriteOption: String] = [.userPasswordOption: "secret", .ownerPasswordOption: "owner"]
        try XCTUnwrap(pdf.dataRepresentation(options: options)).write(to: file)
        let book = try await store.importPDF(file)
        let layout = BookLayout(page: chapter(), size: CGSize(width: 320, height: 420), typography: Typography())
        let position = ReadingPosition(page: 1, anchor: layout.anchor(at: 1))
        let unlocked = try OpenDocument(file: store.file(for: book), book: book, password: "secret")
        try store.saveReading(position, preferences: ReaderPreferences(), for: book.id, pageCount: unlocked.pdf.pageCount)
        let refreshed = try await store.books()
        XCTAssertEqual(refreshed.first?.pageCount, 3)
        XCTAssertNil(try store.activeBookID())
        XCTAssertNil(try store.position(for: book.id)?.anchor)
        XCTAssertEqual(try store.position(for: book.id)?.page, 1)
    }

    func testSavedReaderResumesOnlyWhileOpenAndCascadesOnRemoval() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        let source = root.appending(path: "before.pdf")
        try SampleBook.make().write(to: source)
        let book = try await store.importPDF(source)
        try store.savePage(1, for: book.id, count: 3)
        XCTAssertNil(try store.activeBookID())
        let layout = BookLayout(page: chapter(), size: CGSize(width: 300, height: 300), typography: Typography())
        var position = ReadingPosition(page: 1)
        position.anchor = layout.anchor(at: layout.sheets[1].lowerBound)
        var preferences = ReaderPreferences()
        preferences.theme = .dark
        preferences.typography.points = 23
        preferences.scrolling = true
        try store.saveReading(position, preferences: preferences, for: book.id, pageCount: book.pageCount)
        let reopened = try LibraryStore(root: root)
        XCTAssertEqual(try reopened.activeBookID(), book.id)
        XCTAssertEqual(try reopened.position(for: book.id), position)
        XCTAssertEqual(try reopened.preferences(), preferences)
        try reopened.closeReader()
        XCTAssertNil(try reopened.activeBookID())
        XCTAssertEqual(try reopened.position(for: book.id), position)
        try reopened.saveReading(position, preferences: preferences, for: book.id, pageCount: book.pageCount)
        try await reopened.remove(book)
        XCTAssertNil(try reopened.position(for: book.id))
        XCTAssertNil(try reopened.activeBookID())
        XCTAssertEqual(try reopened.preferences(), preferences)
    }
}
