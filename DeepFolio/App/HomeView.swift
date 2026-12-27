import SwiftUI
import UniformTypeIdentifiers

enum Paper {
    static let background = Color(red: 0.975, green: 0.957, blue: 0.908)
    static let ink = Color(red: 0.13, green: 0.28, blue: 0.24)
    static let ochre = Color(red: 0.62, green: 0.36, blue: 0.15)
}

struct HomeView: View {
    @State private var library = LibraryModel()
    @State private var picking = false
    @State private var removing: Book?
    @State private var editingTagsFor: Book?

    var body: some View {
        VStack(spacing: 0) {
            if library.store == nil {
                Spacer()
                if library.loading {
                    ProgressView("Opening library…")
                } else {
                    Button("Retry opening library") { Task { await library.load() } }
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            Image(systemName: "book.pages").foregroundStyle(Paper.ochre)
                            Text("Deep Folio").font(.system(.largeTitle, design: .serif, weight: .medium))
                        }
                        .font(.title)
                        .padding(.top, 18)
                        Divider()
                        if library.books.isEmpty {
                            emptyShelf
                        } else if let store = library.store {
                            Text("ON THIS IPHONE  ·  \(library.books.count)")
                                .font(.caption.weight(.semibold)).tracking(1.4)
                                .foregroundStyle(Paper.ochre)
                            if !library.availableTags.isEmpty {
                                TagFilterBar(tags: library.availableTags, selected: library.selectedTag) { library.selectedTag = $0 }
                            }
                            if library.visibleBooks.isEmpty {
                                Text("No books with this tag")
                                    .foregroundStyle(Paper.ink.opacity(0.8))
                                    .frame(maxWidth: .infinity, minHeight: 100)
                            } else {
                                LazyVStack(spacing: 16) {
                                    ForEach(library.visibleBooks) { book in
                                        BookRow(book: book, tags: library.tagsByBook[book.id] ?? [], store: store,
                                                open: { library.open(book) }, editTags: { editingTagsFor = book },
                                                remove: { removing = book })
                                        Divider()
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                }
                .disabled(library.importing != nil || library.loading)
                .scrollBounceBehavior(.basedOnSize)
                importBar
            }
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(Paper.ink)
        .background(Paper.background)
        .tint(Paper.ink)
        .preferredColorScheme(.light)
        .task { await library.load() }
        .onOpenURL { library.receive($0) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            do { library.receive(try result.get()) }
            catch { library.report(error) }
        }
        .sheet(item: $editingTagsFor) { book in
            TagEditor(tags: library.tagsByBook[book.id] ?? []) { tags in
                Task {
                    await library.setTags(tags, for: book)
                    editingTagsFor = nil
                }
            }
        }
        .fullScreenCover(item: $library.session, onDismiss: { Task { await library.refresh() } }) { reading in
            ReaderView(session: reading, close: library.close, save: { position, preferences in
                library.save(position, preferences: preferences, in: reading)
            }, saveStats: { seconds, pages in
                library.addReading(seconds: seconds, pages: pages, in: reading)
            })
        }
        .sheet(item: $library.passwordRequest, onDismiss: library.passwordDismissed) { book in
            PasswordView(title: book.title) { try library.unlock(book, password: $0) }
                .presentationDetents([.medium, .large])
        }
        .alert("Remove from library?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { book in
            Button("Remove book", role: .destructive) { Task { await library.remove(book) } }
            Button("Cancel", role: .cancel) {}
        } message: { book in
            Text("Remove “\(book.title)” and its reading progress from this iPhone? The source PDF won’t change.")
        }
        .alert("Library", isPresented: Binding(
            get: { library.message != nil && library.session == nil },
            set: { if !$0 { library.message = nil } }
        )) {
            Button("OK", role: .cancel) { Task { await library.refresh() } }
        } message: { Text(library.message ?? "") }
    }

    private var emptyShelf: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 54, weight: .light))
                .foregroundStyle(Paper.ochre).accessibilityHidden(true)
            Text("Your library is empty").font(.system(.title2, design: .serif))
            Text("Import a PDF to read offline. Your books and reading progress stay on this iPhone.")
                .foregroundStyle(Paper.ink.opacity(0.8))
                .frame(maxWidth: 300)
            Button { library.startImport() } label: {
                Label("Add a sample book", systemImage: "plus").frame(minHeight: 44)
            }
            .accessibilityIdentifier("sample")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private var importBar: some View {
        Group {
            if let task = library.importing {
                HStack {
                    ProgressView()
                    Text("Importing PDF…")
                    Spacer()
                    Button("Cancel") { task.cancel() }
                }
                .frame(minHeight: 54)
            } else {
                Button { picking = true } label: {
                    Label("Import PDF", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Paper.ink, in: Capsule())
                        .foregroundStyle(.white)
                }
                .disabled(library.loading)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }
}

private struct BookRow: View {
    let book: Book
    let tags: [String]
    let store: LibraryStore
    let open: () -> Void
    let editTags: () -> Void
    let remove: () -> Void
    @State private var cover: UIImage?

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 16) {
                    ZStack {
                        if let cover {
                            Image(uiImage: cover).resizable().scaledToFit()
                        } else {
                            Rectangle().fill(Paper.ink.opacity(0.08))
                            Image(systemName: book.locked ? "lock" : "doc.text").font(.title2)
                        }
                    }
                    .frame(width: 76, height: 104)
                    .shadow(color: .black.opacity(0.1), radius: 3, y: 2)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: book.title).font(.system(.headline, design: .serif)).lineLimit(3)
                        if book.pageCount > 0 {
                            Text("Page \(book.pageIndex + 1) of \(book.pageCount)").font(.subheadline.monospacedDigit())
                            ProgressView(value: Double(book.pageIndex + 1), total: Double(book.pageCount))
                                .tint(Paper.ochre).accessibilityHidden(true)
                        } else {
                            Text("Password required").font(.subheadline)
                        }
                        if !tags.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(tags, id: \.self) { tag in
                                    Text(tag)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(Paper.ink.opacity(0.08), in: Capsule())
                                        .accessibilityIdentifier("bookTag-\(tag)")
                                }
                            }
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("book")
            Button(action: editTags) {
                Image(systemName: "tag").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Edit tags for \(book.title)")
            .accessibilityIdentifier("editTags")
            Button(action: remove) {
                Image(systemName: "trash").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Remove \(book.title)")
            .accessibilityIdentifier("remove")
        }
        .task(id: book.id) {
            if let data = try? await store.cover(for: book), !Task.isCancelled { cover = UIImage(data: data) }
        }
    }
}

private struct TagFilterBar: View {
    let tags: [String]
    let selected: String?
    let select: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { select(nil) } label: {
                    Text("All")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(selected == nil ? Paper.ink : Paper.ink.opacity(0.08), in: Capsule())
                        .foregroundStyle(selected == nil ? .white : Paper.ink)
                }
                .accessibilityIdentifier("filter-all")
                ForEach(tags, id: \.self) { tag in
                    Button { select(tag) } label: {
                        Text(tag)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(selected?.localizedCaseInsensitiveCompare(tag) == .orderedSame ? Paper.ink : Paper.ink.opacity(0.08), in: Capsule())
                            .foregroundStyle(selected?.localizedCaseInsensitiveCompare(tag) == .orderedSame ? .white : Paper.ink)
                    }
                    .accessibilityIdentifier("filter-\(tag)")
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct TagEditor: View {
    let save: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value: String

    init(tags: [String], save: @escaping ([String]) -> Void) {
        self.save = save
        _value = State(initialValue: tags.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("e.g. Read next, Research", text: $value)
                    .accessibilityIdentifier("tagInput")
                Text("Separate tags with commas. Tags stay on this iPhone.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Edit tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(value.components(separatedBy: ",")) }
                        .accessibilityIdentifier("saveTags")
                }
            }
        }
    }
}

private struct PasswordView: View {
    let title: String
    let unlock: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password", text: $password).onSubmit(attempt)
                    if let failure { Text(failure).foregroundStyle(.red) }
                } header: { Text(title) } footer: { Text("The password isn’t saved.") }
            }
            .navigationTitle("Unlock PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Unlock", action: attempt).disabled(password.isEmpty) }
            }
        }
    }

    private func attempt() {
        defer { password = "" }
        do { try unlock(password) }
        catch { failure = error.localizedDescription }
    }
}
