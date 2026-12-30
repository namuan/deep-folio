import SwiftUI
import UniformTypeIdentifiers

struct BookHighlight: Codable, Identifiable, Equatable {
    struct Part: Codable, Equatable {
        let anchor: Passage
        let lastPage: Int
        let text: String
    }

    let id: UUID
    let parts: [Part]
    var text: String { parts.map(\.text).joined(separator: "\n\n") }
    var start: Passage { parts[0].anchor }
    var reference: String {
        let first = start.sourcePage + 1
        let last = (parts.last?.lastPage ?? start.sourcePage) + 1
        return first == last ? "Page \(first)" : "Pages \(first)–\(last)"
    }

    static func markdown(_ marks: [Self], title: String, chapters: ChapterMap) -> String {
        func escape(_ text: String) -> String {
            text.map { "\\`*_[]<>#|~".contains($0) ? "\\\($0)" : String($0) }.joined()
        }
        let entries = marks.map { mark in
            let chapter = chapters.title(page: mark.start.sourcePage)
            let quote = mark.text.components(separatedBy: .newlines).map { "> " + escape($0) }.joined(separator: "\n")
            return "## \(escape(chapter)) · \(mark.reference)\n\n\(quote)"
        }
        return (["# " + escape(title)] + entries).joined(separator: "\n\n") + "\n"
    }
}

struct SelectionText: Identifiable {
    private struct Segment {
        let page: Int
        let block: Int
        let value: ReflowBlock
        let range: NSRange
    }
    let id = UUID()
    private var segments: [Segment] = []
    private(set) var text = ""
    private(set) var initial = NSRange(location: 0, length: 0)

    init(pages: [ReflowPage], focus: ParagraphFocus.Key? = nil) {
        for page in pages {
            guard page.fallback == nil else { break }
            for (index, block) in page.blocks.enumerated() {
                guard block.role != .figure else { continue }
                let string = block.text
                guard !string.isEmpty else { continue }
                if !text.isEmpty { text += "\n\n" }
                let range = NSRange(location: text.utf16.count, length: string.utf16.count)
                segments.append(Segment(page: page.index, block: index, value: block, range: range))
                if focus == ParagraphFocus.Key(page: page.index, block: index) { initial = range }
                text += string
            }
        }
    }

    func highlight(_ range: NSRange) -> BookHighlight? {
        guard range.location >= 0, range.location <= text.utf16.count, range.length > 0,
              range.length <= text.utf16.count - range.location, Range(range, in: text) != nil else { return nil }
        let parts = segments.compactMap { segment -> BookHighlight.Part? in
            let overlap = NSIntersectionRange(segment.range, range)
            guard overlap.length > 0 else { return nil }
            let joined = segment.value.joined
            let offset = overlap.location - segment.range.location
            guard let first = joined.starts.lastIndex(where: { $0 <= offset }),
                  let last = joined.starts.lastIndex(where: { $0 < offset + overlap.length }) else { return nil }
            let line = segment.value.lines[first]
            let anchor = Passage(page: segment.page, block: segment.block, offset: offset, sourcePage: line.page,
                                 rect: line.bounds, context: String((joined.text as NSString).substring(from: offset).prefix(32)))
            return .init(anchor: anchor, lastPage: segment.value.lines[last].page, text: (text as NSString).substring(with: overlap))
        }
        guard parts.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        return BookHighlight(id: UUID(), parts: parts)
    }
}

private struct SelectablePassage: UIViewRepresentable {
    let selection: SelectionText
    @Binding var range: NSRange

    final class Coordinator: NSObject, UITextViewDelegate {
        let range: Binding<NSRange>
        init(_ range: Binding<NSRange>) { self.range = range }
        func textViewDidChangeSelection(_ textView: UITextView) {
            range.wrappedValue = textView.selectedRange
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($range) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.font = .preferredFont(forTextStyle: .title3)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 32, right: 16)
        view.text = selection.text
        view.accessibilityIdentifier = "selectionText"
        view.delegate = context.coordinator
        DispatchQueue.main.async {
            view.becomeFirstResponder()
            view.selectedRange = selection.initial
            view.scrollRangeToVisible(NSRange(location: selection.initial.location, length: 1))
        }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {}
}

struct PassagePicker: View {
    let selection: SelectionText
    let save: (BookHighlight) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var range = NSRange(location: 0, length: 0)
    @State private var failed = false

    var body: some View {
        NavigationStack {
            SelectablePassage(selection: selection, range: $range)
                .navigationTitle("Select text").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button {
                            guard let selected = Range(range, in: selection.text) else { return }
                            UIPasteboard.general.string = String(selection.text[selected])
                            dismiss()
                        } label: { Text("Copy") }
                        .accessibilityIdentifier("copySelection")
                        .disabled(range.length == 0)
                        Spacer()
                        Button {
                            guard let mark = selection.highlight(range) else { return }
                            do { try save(mark); dismiss() } catch { failed = true }
                        } label: { Text("Highlight") }
                        .accessibilityIdentifier("saveHighlight")
                        .disabled(selection.highlight(range) == nil)
                    }
                }
                .alert("Couldn’t save highlight", isPresented: $failed) { Button("OK") {} }
        }
    }
}

private struct MarkdownHighlights: Transferable {
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "md") ?? .plainText) { value in
            Data(value.text.utf8)
        }.suggestedFileName("Highlights.md")
    }
}

struct HighlightsBrowser: View {
    let title: String
    let chapters: ChapterMap
    let marks: [BookHighlight]
    let jump: (BookHighlight) -> Void
    let remove: (UUID) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List(marks) { mark in
                Button {
                    jump(mark)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(chapters.title(page: mark.start.sourcePage)) · \(mark.reference)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(mark.text).foregroundStyle(.primary)
                    }.padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("highlightRow")
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        do { try remove(mark.id) } catch { failed = true }
                    }
                }
            }
            .overlay {
                if marks.isEmpty {
                    ContentUnavailableView("No highlights", systemImage: "highlighter",
                                           description: Text("Press and hold a paragraph in Reflow to select text."))
                }
            }
            .navigationTitle("Highlights")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if !marks.isEmpty {
                    ToolbarItem(placement: .bottomBar) {
                        ShareLink(item: MarkdownHighlights(text: BookHighlight.markdown(marks, title: title, chapters: chapters)),
                                  preview: SharePreview("Highlights.md")) {
                            Label("Export Markdown", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon)
                        }.accessibilityIdentifier("exportHighlights")
                    }
                }
            }
            .alert("Couldn’t remove highlight", isPresented: $failed) { Button("OK") {} }
        }
    }
}
