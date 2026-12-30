import OSLog
import PDFKit
import SwiftUI
import UIKit

struct ReaderView: View {
    private static let logger = Logger(subsystem: "app.deepfolio.reader", category: "ReaderView")
    private struct LayoutKey: Equatable {
        let size: CGSize
        let type: Typography
    }

    private struct Request: Equatable {
        let page: Int
        let key: LayoutKey
    }

    private struct LookupTerm: Identifiable {
        let id = UUID()
        let word: String
    }

    let session: LibraryModel.Session
    let close: () -> Void
    let save: (ReadingPosition, ReaderPreferences) -> Void
    let saveStats: (Double, Int) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    @State private var position: ReadingPosition
    @State private var preferences: ReaderPreferences
    @State private var chromeVisible = true
    @State private var contextTint: Bool
    @State private var showBounds = false
    @State private var showingAppearance = false
    @State private var cinematic = true
    @State private var showingContents = false
    @State private var highlights: [BookHighlight] = []
    @State private var selection: SelectionText?
    @State private var browsingHighlights = false
    @State private var highlightLoadFailed = false
    @State private var showingFootnotes = false
    @State private var jumping = false
    @State private var destination = ""
    @State private var viewport = CGSize.zero
    @State private var key: LayoutKey?
    @State private var layouts: [Int: BookLayout] = [:]
    @State private var enteringFromEnd = false
    @State private var scrollSave: Task<Void, Never>?
    @State private var hideTask: Task<Void, Never>?
    @State private var lookup: LookupTerm?
    @State private var stats: ReadingStats
    @State private var visitedPages: Set<Int>
    @State private var activeSince: Date?
    @State private var originalBrightness: CGFloat?
    @State private var dragStartBrightness: CGFloat?
    @State private var appliedBrightness: CGFloat?
    @State private var showBrightness = false
    @State private var showingSourcePeek = false
    @State private var figures = FigureLocator()
    @State private var enlargedFigure: EnlargedFigure?
    @State private var sourcePeekPage = 0
    @AccessibilityFocusState private var sourcePeekFocused: Bool

    init(session: LibraryModel.Session, close: @escaping () -> Void,
         save: @escaping (ReadingPosition, ReaderPreferences) -> Void,
         saveStats: @escaping (Double, Int) -> Void) {
        self.session = session
        self.close = close
        self.save = save
        self.saveStats = saveStats
        _position = State(initialValue: session.position)
        _preferences = State(initialValue: session.preferences)
        _contextTint = State(initialValue: session.restored && session.preferences.contextTint)
        _stats = State(initialValue: session.stats)
        _visitedPages = State(initialValue: [session.position.originalPage])
    }

    private var book: OpenDocument { session.document }
    private var theme: ReaderPreferences.Theme {
        preferences.autoAppearance ? (systemScheme == .dark ? .dark : .light) : preferences.theme
    }
    private var chapters: ChapterMap {
        let entries = book.chapters.isEmpty ? [Chapter(title: book.title, page: 0)] : book.chapters
        return ChapterMap(chapters: entries, pageCount: book.pdf.pageCount)
    }
    private var reading: Bool { position.mode == .reflow }
    private var canHighlight: Bool { book.pdf.allowsCopying && !book.pdf.isEncrypted }

    private var selectionHandler: ((ParagraphFocus.Key) -> Void)? {
        guard canHighlight else { return nil }
        return { key in selectBlock(key) }
    }

    private func selectBlock(_ focus: ParagraphFocus.Key) {
        guard canHighlight, let current = layouts[focus.page], current.page.fallback == nil else { return }
        var pages = [current.page]
        if let prior = layouts[focus.page - 1], prior.page.fallback == nil { pages.insert(prior.page, at: 0) }
        if let next = layouts[focus.page + 1], next.page.fallback == nil { pages.append(next.page) }
        let value = SelectionText(pages: pages, focus: focus)
        guard value.initial.length > 0 else { return }
        hideTask?.cancel()
        selection = value
    }

