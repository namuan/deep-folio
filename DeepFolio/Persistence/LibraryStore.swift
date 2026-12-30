import GRDB
import PDFKit

struct Book: Identifiable, Codable, Sendable, FetchableRecord, PersistableRecord {
    let id: String
    let digest: String
    let title: String
    let locked: Bool
    let pageCount: Int
    let pageIndex: Int
    let touched: Date
    var staged: String?
}

actor LibraryStore {
    private let database: DatabaseQueue
    private let originals: URL
    private let staging: URL

    init(root: URL) throws {
        let files = FileManager.default
        originals = root.appending(path: "Originals", directoryHint: .isDirectory)
        staging = root.appending(path: "Staging", directoryHint: .isDirectory)
        for folder in [originals, staging] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        database = try DatabaseQueue(path: root.appending(path: "Library.sqlite").path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library-v1") { db in
            try db.execute(sql: """
                CREATE TABLE book (
                    id TEXT PRIMARY KEY NOT NULL,
                    digest TEXT NOT NULL UNIQUE,
                    title TEXT NOT NULL,
                    locked BOOLEAN NOT NULL,
                    pageCount INTEGER NOT NULL,
                    pageIndex INTEGER NOT NULL,
                    touched DATETIME NOT NULL,
                    staged TEXT
                );
                CREATE TABLE cover (
                    bookID TEXT PRIMARY KEY NOT NULL REFERENCES book(id) ON DELETE CASCADE,
                    jpeg BLOB NOT NULL
                );
                """)
        }
        migrator.registerMigration("reflow-v1") { db in
            try db.execute(sql: """
                CREATE TABLE reflowPage (
                    bookID TEXT NOT NULL REFERENCES book(id) ON DELETE CASCADE,
                    page INTEGER NOT NULL,
                    version INTEGER NOT NULL,
                    content BLOB NOT NULL,
                    PRIMARY KEY(bookID, page)
                ) WITHOUT ROWID;
                """)
        }
        migrator.registerMigration("reader-v1") { db in
            try db.execute(sql: """
                CREATE TABLE readingPosition (
                    bookID TEXT PRIMARY KEY NOT NULL REFERENCES book(id) ON DELETE CASCADE,
                    position BLOB NOT NULL
                );
                CREATE TABLE reader (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    activeBook TEXT REFERENCES book(id) ON DELETE SET NULL,
                    preferences BLOB NOT NULL
                );
                """)
        }
        migrator.registerMigration("reading-session-v1") { db in
            try db.execute(sql: """
                CREATE TABLE readingStats (
                    bookID TEXT PRIMARY KEY NOT NULL REFERENCES book(id) ON DELETE CASCADE,
                    seconds REAL NOT NULL,
                    pages INTEGER NOT NULL
                );
                """)
        }
        migrator.registerMigration("book-tags-v1") { db in
            try db.execute(sql: """
                CREATE TABLE bookTag (
                    bookID TEXT NOT NULL REFERENCES book(id) ON DELETE CASCADE,
                    name TEXT NOT NULL COLLATE NOCASE CHECK (length(trim(name)) > 0),
                    PRIMARY KEY(bookID, name)
                ) WITHOUT ROWID;
                CREATE INDEX bookTagName ON bookTag(name COLLATE NOCASE);
                """)
        }
        migrator.registerMigration("highlights-v1") { db in
            try db.execute(sql: """
                CREATE TABLE highlight (
                    id TEXT PRIMARY KEY NOT NULL,
                    bookID TEXT NOT NULL REFERENCES book(id) ON DELETE CASCADE,
                    parts BLOB NOT NULL,
                    UNIQUE(bookID, parts)
                );
                """)
        }
        try migrator.migrate(database)
        let records = try database.read { try Book.fetchAll($0) }
        for record in records where record.staged != nil {
            try Self.publish(record, staging: staging, originals: originals, database: database)
        }
        let known = Set(records.map(\.id))
        for directory in [staging, originals] {
            for url in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                let id = url.deletingPathExtension().lastPathComponent
                guard url.pathExtension == "pdf", UUID(uuidString: id) != nil else { continue }
                if directory == staging || !known.contains(id) { try files.removeItem(at: url) }
            }
        }
    }

    nonisolated func file(for book: Book) -> URL {
        originals.appending(path: book.id + ".pdf")
    }

    func books() throws -> [Book] {
        try database.read { try Book.order(Column("touched").desc).fetchAll($0) }
    }

    func tags(for bookID: String) throws -> [String] {
        try database.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM bookTag WHERE bookID = ? ORDER BY name COLLATE NOCASE", arguments: [bookID])
        }
    }

    func tagIndex() throws -> [String: [String]] {
        try database.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT bookID, name FROM bookTag ORDER BY name COLLATE NOCASE, bookID")
            var index: [String: [String]] = [:]
            for row in rows {
                let bookID: String = row["bookID"]
                let name: String = row["name"]
                index[bookID, default: []].append(name)
            }
            return index
        }
    }

    func setTags(_ tags: [String], for bookID: String) throws {
        var normalized: [String] = []
        var seen: Set<String> = []
        for raw in tags {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
            normalized.append(name)
        }
        normalized.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        try database.write { db in
            guard try Book.fetchOne(db, key: bookID) != nil else { return }
            try db.execute(sql: "DELETE FROM bookTag WHERE bookID = ?", arguments: [bookID])
            for name in normalized {
                try db.execute(sql: "INSERT OR IGNORE INTO bookTag (bookID, name) VALUES (?, ?)", arguments: [bookID, name])
            }
        }
    }

    func importPDF(_ source: URL) throws -> Book {
        var book = try stage(source)
        try Self.publish(book, staging: staging, originals: originals, database: database)
        book.staged = nil
        return book
    }

    func stage(_ source: URL) throws -> Book {
        try Task.checkCancellation()
        let name = UUID().uuidString + ".pdf"
        let copy = staging.appending(path: name)
        var checkpointed = false
        defer { if !checkpointed { try? FileManager.default.removeItem(at: copy) } }
        let digest = try PDFImport.copy(source, to: copy)
        try Task.checkCancellation()
        var book: Book
        if let existing = try database.read({ try Book.filter(Column("digest") == digest).fetchOne($0) }) {
            if existing.staged == nil && FileManager.default.fileExists(atPath: file(for: existing).path) {
                return existing
            }
            book = existing
            book.staged = name
        } else {
            book = try PDFImport.inspect(copy, source: source, digest: digest)
        }
        try Task.checkCancellation()
        try database.write { try book.save($0) }
        checkpointed = true
        return book
    }

    private static func publish(_ book: Book, staging: URL, originals: URL, database: DatabaseQueue) throws {
        guard let name = book.staged else { return }
        let source = staging.appending(path: name)
        let destination = originals.appending(path: book.id + ".pdf")
        let files = FileManager.default
        if !files.fileExists(atPath: destination.path), files.fileExists(atPath: source.path) {
            try files.moveItem(at: source, to: destination)
        }
        try database.write { db in
            try db.execute(sql: "UPDATE book SET staged = NULL WHERE id = ?", arguments: [book.id])
        }
    }

    nonisolated func savePage(_ index: Int, for id: String, count: Int) throws {
        guard (0..<count).contains(index) else { return }
        try database.write { db in
            try db.execute(sql: "UPDATE book SET pageIndex = ?, pageCount = ?, touched = ? WHERE id = ?",
                           arguments: [index, count, Date(), id])
        }
    }

    nonisolated func readingStats(for id: String) throws -> ReadingStats {
        try database.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT seconds, pages FROM readingStats WHERE bookID = ?",
                                              arguments: [id]) else { return ReadingStats() }
            return ReadingStats(seconds: row["seconds"], pages: row["pages"])
        }
    }

    nonisolated func addReading(seconds: Double, pages: Int, for id: String) throws {
        guard seconds.isFinite, seconds > 0 else { return }
        try database.write { db in
            guard let book = try Book.fetchOne(db, key: id), !book.locked else { return }
            try db.execute(sql: """
                INSERT INTO readingStats (bookID, seconds, pages) VALUES (?, ?, ?)
                ON CONFLICT(bookID) DO UPDATE SET seconds = seconds + excluded.seconds, pages = pages + excluded.pages
                """, arguments: [id, seconds, max(0, pages)])
        }
    }

    nonisolated func highlights(for bookID: String) throws -> [BookHighlight] {
        try database.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT id, parts FROM highlight WHERE bookID = ?", arguments: [bookID])
            return try rows.map { row -> BookHighlight in
                let parts = try JSONDecoder().decode([BookHighlight.Part].self, from: row["parts"])
                guard !parts.isEmpty, let id = UUID(uuidString: row["id"]) else { throw CocoaError(.fileReadCorruptFile) }
                return BookHighlight(id: id, parts: parts)
            }.sorted {
                ($0.start.page, $0.start.block, $0.start.offset) < ($1.start.page, $1.start.block, $1.start.offset)
            }
        }
    }

    nonisolated func saveHighlight(_ mark: BookHighlight, for bookID: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(mark.parts)
        try database.write { db in
            guard !mark.parts.isEmpty, let book = try Book.fetchOne(db, key: bookID), !book.locked else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try db.execute(sql: "INSERT INTO highlight (id, bookID, parts) VALUES (?, ?, ?) ON CONFLICT(bookID, parts) DO NOTHING",
                           arguments: [mark.id.uuidString, bookID, data])
        }
    }

    nonisolated func deleteHighlight(_ id: UUID, for bookID: String) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM highlight WHERE id = ? AND bookID = ?", arguments: [id.uuidString, bookID])
        }
    }

    nonisolated func activeBookID() throws -> String? {
        try database.read { try String.fetchOne($0, sql: "SELECT activeBook FROM reader WHERE id = 1") }
    }

    nonisolated func closeReader() throws {
        try database.write { try $0.execute(sql: "UPDATE reader SET activeBook = NULL") }
    }

    nonisolated func position(for id: String) throws -> ReadingPosition? {
        let data = try database.read { db in
            try Data.fetchOne(db, sql: "SELECT position FROM readingPosition WHERE bookID = ?", arguments: [id])
        }
        return data.flatMap { try? JSONDecoder().decode(ReadingPosition.self, from: $0) }
    }

    nonisolated func preferences() throws -> ReaderPreferences {
        let data = try database.read { try Data.fetchOne($0, sql: "SELECT preferences FROM reader WHERE id = 1") }
        return data.flatMap { try? JSONDecoder().decode(ReaderPreferences.self, from: $0) } ?? ReaderPreferences()
    }

    nonisolated func saveReading(_ position: ReadingPosition, preferences: ReaderPreferences, for id: String, pageCount: Int) throws {
        let settings = try JSONEncoder().encode(preferences)
        try database.write { db in
            guard let book = try Book.fetchOne(db, key: id), pageCount > 0, (0..<pageCount).contains(position.page),
                  (0..<pageCount).contains(position.originalPage) else { return }
            var stored = position
            if book.locked { stored.anchor = nil }
            let data = try JSONEncoder().encode(stored)
            try db.execute(sql: "UPDATE book SET pageIndex = ?, pageCount = ?, touched = ? WHERE id = ?",
                           arguments: [stored.originalPage, pageCount, Date(), id])
            try db.execute(sql: "INSERT OR REPLACE INTO readingPosition VALUES (?, ?)", arguments: [id, data])
            try db.execute(sql: "INSERT OR REPLACE INTO reader VALUES (1, ?, ?)", arguments: [book.locked ? nil : id, settings])
        }
    }

    nonisolated func cachedIndices(for id: String) throws -> Set<Int> {
        try database.read { db in
            try Int.fetchSet(db, sql: "SELECT page FROM reflowPage WHERE bookID = ? AND version = ?",
                             arguments: [id, ReflowEngine.version])
        }
    }

    nonisolated func cachedPage(_ index: Int, for id: String) throws -> ReflowPage? {
        let data = try database.read { db in
            try Data.fetchOne(db, sql: "SELECT content FROM reflowPage WHERE bookID = ? AND page = ? AND version = ?",
                              arguments: [id, index, ReflowEngine.version])
        }
        guard let data, let page = try? JSONDecoder().decode(ReflowPage.self, from: data),
              page.index == index, !page.bounds.isEmpty, !page.bounds.isInfinite, !page.continuesPrevious,
              (page.fallback == nil) == !page.blocks.isEmpty,
              page.blocks.allSatisfy({ block in
                  !block.lines.isEmpty && block.lines.allSatisfy { line in
                      line.page == index && !line.text.isEmpty && !line.bounds.isEmpty && !line.bounds.isInfinite
                          && (block.role != .figure || page.bounds.contains(line.bounds))
                  }
              }) else { return nil }
        return page
    }

    nonisolated func cache(_ page: ReflowPage, for id: String) throws {
        let data = try JSONEncoder().encode(page)
        try database.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO reflowPage (bookID, page, version, content)
                SELECT id, ?, ?, ? FROM book WHERE id = ? AND locked = 0
                """, arguments: [page.index, ReflowEngine.version, data, id])
        }
    }

    func cover(for book: Book) throws -> Data? {
        guard !book.locked else { return nil }
        try Task.checkCancellation()
        if let cached = try database.read({ db in
            try Data.fetchOne(db, sql: "SELECT jpeg FROM cover WHERE bookID = ?", arguments: [book.id])
        }) { return cached }
        guard let pdf = PDFDocument(url: file(for: book)), !pdf.isEncrypted,
              let first = pdf.page(at: 0) else { return nil }
        let preview = first.thumbnail(of: CGSize(width: 136, height: 184), for: .cropBox)
        guard let data = preview.jpegData(compressionQuality: 0.8) else { return nil }
        try Task.checkCancellation()
        try database.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO cover SELECT id, ? FROM book WHERE id = ?", arguments: [data, book.id])
        }
        return data
    }

    func remove(_ book: Book) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM book WHERE id = ?", arguments: [book.id])
        }
        let url = file(for: book)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        if let name = book.staged {
            let url = staging.appending(path: name)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
}
