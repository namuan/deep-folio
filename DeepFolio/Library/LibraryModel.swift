import Foundation
import Observation

@MainActor
@Observable
final class LibraryModel {
    struct Session: Identifiable {
        let id: String
        let document: OpenDocument
        let reflow: ReflowEngine
        let position: ReadingPosition
        let preferences: ReaderPreferences
        let restored: Bool
        let stats: ReadingStats

        let store: LibraryStore

        @MainActor
        init(store: LibraryStore, book: Book, password: String? = nil) throws {
            self.store = store
            id = book.id
            document = try OpenDocument(file: store.file(for: book), book: book, password: password)
            reflow = ReflowEngine(store: store, book: book)
            preferences = try store.preferences()
            if let saved = try store.position(for: book.id), saved.originalPage == document.initialPage,
               (0..<document.pdf.pageCount).contains(saved.page) {
                position = saved
                restored = saved.originalPage > 0 || saved.anchor != nil
            } else {
                position = ReadingPosition(page: document.initialPage)
                restored = false
            }
            stats = try store.readingStats(for: book.id)
        }
    }

    private(set) var store: LibraryStore?
    private(set) var books: [Book] = []
    private(set) var tagsByBook: [String: [String]] = [:]
    var selectedTag: String?
    private(set) var importing: Task<Void, Never>?
    private(set) var loading = true
    var session: Session?
    var passwordRequest: Book?
    var message: String?
    private var unlocked: Session?
    private var incoming: [URL] = []

    var availableTags: [String] {
        Set(tagsByBook.values.flatMap { $0 }).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var visibleBooks: [Book] {
        guard let selectedTag else { return books }
        return books.filter { book in
            tagsByBook[book.id, default: []].contains { $0.localizedCaseInsensitiveCompare(selectedTag) == .orderedSame }
        }
    }

    private var root: URL {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["TEST_LIBRARY"], let id = UUID(uuidString: value) {
            return URL.temporaryDirectory.appending(path: id.uuidString)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "DeepFolio")
    }

    func load() async {
        guard store == nil else { return }
        loading = true
        do {
            let directory = root
            let library = try await Task.detached { try LibraryStore(root: directory) }.value
            books = try await library.books()
            tagsByBook = try await library.tagIndex()
            store = library
            if incoming.isEmpty, let id = try library.activeBookID() {
                if let item = books.first(where: { $0.id == id && !$0.locked }),
                   let resumed = try? Session(store: library, book: item) {
                    session = resumed
                } else {
                    try library.closeReader()
                }
            }
        } catch { report(error) }
        loading = false
        receiveNext()
    }

    func receive(_ url: URL) {
        incoming.append(url)
        if session != nil { close() } else { receiveNext() }
    }

    private func receiveNext() {
        guard !incoming.isEmpty, store != nil, !loading, importing == nil, session == nil,
              passwordRequest == nil, message == nil else { return }
        startImport(incoming.removeFirst())
    }

    func startImport(_ source: URL? = nil) {
        guard let store, importing == nil else { return }
        importing = Task {
            defer {
                importing = nil
                receiveNext()
            }
            do {
                let item: Book
                if let source {
                    item = try await store.importPDF(source)
                } else {
                    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: folder) }
                    let sample = folder.appending(path: "The quiet hour.pdf")
                    try SampleBook.make().write(to: sample)
                    item = try await store.importPDF(sample)
                }
                books = try await store.books()
                tagsByBook = try await store.tagIndex()
                if !Task.isCancelled && incoming.isEmpty { open(item) }
            } catch is CancellationError {
                return
            } catch { report(error) }
        }
    }

    func open(_ item: Book) {
        guard let store else { return }
        do {
            session = try Session(store: store, book: item)
        } catch OpenDocument.OpenError.locked {
            passwordRequest = item
        } catch { report(error) }
    }

    func unlock(_ item: Book, password: String) throws {
        guard let store else { return }
        unlocked = try Session(store: store, book: item, password: password)
        passwordRequest = nil
    }

    func passwordDismissed() {
        session = unlocked
        unlocked = nil
        receiveNext()
    }

    func save(_ position: ReadingPosition, preferences: ReaderPreferences, in reading: Session) {
        guard session?.document === reading.document else { return }
        do {
            try store?.saveReading(position, preferences: preferences, for: reading.id,
                                   pageCount: reading.document.pdf.pageCount)
        } catch { report(error) }
    }

    func addReading(seconds: Double, pages: Int, in reading: Session) {
        guard session?.document === reading.document else { return }
        do {
            try store?.addReading(seconds: seconds, pages: pages, for: reading.id)
        } catch { report(error) }
    }

    func close() {
        session = nil
        do { try store?.closeReader() } catch { report(error) }
    }

    func refresh() async {
        guard let store else { return }
        do {
            books = try await store.books()
            tagsByBook = try await store.tagIndex()
            if let selectedTag, !availableTags.contains(where: { $0.localizedCaseInsensitiveCompare(selectedTag) == .orderedSame }) {
                self.selectedTag = nil
            }
        } catch { report(error) }
        receiveNext()
    }

    func setTags(_ tags: [String], for item: Book) async {
        guard let store else { return }
        do {
            try await store.setTags(tags, for: item.id)
            tagsByBook = try await store.tagIndex()
            if let selectedTag, !availableTags.contains(where: { $0.localizedCaseInsensitiveCompare(selectedTag) == .orderedSame }) {
                self.selectedTag = nil
            }
        } catch { report(error) }
    }

    func remove(_ item: Book) async {
        guard let store else { return }
        loading = true
        do { try await store.remove(item) }
        catch { report(error) }
        loading = false
        await refresh()
    }

    func report(_ error: Error) {
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
            message = "Your iPhone is out of space. Free some storage and try again."
        } else {
            message = error.localizedDescription
        }
    }
}