    private func reloadHighlights() throws {
        highlights = try session.store.highlights(for: session.id)
    }
    private var index: Int { reading ? position.page : position.originalPage }
    private var layout: BookLayout? { layouts[position.page] }
    private var sheet: Int { layout?.sheet(containing: position.anchor) ?? 0 }
    private var paged: Bool { reading && !preferences.scrolling && layout?.sheets.isEmpty == false }
    private var pageBinding: Binding<Int> {
        Binding(get: { index }, set: { go(to: $0) })
    }
    private var chapterProgress: Double { chapters.progress(page: index) }
    private var estimateText: String? {
        if chapterProgress >= 1 { return "Chapter complete" }
        return stats.estimateText(remainingPages: chapters.remainingPages(from: index))
    }

    private var footnotes: [ReaderNote] {
        layout.map { FootnoteScanner.notes(in: $0.page) } ?? []
    }

    private var request: Request {
        var type = preferences.typography
        type.points = min(type.points * scale, max(16, (viewport.height - 24) / (1.32 * type.spacing)))
        let width = min(viewport.width - type.margin * 2, type.points * 20)
        let size = CGSize(width: floor(max(1, width)), height: floor(max(1, viewport.height - 28)))
        return Request(page: position.page, key: LayoutKey(size: size, type: type))
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                ChapterProgressBar(progress: chapterProgress, color: theme.accent)
                if chromeVisible {
                    header
                    Divider()
                }
                ZStack(alignment: .top) {
                    readingArea
                    if preferences.edgeBrightness { brightnessStrip }
                    if contextTint {
                        contextBanner
                            .padding(.top, 10)
                    }
                }
                if chromeVisible {
                    Divider()
                    footer
                }
            }
            if let lookup {
                LookupOverlay(term: lookup.word, theme: theme) { self.lookup = nil }
            }
            if showingFootnotes {
                FootnotesOverlay(notes: footnotes, theme: theme) { showingFootnotes = false }
            }
        }
        .safeAreaPadding(.top)
        .task(priority: .utility) { try? await session.reflow.prepare() }
        .task(id: request) { await load(request) }
        .task(id: contextTint) {
            guard contextTint else { return }
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { contextTint = false }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled && scenePhase == .active { flushReading() }
            }
        }
        .onAppear {
            activeSince = Date()
            if canHighlight {
                do { try reloadHighlights() } catch { highlightLoadFailed = true }
            }
            scheduleHide()
        }
        .onChange(of: position) { old, value in
            visitedPages.insert(index)
            if old != value { dismissContext() }
            if preferences.scrolling, reading, old.page == value.page, old.anchor != value.anchor {
                scrollSave?.cancel()
                scrollSave = Task {
                    try? await Task.sleep(for: .milliseconds(200))
                    if !Task.isCancelled { save(value, preferences) }
                }
            } else {
                persist()
            }
            if chromeVisible { scheduleHide() }
        }
        .onChange(of: preferences) { _, value in
            persist()
            if !value.contextTint { contextTint = false }
            if !value.edgeBrightness { restoreBrightness() }
            if chromeVisible { scheduleHide() }
        }
        .onChange(of: chromeVisible) { _, visible in
            if visible { scheduleHide() } else { hideTask?.cancel() }
        }
        .onChange(of: showingSourcePeek) { _, showing in
            if showing { hideTask?.cancel() }
        }
        .onChange(of: showingAppearance) { _, showing in
            if showing { hideTask?.cancel() } else if chromeVisible { scheduleHide() }
        }
        .onChange(of: showingContents) { _, showing in
            if showing { hideTask?.cancel() } else if chromeVisible { scheduleHide() }
        }
        .onChange(of: showingFootnotes) { _, showing in
            if showing { hideTask?.cancel() } else if chromeVisible { scheduleHide() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            Task { await session.reflow.releaseResources() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                activeSince = Date()
            } else {
                flushReading()
                activeSince = nil
                restoreBrightness()
            }
        }
        .onChange(of: position.mode) { _, _ in if chromeVisible { scheduleHide() } }
        .onDisappear {
            scrollSave?.cancel()
            hideTask?.cancel()
            flushReading()
            restoreBrightness()
        }
        .foregroundStyle(theme.ink)
        .tint(theme.ink)
        .background(theme.background.ignoresSafeArea())
        .preferredColorScheme(preferences.autoAppearance ? nil : theme.scheme)
        .fullScreenCover(item: $enlargedFigure, onDismiss: {
            if chromeVisible { scheduleHide() }
        }) { figure in
            FigureViewer(figure: figure, engine: session.reflow) { enlargedFigure = nil }
                .ignoresSafeArea()
                .overlay(alignment: .topTrailing) {
                    Button { enlargedFigure = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white, .black.opacity(0.7))
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Close figure")
                    .padding(.horizontal)
                }
        }
        .sheet(isPresented: $showingSourcePeek, onDismiss: {
            sourcePeekFocused = true
            if chromeVisible { scheduleHide() }
        }) {
            NavigationStack {
                OriginalPage(pdf: book.pdf, index: $sourcePeekPage, lines: [])
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle("Source page \(sourcePeekPage + 1)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Close") { showingSourcePeek = false }
                                .accessibilityIdentifier("closeSourcePeek")
                        }
                    }
            }
            .presentationDetents([.large])
            .accessibilityIdentifier("sourcePeekView")
        }
        .sheet(item: $selection, onDismiss: scheduleHide) { value in
            PassagePicker(selection: value) { mark in
                try session.store.saveHighlight(mark, for: session.id)
                try reloadHighlights()
            }
        }
        .sheet(isPresented: $browsingHighlights, onDismiss: scheduleHide) {
            HighlightsBrowser(title: book.title, chapters: chapters, marks: highlights) { mark in
                enteringFromEnd = false
                dismissContext()
                position = ReadingPosition(page: mark.start.page, anchor: mark.start)
            } remove: { id in
                try session.store.deleteHighlight(id, for: session.id)
                try reloadHighlights()
            }
        }
        .alert("Couldn’t load highlights", isPresented: $highlightLoadFailed) { Button("OK") {} }
        .sheet(isPresented: $showingAppearance) {
            ReaderAppearance(page: layout?.page, block: position.anchor?.block ?? 0, scale: scale,
                             preferences: $preferences, cinematic: $cinematic)
        }
        .sheet(isPresented: $showingContents) {
            TableOfContentsView(chapters: book.chapters, bookTitle: book.title,
                                 pageCount: book.pdf.pageCount, currentPage: index, theme: theme) { page in
                go(to: page)
            }
        }
        .alert("Go to page", isPresented: $jumping) {
            TextField("1–\(book.pdf.pageCount)", text: $destination).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Go") { if let target = Int(destination) { go(to: target - 1) } }
                .disabled(!(1...book.pdf.pageCount).contains(Int(destination) ?? 0))
        }
    }

    @ViewBuilder private var readingArea: some View {
        Group {
            switch position.mode {
            case .pdf: original
            case .text: extracted
            case .reflow: reflow.background(ReadingPaper(theme: theme, textured: preferences.texture))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            Self.logger.notice("Reader viewport changed width=\(size.width, privacy: .public) height=\(size.height, privacy: .public)")
            viewport = size
        }
    }

    private var contextBanner: some View {
        Button {
            dismissContext()
        } label: {
            Label("Resumed at this passage · Tap to dismiss", systemImage: "bookmark.fill")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(theme.accent.opacity(0.45)))
        }
        .foregroundStyle(theme.ink)
        .accessibilityIdentifier("contextTint")
    }

    private var brightnessStrip: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color.clear)
                .frame(width: 30)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .local)
                        .onChanged { value in
                            if originalBrightness == nil { originalBrightness = UIScreen.main.brightness }
                            if dragStartBrightness == nil { dragStartBrightness = UIScreen.main.brightness }
                            guard let base = dragStartBrightness else { return }
                            let next = BrightnessControl.adjusted(from: base, drag: value.translation.height,
                                                                   height: max(1, viewport.height))
                            UIScreen.main.brightness = next
                            appliedBrightness = next
                            showBrightness = true
                        }
                        .onEnded { _ in
                            dragStartBrightness = nil
                            showBrightness = false
                        }
                )
                .accessibilityLabel("Edge brightness")
                .accessibilityValue("\(Int((appliedBrightness ?? UIScreen.main.brightness) * 100)) percent")
                .accessibilityAdjustableAction { direction in
                    if originalBrightness == nil { originalBrightness = UIScreen.main.brightness }
                    let base = appliedBrightness ?? UIScreen.main.brightness
                    let next = BrightnessControl.clamp(base + (direction == .increment ? 0.1 : -0.1))
                    UIScreen.main.brightness = next
                    appliedBrightness = next
                }
            Spacer()
        }
        .overlay(alignment: .leading) {
            if showBrightness {
                Text("\(Int((appliedBrightness ?? 0) * 100))%")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.leading, 6)
                    .accessibilityHidden(true)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button {
                    persist()
                    flushReading()
                    restoreBrightness()
                    close()
                } label: {
                    Image(systemName: "books.vertical").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Library")
                .accessibilityIdentifier("close")
                Text(book.title).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                if canHighlight {
                    Menu {
                        if reading, let layout, !layout.sheets.isEmpty {
                            Button("Select text", systemImage: "selection.pin.in.out") {
                                let line = position.anchor.flatMap { layout.lineIndex(for: $0) } ?? 0
                                selectBlock(.init(page: layout.page.index, block: layout.lines[line].block))
                            }
                        }
                        Button("Highlights", systemImage: "list.bullet") { browsingHighlights = true }
                    } label: {
                        Image(systemName: "highlighter").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Text and highlights")
                    .accessibilityIdentifier("highlightMenu")
                }
                Button {
                    showingContents = true
                } label: {
                    Image(systemName: "list.bullet").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Table of contents")
                .accessibilityIdentifier("contents")
                if position.mode == .pdf {
                    Button { showBounds.toggle() } label: {
                        Image(systemName: "text.viewfinder").frame(width: 44, height: 44)
                            .background(showBounds ? theme.ink.opacity(0.13) : .clear, in: Circle())
                    }
                    .disabled(!book.pdf.allowsCopying)
                    .accessibilityLabel(showBounds ? "Hide line bounds" : "Show line bounds")
                    .accessibilityIdentifier("bounds")
                } else {
                    Button { showingAppearance = true } label: {
                        Image(systemName: "textformat.size").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Reading settings")
                    .accessibilityIdentifier("appearance")
                }
            }
            Picker("View", selection: $position.mode) {
                Text("PDF").tag(ReadingPosition.Mode.pdf)
                Text("Reflow").tag(ReadingPosition.Mode.reflow)
                Text("Text").tag(ReadingPosition.Mode.text)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 320)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 10)
        .background(theme.background)
    }

    private var footer: some View {
        HStack {
            Button { turn(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 56, height: 48)
            }
            .disabled((reading && layout == nil) || (index == 0 && (!paged || sheet == 0)))
            .accessibilityLabel("Previous page")
            .accessibilityIdentifier("previous")
            Spacer()
            VStack(spacing: 1) {
                Button {
                    destination = ""
                    jumping = true
                } label: {
                    Text("Page \(index + 1) of \(book.pdf.pageCount)").font(.subheadline.monospacedDigit())
                }
                .accessibilityHint("Jump to a PDF page")
                if position.mode != .pdf {
                    Button {
                        sourcePeekPage = position.originalPage
                        showingSourcePeek = true
                    } label: {
                        Label("Source page", systemImage: "doc.viewfinder")
                            .font(.caption2.weight(.semibold))
                    }
                    .accessibilityLabel("Peek source page")
                    .accessibilityIdentifier("sourcePeek")
                    .accessibilityFocused($sourcePeekFocused)
                }
                if paged, let count = layout?.sheets.count, count > 1 {
                    Text("Screen \(sheet + 1) of \(count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(theme.accent)
                        .accessibilityIdentifier("sheetCounter")
                }
                HStack(spacing: 6) {
                    Text(chapters.title(page: index)).lineLimit(1)
                    Text("· \(Int((chapterProgress * 100).rounded()))%")
                    if let estimateText {
                        Text("· \(estimateText)")
                    } else {
                        Text("· estimate after a few pages")
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(theme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("chapterStatus")
                if !footnotes.isEmpty {
                    Button {
                        showingFootnotes = true
                    } label: {
                        Label("\(footnotes.count) footnote\(footnotes.count == 1 ? "" : "s")", systemImage: "note.text")
                            .font(.caption2.weight(.semibold))
                    }
                    .accessibilityIdentifier("footnotes")
                }
            }
            .frame(minHeight: 52)
            Spacer()
            Button { turn(1) } label: {
                Image(systemName: "chevron.right").frame(width: 56, height: 48)
            }
            .disabled((reading && layout == nil) || (index == book.pdf.pageCount - 1
                && (!paged || sheet + 1 >= (layout?.sheets.count ?? 0))))
            .accessibilityLabel("Next page")
            .accessibilityIdentifier("next")
        }
        .padding(.horizontal, 10)
        .background(theme.background)
    }

    @ViewBuilder private var original: some View {
        if let page = book.pdf.page(at: index) {
            OriginalPage(pdf: book.pdf, index: pageBinding,
                         lines: showBounds && !reading ? PageExtraction(page: page).lines : [],
                         onTap: { point, size in handleTap(point, width: size.width) })
        } else {
            ContentUnavailableView("Couldn’t load this page", systemImage: "doc.badge.ellipsis")
        }
    }

    @ViewBuilder private var reflow: some View {
        if let layout, let key {
            if let reason = layout.page.fallback {
                VStack(spacing: 0) {
                    Text("Original · \(reason.rawValue)")
                        .font(.footnote).foregroundStyle(theme.accent).padding(.vertical, 6)
                    original
                }
            } else if !layout.sheets.isEmpty {
                if preferences.scrolling {
                    ContinuousText(layouts: layouts, size: key.size, position: position, ink: theme.textInk(preferences.contrast),
                                    paper: theme.background, grainOpacity: preferences.texture ? ReadingPaper.grainOpacity : 0,
                                    increaseContrast: systemContrast == .increased,
                                    highlight: contextTint ? position.anchor : nil,
                                    highlightColor: theme.accent.opacity(0.20),
                                    focusTint: theme.accent,
                                    focusPosition: preferences.focusPosition,
                                    focusBoldness: preferences.focusBoldness,
                                    focusBackgroundOpacity: preferences.focusBackgroundOpacity,
                                    focusFontScale: preferences.focusFontScale, cinematic: cinematic,
                                    onRead: { anchor in
                                        position = ReadingPosition(page: anchor.page, anchor: anchor)
                                    },
                                    onLookup: { word in lookup = LookupTerm(word: word) },
                                    figures: figures, highlights: highlights, selectBlock: selectionHandler)
                        .frame(width: key.size.width, height: key.size.height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(key.size)
                        .simultaneousGesture(
                            SpatialTapGesture(coordinateSpace: .local).onEnded { value in
                                handleTap(value.location, width: viewport.width)
                            }
                        )
                } else {
                    PagedText(layout: layout, sheet: sheet, ink: theme.textInk(preferences.contrast),
                               paper: theme.background, grainOpacity: preferences.texture ? ReadingPaper.grainOpacity : 0,
                               increaseContrast: systemContrast == .increased,
                               highlight: contextTint ? position.anchor : nil,
                               highlightColor: theme.accent.opacity(0.20),
                               focusTint: theme.accent,
                               focusPosition: preferences.focusPosition,
                               focusBoldness: preferences.focusBoldness,
                               focusBackgroundOpacity: preferences.focusBackgroundOpacity,
                               focusFontScale: preferences.focusFontScale, cinematic: cinematic,
                               figures: figures, highlights: highlights, selectBlock: selectionHandler)
                        .frame(width: key.size.width, height: key.size.height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture(count: 2, coordinateSpace: .local)
                                .onEnded { value in
                                    guard let word = word(
                                        at: value.location, layout: layout, key: key
                                    ) else { return }
                                    lookup = LookupTerm(word: word)
                                }
                                .exclusively(
                                    before: SpatialTapGesture(count: 1, coordinateSpace: .local)
                                        .onEnded { value in
                                            handleTap(value.location, width: viewport.width)
                                        }
                                )
                        )
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 24)
                                .onEnded { drag in
                                    let delta = drag.translation
                                    if abs(delta.width) > abs(delta.height) {
                                        turn(delta.width < 0 ? 1 : -1)
                                    }
                                }
                        )
                }
            } else {
                original
            }
        } else {
            ProgressView("Preparing page…")
        }
    }

    @ViewBuilder private var extracted: some View {
        if let page = book.pdf.page(at: index) {
            let result = PageExtraction(page: page)
            if result.text.isEmpty {
                ContentUnavailableView {
                    Label(book.pdf.allowsCopying ? "No selectable text" : "Copying is restricted",
                          systemImage: "doc.viewfinder")
                } description: {
                    Text("You can still read the original PDF page.")
                } actions: {
                    Button("Show original") { position.mode = .pdf }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("\(result.lines.count) lines · \(result.text.count) characters")
                            .font(.caption.monospacedDigit()).foregroundStyle(theme.accent)
                        Text(verbatim: result.text).font(.system(.title3, design: .serif)).lineSpacing(7)
                            .textSelection(.enabled).accessibilityIdentifier("extraction")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(24)
                }
                .id(index)
                .simultaneousGesture(
                    SpatialTapGesture(coordinateSpace: .local).onEnded { value in
                        handleTap(value.location, width: viewport.width)
                    }
                )
            }
        }
    }
}

private extension ReaderView {
    func persist() {
        scrollSave?.cancel()
        save(position, preferences)
    }

    func dismissContext() {
        if contextTint { contextTint = false }
    }

    func scheduleHide() {
        hideTask?.cancel()
        let env = ProcessInfo.processInfo.environment
        let testPaused = env["TEST_LIBRARY"] != nil && env["TEST_AUTO_HIDE"] != "1"
        guard chromeVisible, !testPaused else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, chromeVisible, !showingAppearance, !showingContents,
                  !showingFootnotes, lookup == nil, !jumping, selection == nil, !browsingHighlights else { return }
            chromeVisible = false
        }
    }

    func handleTap(_ point: CGPoint, width: CGFloat) {
        if reading, layout?.page.fallback == nil, let figure = figures.figure(at: point, viewport: viewport) {
            enlargedFigure = figure
            return
        }
        let middle = width / 3..<(width * 2 / 3)
        if middle.contains(point.x) {
            if contextTint {
                contextTint = false
            } else {
                chromeVisible.toggle()
                if chromeVisible { scheduleHide() } else { hideTask?.cancel() }
            }
            return
        }
        guard reading || !chromeVisible else { return }
        if !reading || !preferences.scrolling {
            turn(point.x < width / 3 ? -1 : 1)
        }
    }

    private func word(at point: CGPoint, layout: BookLayout, key: LayoutKey) -> String? {
        let origin = CGPoint(x: (viewport.width - key.size.width) / 2,
                              y: (viewport.height - key.size.height) / 2)
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard local.x >= 0, local.y >= 0, local.x <= key.size.width, local.y <= key.size.height else {
            return nil
        }
        return layout.word(at: local, sheet: sheet)
    }

    func turn(_ delta: Int) {
        dismissContext()
        if paged, let layout, layout.sheets.indices.contains(sheet + delta) {
            position.anchor = layout.anchor(at: layout.sheets[sheet + delta].lowerBound)
        } else {
            go(to: index + delta, last: reading && !preferences.scrolling && delta < 0)
        }
    }

    func go(to target: Int, last: Bool = false) {
        guard (0..<book.pdf.pageCount).contains(target) else { return }
        enteringFromEnd = last && layouts[target] == nil
        let anchor = last ? layouts[target].flatMap { part in
            part.sheets.last.map { part.anchor(at: $0.lowerBound) }
        } : nil
        position = ReadingPosition(page: target, anchor: anchor, mode: position.mode)
        if chromeVisible { scheduleHide() }
    }

    private func load(_ target: Request) async {
        guard !Task.isCancelled else {
            Self.logger.debug("Reflow load cancelled before start page=\(target.page, privacy: .public)")
            return
        }
        guard target == request else {
            Self.logger.debug("Reflow load skipped stale request page=\(target.page, privacy: .public)")
            return
        }
        guard viewport.width > 0, viewport.height > 28 else {
            Self.logger.error("Reflow load blocked by invalid viewport width=\(viewport.width, privacy: .public) height=\(viewport.height, privacy: .public)")
            return
        }
        let page = target.page
        let nearby = [page, page + 1, page - 1].filter { (0..<book.pdf.pageCount).contains($0) }
        let previous = layouts
        let keyChanged = key != target.key
        Self.logger.notice("Reflow load started page=\(page, privacy: .public) nearbyCount=\(nearby.count, privacy: .public) viewportWidth=\(viewport.width, privacy: .public) viewportHeight=\(viewport.height, privacy: .public) layoutWidth=\(target.key.size.width, privacy: .public) layoutHeight=\(target.key.size.height, privacy: .public) keyChanged=\(keyChanged, privacy: .public) cachedLayouts=\(layouts.count, privacy: .public)")
        if keyChanged {
            let current = layouts[page]
            layouts = current.map { [page: $0] } ?? [:]
            key = target.key
        } else {
            layouts = layouts.filter { nearby.contains($0.key) }
        }
        for number in nearby {
            if layouts[number] == nil || keyChanged {
                let part: ReflowPage
                if let cached = previous[number] {
                    part = cached.page
                } else {
                    do {
                        part = try await session.reflow.readingPage(at: number)
                    } catch is CancellationError {
                        Self.logger.debug("Reflow page read cancelled page=\(number, privacy: .public)")
                        return
                    } catch {
                        Self.logger.error("Reflow page read failed page=\(number, privacy: .public) errorType=\(String(reflecting: type(of: error)), privacy: .public)")
                        part = ReflowPage(index: number, bounds: .zero, fallback: .unavailable)
                    }
                }
                guard !Task.isCancelled else {
                    Self.logger.debug("Reflow load cancelled after reading page=\(number, privacy: .public)")
                    return
                }
                guard target == request else {
                    Self.logger.debug("Reflow load discarded stale page=\(number, privacy: .public)")
                    return
                }
                let layout = BookLayout(page: part, size: target.key.size, typography: target.key.type,
                                        source: part.blocks.contains { $0.role == .figure } ? book.pdf.page(at: number)?.pageRef : nil)
                layouts[number] = layout
                let sourceLineCount = part.blocks.reduce(0) { $0 + $1.lines.count }
                Self.logger.notice("Reflow layout prepared page=\(number, privacy: .public) fallback=\(part.fallback?.rawValue ?? "none", privacy: .public) blocks=\(part.blocks.count, privacy: .public) sourceLines=\(sourceLineCount, privacy: .public) layoutLines=\(layout.lines.count, privacy: .public) sheets=\(layout.sheets.count, privacy: .public) layoutWidth=\(target.key.size.width, privacy: .public) layoutHeight=\(target.key.size.height, privacy: .public)")
            }
            if number == page, let layout = layouts[number] {
                Self.logger.notice("Reflow selected layout page=\(number, privacy: .public) lines=\(layout.lines.count, privacy: .public) sheets=\(layout.sheets.count, privacy: .public) mode=\(position.mode.rawValue, privacy: .public)")
                restore(in: layout)
            }
            await Task.yield()
            if Task.isCancelled {
                Self.logger.debug("Reflow load cancelled after page=\(number, privacy: .public)")
                return
            }
        }
        if let current = layouts[page] {
            Self.logger.notice("Reflow load completed page=\(page, privacy: .public) lines=\(current.lines.count, privacy: .public) sheets=\(current.sheets.count, privacy: .public) mode=\(position.mode.rawValue, privacy: .public)")
        } else {
            Self.logger.error("Reflow load completed without selected layout page=\(page, privacy: .public) cachedLayouts=\(layouts.count, privacy: .public)")
        }
    }

    func restore(in layout: BookLayout) {
        if enteringFromEnd, let last = layout.sheets.last {
            position.anchor = layout.anchor(at: last.lowerBound)
        } else if let anchor = position.anchor, layout.lineIndex(for: anchor) == nil {
            Self.logger.error("Reflow anchor could not be restored page=\(layout.page.index, privacy: .public) lines=\(layout.lines.count, privacy: .public) blocks=\(layout.page.blocks.count, privacy: .public); switching to PDF")
            position.mode = .pdf
        }
        enteringFromEnd = false
    }

    func flushReading() {
        guard let since = activeSince else { return }
        let elapsed = Date().timeIntervalSince(since)
        guard elapsed >= 1 else { return }
        let pages = max(1, visitedPages.count)
        stats.record(seconds: elapsed, pages: pages)
        saveStats(elapsed, pages)
        visitedPages = [index]
        activeSince = Date()
    }

    func restoreBrightness() {
        if let original = originalBrightness, let applied = appliedBrightness,
           BrightnessControl.shouldRestore(current: UIScreen.main.brightness, applied: applied) {
            UIScreen.main.brightness = original
        }
        originalBrightness = nil
        dragStartBrightness = nil
        appliedBrightness = nil
    }
}

private struct ChapterProgressBar: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(color.opacity(0.12))
                Rectangle().fill(color)
                    .frame(width: max(2, proxy.size.width * min(1, max(0, progress))))
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Chapter progress")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
        .accessibilityIdentifier("chapterProgressBar")
    }
}

private struct TableOfContentsView: View {
    let chapters: [Chapter]
    let bookTitle: String
    let pageCount: Int
    let currentPage: Int
    let theme: ReaderPreferences.Theme
    let select: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if chapters.count > 1 {
                    ForEach(chapters) { chapter in
                        Button {
                            select(chapter.page)
                            dismiss()
                        } label: {
                            HStack {
                                Text(chapter.title)
                                Spacer()
                                Text("Page \(chapter.page + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }
                } else {
                    ForEach(0..<pageCount, id: \.self) { page in
                        Button {
                            select(page)
                            dismiss()
                        } label: {
                            HStack {
                                Text(page == currentPage ? "Current page" : "Page \(page + 1)")
                                Spacer()
                                if page == currentPage {
                                    Image(systemName: "bookmark.fill").foregroundStyle(theme.accent)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle(chapters.count > 1 ? "Contents" : bookTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .foregroundStyle(theme.ink)
        .tint(theme.ink)
        .preferredColorScheme(theme.scheme)
        .presentationDetents([.medium, .large])
    }
}

private struct LookupOverlay: View {
    let term: String
    let theme: ReaderPreferences.Theme
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.28).ignoresSafeArea()
                .onTapGesture(perform: dismiss)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                Capsule().fill(theme.ink.opacity(0.25)).frame(width: 36, height: 5).padding(.top, 8)
                HStack {
                    Text("Look up “\(term)”").font(.headline)
                    Spacer()
                    Button("Close", action: dismiss)
                        .accessibilityIdentifier("closeLookup")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20).onEnded { value in
                        if value.translation.height > 50 { dismiss() }
                    }
                )
                Divider()
                Group {
                    if UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: term) {
                        DictionaryView(term: term)
                    } else {
                        ContentUnavailableView {
                            Label("No offline definition", systemImage: "character.book.closed")
                        } description: {
                            Text("No dictionary is available for “\(term)”. Check that a dictionary for this language is downloaded in iOS Settings.")
                        }
                        .accessibilityIdentifier("noDefinition")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 460)
            .background(theme.background, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.ink.opacity(0.15)))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("lookupCard")
        }
        .foregroundStyle(theme.ink)
        .tint(theme.ink)
        .preferredColorScheme(theme.scheme)
    }
}

private struct FootnotesOverlay: View {
    let notes: [ReaderNote]
    let theme: ReaderPreferences.Theme
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.28).ignoresSafeArea()
                .onTapGesture(perform: dismiss)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                Capsule().fill(theme.ink.opacity(0.25)).frame(width: 36, height: 5).padding(.top, 8)
                HStack {
                    Text("Footnotes").font(.headline)
                    Spacer()
                    Button("Close", action: dismiss)
                        .accessibilityIdentifier("closeFootnotes")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20).onEnded { value in
                        if value.translation.height > 50 { dismiss() }
                    }
                )
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(notes) { note in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(note.marker).font(.caption.weight(.bold)).foregroundStyle(theme.accent)
                                Text(note.text).font(.callout)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(16)
                }
            }
            .frame(height: 360)
            .background(theme.background, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.ink.opacity(0.15)))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("footnotesCard")
        }
        .foregroundStyle(theme.ink)
        .tint(theme.ink)
        .preferredColorScheme(theme.scheme)
    }
}

private struct DictionaryView: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(_ controller: UIReferenceLibraryViewController, context: Context) {}
}
