import SwiftUI
import ReadCore

struct ReadingScreen: View {
    let rows: [Article]
    let archived: Bool
    @Binding var currentID: Int?
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var loaded: Article?
    @State private var loading = false
    @State private var failure: String?
    @State private var panel: Panel?
    @State private var summary: SummaryCard = .idle
    @State private var summaryTask: Task<Void, Never>?
    @State private var selection: SelectedQuote?
    @State private var highlights: [Annotation] = []
    @State private var highlightsFor: Int?
    @State private var highlightError: String?
    @State private var savingHighlight = false
    @State private var sending = false
    @State private var confirmSend = false

    enum Panel: Identifiable {
        case notes, highlight(HighlightDraft), similar, later
        var id: Int {
            switch self { case .notes: 1; case .highlight: 2; case .similar: 3; case .later: 4 }
        }
    }

    init(rows: [Article], start: Int, archived: Bool, currentID: Binding<Int?>) {
        self.rows = rows
        self.archived = archived
        self._currentID = currentID
        _index = State(initialValue: rows.firstIndex { $0.id == start } ?? 0)
    }

    private var original: Article { rows[index] }
    private var article: Article { model.live(original) }
    private var content: String {
        if loaded?.id == original.id, let html = loaded?.content, !html.isEmpty { return html }
        if let html = original.content, !html.isEmpty { return html }
        let plain = original.summary.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let waiting = String(localized: "Loading article…")
        return plain.isEmpty ? (loading ? "<p>\(waiting)</p>" : "") : "<p>\(plain)</p>"
    }

    private var imageLoader: ReaderImageLoader {
        let library = model.library
        return { path in
            if let library { return try await library.image(path: path) }
            guard path.hasPrefix("/api/v1/image?u=demo&s="), let number = Int(path.split(separator: "=").last ?? ""),
                  Examples.photos.indices.contains(number) else { throw ReadError.invalidImage }
            return try await MainActor.run {
                guard let image = UIImage(named: Examples.photos[number]), let data = image.jpegData(compressionQuality: 0.94)
                else { throw ReadError.invalidImage }
                return data
            }
        }
    }

