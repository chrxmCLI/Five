import SwiftUI
import ReadCore

/// Name, folder, fetch errors and leaving a feed.
struct FeedEditor: View {
    let feed: ReadSource
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var folder: String
    @State private var busy = false
    @State private var problem: String?
    @State private var leaving = false
    @State private var answered = false

    init(feed: ReadSource) {
        self.feed = feed
        _name = State(initialValue: feed.displayName)
        _folder = State(initialValue: feed.folder)
    }

    private var folders: [String] {
        Set(model.snapshot.sources.map(\.folder)).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error = feed.error, !answered {
                    Section {
                        Label("This feed could not be fetched.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(error).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Section("Name") {
                    TextField(feed.title, text: $name)
                }
                Section("Folder") {
                    TextField("Ordner (optional)", text: $folder)
                    if !folders.isEmpty {
                        Picker("Existing folders", selection: $folder) {
                            Text("None").tag("")
                            ForEach(folders, id: \.self) { Text($0).tag($0) }
                            if !folder.isEmpty, !folders.contains(folder) { Text(folder).tag(folder) }
                        }
                    }
                }
                Section {
                    Text(feed.url).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Fetch now", systemImage: "arrow.clockwise") {
                        run(closing: false) { try await $0.fetchSource(id: feed.id); answered = true }
                    }
                }
                Section {
                    Button("Unfollow", systemImage: "minus.circle", role: .destructive) { leaving = true }
                } footer: { Text("Articles saved to Memory stay.") }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            }
            .disabled(busy)
            .navigationTitle("Edit feed").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() }
                    else {
                        Button("Save") {
                            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            run { try await $0.changeSource(id: feed.id, name: title == feed.title ? "" : title,
                                                            folder: folder.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        }.disabled(folder.count > 60)
                    }
                }
            }
            .interactiveDismissDisabled(busy)
            .confirmationDialog("Unfollow \(feed.displayName)?", isPresented: $leaving, titleVisibility: .visible) {
                Button("Unfollow", role: .destructive) { run { try await $0.removeSource(id: feed.id) } }
            } message: { Text("Its unread articles disappear. Articles saved to Memory stay.") }
        }
    }

    private func run(closing: Bool = true, _ action: @escaping @MainActor (ReadClient) async throws -> Void) {
        guard let client = model.client, !busy else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await action(client)
                await model.refresh()
                if closing { dismiss() }
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Always names the number and only covers articles that were visible when asking.
struct MarkAllRequest: Identifiable {
    let id = UUID()
    let title: String
    let articles: [Int]

    init?(_ title: String, _ rows: [Article]) {
        let open = rows.filter { !$0.read && $0.id > 0 }.map(\.id)
        guard !open.isEmpty else { return nil }
        self.title = title
        articles = open
    }
}

extension View {
    func confirmMarkAll(_ request: Binding<MarkAllRequest?>, confirmed: @escaping (MarkAllRequest) -> Void) -> some View {
        confirmationDialog(Text(verbatim: request.wrappedValue?.title ?? ""), isPresented: Binding(
            get: { request.wrappedValue != nil }, set: { if !$0 { request.wrappedValue = nil } }
        ), titleVisibility: .visible, presenting: request.wrappedValue) { item in
            Button("Mark \(item.articles.count) as read") { confirmed(item) }
        }
    }
}

struct WatchersView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var watchers: [Watcher]?
    @State private var problem: String?
    @State private var editing: Draft?
    @State private var removing: Watcher?

    private struct Draft: Identifiable {
        let id = UUID()
        var watcher: Watcher?
    }

    var body: some View {
        NavigationStack {
            List(watchers ?? []) { watcher in
                NavigationLink(value: watcher) {
                    HStack {
                        Text(watcher.name.isEmpty ? watcher.words : watcher.name)
                        Spacer()
                        if watcher.new > 0 { Text("\(watcher.new) neu").foregroundStyle(.secondary) }
                    }
                }
                .swipeActions {
                    Button("Remove", systemImage: "trash") { removing = watcher }.tint(.red)
                    Button("Edit", systemImage: "pencil") { editing = Draft(watcher: watcher) }
                }
                .contextMenu {
                    Button("Edit", systemImage: "pencil") { editing = Draft(watcher: watcher) }
                    Button("Remove", systemImage: "trash", role: .destructive) { removing = watcher }
                }
            }
            .navigationTitle("Gespeicherte Suchen").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("New search", systemImage: "plus") { editing = Draft() }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() } }
            }
            .overlay {
                if let problem, watchers == nil { ContentUnavailableView(problem, systemImage: "exclamationmark.circle") }
                else if watchers == nil { ProgressView() }
                else if watchers?.isEmpty == true {
                    ContentUnavailableView("Keine gespeicherten Suchen", systemImage: "binoculars",
                        description: Text("Read keeps looking for your words in every new article."))
                }
            }
            .navigationDestination(for: Watcher.self) { watcher in
                ArticleMatches(title: watcher.name) { try await open(watcher) }
            }
            .sheet(item: $editing) { draft in
                WatcherEditor(watcher: draft.watcher) { await load() }
            }
            .confirmationDialog("Remove this search?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { watcher in
                Button("Remove", role: .destructive) { remove(watcher) }
            }
            .alert("Hinweis", isPresented: Binding(
                get: { problem != nil && watchers != nil }, set: { if !$0 { problem = nil } }
            )) { Button("OK") {} } message: { Text(problem ?? "") }
            .task { await load() }
        }
    }

    private func load() async {
        do { watchers = try await model.client?.watchers() }
        catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private func open(_ watcher: Watcher) async throws -> [Article] {
        guard let client = model.client else { return [] }
        let found = try await client.matches(for: watcher)
        // Only what could actually be shown counts as seen.
        if watcher.new > 0, (try? await client.markSeen(watcher)) != nil,
           let i = watchers?.firstIndex(where: { $0.id == watcher.id }) { watchers?[i].new = 0 }
        return found
    }

    private func remove(_ watcher: Watcher) {
        guard let client = model.client else { return }
        Task {
            do {
                try await client.remove(watcher)
                watchers?.removeAll { $0.id == watcher.id }
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct WatcherEditor: View {
    let watcher: Watcher?
    let saved: () async -> Void
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var words: String
    @State private var name: String
    @State private var busy = false
    @State private var problem: String?

    init(watcher: Watcher?, saved: @escaping () async -> Void) {
        self.watcher = watcher
        self.saved = saved
        _words = State(initialValue: watcher?.words ?? "")
        _name = State(initialValue: watcher?.name ?? "")
    }

    private var term: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Words to look for", text: $words).autocorrectionDisabled()
                } footer: { Text("Every word must appear in the article.") }
                Section { TextField("Name (optional)", text: $name) }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            }
            .disabled(busy)
            .navigationTitle(watcher == nil ? Text("New search") : Text("Edit search"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(busy || (term.isEmpty && watcher?.entityId == nil) || term.utf8.count > 200 || name.utf8.count > 80)
                }
            }
            .interactiveDismissDisabled(busy)
        }.presentationDetents([.medium, .large])
    }

    private func save() {
        guard let client = model.client else { return }
        busy = true
        problem = nil
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { busy = false }
            do {
                if let watcher { try await client.change(watcher, name: title, words: term) }
                else { try await client.addWatcher(name: title, words: term) }
                await saved()
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}