    var body: some View {
        let item = article
        let liveActions = model.client != nil && item.id > 0
        ReaderView(
            articleID: original.id, position: index + 1, count: rows.count, minutes: original.minutes,
            title: original.title, source: original.source, date: original.published, html: content,
            url: URL(string: original.url), isKept: item.kept != nil, isRead: item.read, isLater: item.isLater,
            onKeep: {
                let removing = item.kept != nil
                Task { await model.edit(removing ? .forget(item.id) : .keep(item.id), article: item) }
                if archived && removing { dismiss() }
            },
            onLater: { postpone(item, until: $0) },
            onChooseTime: { panel = .later },
            onToggleRead: { Task { await model.edit(.read(item.id, !item.read), article: item) } },
            onPrevious: index > 0 ? { step(-1) } : nil,
            onNext: index + 1 < rows.count ? { step(1) } : nil,
            loadImage: imageLoader,
            summary: summary,
            onSummarize: item.id > 0 ? { summarize(item) } : nil,
            onSimilar: liveActions ? { panel = .similar } : nil,
            onSendToOpenTodo: liveActions && !sending ? { confirmSend = true } : nil,
            onHighlight: { event in
                guard item.id == original.id else { return }
                handle(event)
            },
            highlights: highlightsFor == item.id && item.kept != nil ? highlights : [],
            onShowNotes: { panel = .notes },
            archivedOnly: item.id < 0
        )
        .overlay(alignment: .top) {
            if loading || sending { ProgressView().padding(10).background(.thinMaterial, in: Capsule()) }
            else if let failure {
                Text(failure).font(.footnote).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
            }
        }
        .overlay(alignment: .bottom) {
            if let selection {
                SelectionBar(selection: selection, article: item, busy: savingHighlight) {
                    saveHighlight(selection, on: item)
                } note: {
                    handle(.prompt(selection))
                }
            }
        }
        .task(id: original.id) { await open(original) }
        .onDisappear {
            summaryTask?.cancel()
            if summary == .loading { summary = .idle }
        }
        .task(id: item.id) {
            highlights = []
            highlightsFor = item.id
            highlightError = nil
            guard item.kept != nil else { return }
            do {
                let saved = try await model.marks(for: item)
                try Task.checkCancellation()
                guard original.id == item.id, model.live(item).kept == item.kept else { return }
                let loadedIDs = Set(saved.map(\.id))
                highlights = saved + highlights.filter { !loadedIDs.contains($0.id) }
            } catch {
                if !Task.isCancelled { highlightError = error.localizedDescription }
            }
        }
        .onChange(of: item.kept) { _, value in
            if value == nil { highlights = [] }
        }
        .sheet(item: $panel) { panel in
            switch panel {
            case .similar:
                NavigationStack {
                    ArticleMatches(title: String(localized: "Similar articles")) {
                        try await model.client?.similar(id: item.id) ?? []
                    }
                }
            case .later:
                LaterPicker(article: item) { postpone(item, until: $0) }
            case .notes:
                HighlightsList(article: item, highlights: $highlights, loadError: highlightError)
            case .highlight(let draft):
                HighlightEditor(article: item, draft: draft, highlights: $highlights)
            }
        }
        .confirmationDialog("Send this article to OpenTodo as a task?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Send article") {
                guard let client = model.client else { return }
                sending = true
                Task {
                    defer { sending = false }
                    do {
                        try await client.sendToOpenTodo(id: item.id)
                        model.problem = String(localized: "Article sent to OpenTodo.")
                    } catch { model.problem = error.localizedDescription }
                }
            }
        }
    }

    private func postpone(_ item: Article, until: String?) {
        Task { await model.edit(.later(item.id, until), article: item) }
        dismiss()
    }

    private func handle(_ event: HighlightEvent) {
        switch event {
        case .selection(let quote):
            selection = quote
        case .prompt(let quote):
            guard let quote = quote ?? selection else { panel = .notes; return }
            guard valid(quote) else { return }
            quote.clear()
            selection = nil
            panel = .highlight(HighlightDraft(selection: quote))
        case .edit(let mark):
            panel = .highlight(HighlightDraft(mark: mark))
        }
    }

    private func valid(_ selection: SelectedQuote) -> Bool {
        guard selection.quote.utf8.count <= 4000 else {
            model.problem = String(localized: "Select a shorter passage. Highlights can contain up to 4,000 bytes.")
            return false
        }
        return true
    }

    private func saveHighlight(_ quote: SelectedQuote, on item: Article) {
        guard !savingHighlight, valid(quote) else { return }
        savingHighlight = true
        Task {
            defer { savingHighlight = false }
            do {
                let mark = try await model.annotate(item, quote: quote.quote, at: quote.at, note: "")
                guard original.id == item.id else { return }
                quote.clear()
                selection = nil
                if !highlights.contains(where: { $0.id == mark.id }) { highlights.append(mark) }
            } catch ReadError.http(400) {
                model.problem = String(localized: "Read could not find this passage in the saved article.")
            } catch { model.problem = error.localizedDescription }
        }
    }

    private func summarize(_ item: Article) {
        guard item.id == original.id, item.id > 0, summary != .loading else { return }
        if case .ready = summary { return }
        guard let client = model.client else {
            summary = .ready(Examples.summary(for: item))
            return
        }
        summary = .loading
        summaryTask = Task {
            do {
                let text = try await client.summary(id: item.id)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !Task.isCancelled, original.id == item.id else { return }
                summary = text.isEmpty ? .failed(String(localized: "A summary is unavailable for this article.")) : .ready(text)
            } catch {
                guard !Task.isCancelled, original.id == item.id else { return }
                switch error {
                case ReadError.http(409):
                    summary = .failed(String(localized: "Set up an AI provider in Read on the web. Reading and Your 5 work without AI."))
                case ReadError.http(422):
                    summary = .failed(String(localized: "A summary is unavailable for this article."))
                default:
                    summary = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func step(_ delta: Int) {
        guard rows.indices.contains(index + delta) else { return }
        selection = nil
        summaryTask?.cancel()
        summary = .idle
        index += delta
        currentID = rows[index].id
    }

    private func open(_ item: Article) async {
        loading = true
        failure = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            let full = try await model.load(item, archived: archived)
            try Task.checkCancellation()
            var normalized = full
            normalized.id = item.id
            loaded = normalized
            loading = false
            if item.id > 0, !model.live(item).read { await model.edit(.read(item.id, true), article: item) }
        } catch {
            if !Task.isCancelled { failure = String(localized: "Full text unavailable.") + " " + error.localizedDescription }
        }
    }
}

struct ArticleMatches: View {
    let title: String
    let load: () async throws -> [Article]
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var results: [Article]?
    @State private var error: String?
    @State private var currentID: Int?

    var body: some View {
        List(results ?? []) { article in
            NavigationLink(value: article.id) {
                let item = model.live(article)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.source).font(.footnote).foregroundStyle(.secondary)
                    Text(item.title).font(.headline).foregroundStyle(item.read ? .secondary : .primary)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Close") { dismiss() } }
        .overlay {
            if let error { ContentUnavailableView(error, systemImage: "exclamationmark.circle") }
            else if results == nil { ProgressView() }
            else if results?.isEmpty == true { ContentUnavailableView("No results", systemImage: "doc.text.magnifyingglass") }
        }
        .navigationDestination(for: Int.self) { id in
            if let results {
                ReadingScreen(rows: results, start: id, archived: false, currentID: $currentID)
            }
        }
        .task {
            guard results == nil else { return }
            do { results = try await load() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
