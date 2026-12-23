import SwiftUI
import ReadCore

struct Timeline: View {
    let shelf: Shelf
    @Environment(LibraryModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var transition
    @AppStorage("swipe.left") private var left = "read,keep"
    @AppStorage("swipe.right") private var right = "later,share"
    @AppStorage("swipe.full") private var fullSwipe = true
    @State private var unreadOnly = false
    @State private var shared: Article?
    @State private var firstSearch = true
    @State private var search = ""
    @State private var searching = false
    @State private var memoryMatches: Set<Int> = []
    @State private var findingMarks = false
    @State private var searchProblem: String?
    @FocusState private var searchFocus: Bool
    @State private var route: ReadingRoute?
    @State private var undo: UndoAction?
    @State private var lastAction = 0
    @State private var currentID: Int?
    @State private var archive: [Article] = []
    @State private var postponing: Article?
    @State private var markAll: MarkAllRequest?
    @State private var editing: ReadSource?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("images") private var images = 0
    @AppStorage("lines") private var lines = 1

    private struct ReadingRoute: Hashable {
        let start: Int
        let rows: [Article]
    }

    private struct UndoAction: Identifiable {
        let id = UUID()
        let title: String
        let actions: [ReadChange]
        var article: Article?
    }

    private var animation: Animation? { reduceMotion ? nil : .smooth(duration: 0.26) }

    private var filtered: [Article] {
        let selection = model.snapshot.selection(shelf, query: search, extra: model.fiveExtra)
        let local = unreadOnly ? selection.filter { !$0.read } : selection
        guard shelf == .memory, !search.isEmpty else { return local }
        let localIDs = Set(local.map(\.id))
        return model.snapshot.memory.filter { article in
            localIDs.contains(article.id) || article.kept.map(memoryMatches.contains) == true ||
                model.demoNotes[article.id]?.contains { mark in
                    (mark.quote + " " + (mark.note ?? "")).localizedStandardContains(search)
                } == true
        }
    }

    /// Older articles and full texts from the server, without what is already listed.
    private func archived(without rows: [Article]) -> [Article] {
        guard !archive.isEmpty else { return [] }
        let shown = Set(rows.map(\.id))
        return archive.filter { !shown.contains($0.id) }.map(model.live).filter { !unreadOnly || !$0.read }
    }

    private var searchesArchive: Bool {
        switch shelf {
        case .all, .source: true
        default: false
        }
    }

    private var feed: ReadSource? {
        guard case .source(let id, _) = shelf else { return nil }
        return model.snapshot.sources.first { $0.id == id }
    }

    var body: some View {
        let local = filtered
        let older = archived(without: local)
        let rows = local + older
        let progress = model.snapshot.fiveProgress(extra: model.fiveExtra)
        let showsFive = shelf == .five && search.isEmpty && progress.total > 0
        ScrollViewReader { proxy in
            List {
                if model.offline || model.issue != nil {
                    SyncStatus(offline: model.offline, issue: model.issue, pending: model.pending)
                        .foregroundStyle(.secondary).font(.footnote)
                }
                if let error = feed?.error {
                    Button { editing = feed } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("This feed could not be fetched.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(error).foregroundStyle(.secondary).lineLimit(2)
                        }.font(.footnote)
                    }.buttonStyle(.plain).listRowBackground(Color.clear)
                }
                if showsFive, !progress.finished {
                    FiveHeader(progress: progress).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                ForEach(local) { article in
                    row(article, in: rows)
                }
                if !older.isEmpty {
                    Section {
                        ForEach(older) { article in row(article, in: rows) }
                    } header: { Text("In the archive") }
                }
                if showsFive, progress.finished {
                    FiveFinished(
                        read: model.snapshot.fivePicks(extra: model.fiveExtra).filter { $0.read && $0.skipped != true }.count,
                        nextChoice: model.snapshot.nextChoice,
                        canContinue: !model.snapshot.moreForFive(extra: model.fiveExtra).isEmpty,
                        more: { withAnimation(animation) { unreadOnly = false; model.offerMoreForFive() } },
                        stop: { dismiss() }
                    ).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            }
            .modifier(ReadingBar())
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.readCanvas)
            .toolbar(.visible, for: .navigationBar)
            .overlay {
                if rows.isEmpty && !(showsFive && progress.finished) {
                    if model.syncing || findingMarks { ProgressView() }
                    else if unreadOnly && search.isEmpty { ContentUnavailableView("Alles gelesen", systemImage: "checkmark.circle") }
                    else if !search.isEmpty { ContentUnavailableView.search(text: search) }
                    else {
                        ContentUnavailableView(emptyTitle, systemImage: "text.book.closed",
                            description: Text(emptyDetail))
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if searching {
                    HStack {
                        TextField(shelf == .memory ? String(localized: "Artikel, Zitate und Notizen") : String(localized: "Artikel durchsuchen"), text: $search)
                            .focused($searchFocus).submitLabel(.search).autocorrectionDisabled()
                            .onAppear { searchFocus = true }
                        if findingMarks { ProgressView().controlSize(.small) }
                        if shelf == .all, let client = model.client, searchTerm.count > 1 {
                            Button("Save search", systemImage: "binoculars") { saveSearch(client) }.labelStyle(.iconOnly)
                        }
                        Button("Fertig") { search = ""; searching = false }
                    }.padding(.horizontal).padding(.vertical, 10).background(.bar)
                    if let searchProblem { Text(searchProblem).font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
                }
            }
            .task(id: search) {
                memoryMatches = []
                archive = []
                searchProblem = nil
                findingMarks = false
                guard shelf == .memory || searchesArchive, let client = model.client else { return }
                let term = searchTerm
                guard term.count > 1 else { return }
                findingMarks = true
                defer { if !Task.isCancelled { findingMarks = false } }
                do {
                    try await Task.sleep(for: .milliseconds(450))
                    if shelf == .memory {
                        let matches = try await client.searchMemory(term)
                        try Task.checkCancellation()
                        memoryMatches = Set(matches.compactMap(\.kept))
                    } else {
                        let found = try await client.search(term, source: feed?.id)
                        try Task.checkCancellation()
                        archive = found
                    }
                } catch {
                    if !Task.isCancelled { searchProblem = String(localized: "Archivsuche nicht verfügbar. Nur lokale Treffer.") }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .animation(animation, value: images)
            .animation(animation, value: lines)
            .animation(animation, value: rows.map(\.id))
            .refreshable { await model.refresh() }
            .navigationTitle(shelf.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(shelf.name).font(.headline.bold()).lineLimit(1)
                        Text(subtitle(rows)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                if shelf != .memory && shelf != .later {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Mehr", systemImage: "ellipsis") {
                            // Archive hits are left alone. They were never part of this list.
                            Button("Mark all as read", systemImage: "checkmark.circle") {
                                markAll = MarkAllRequest(shelf.name, local)
                            }.disabled(!local.contains { !$0.read })
                            if let feed, !model.demo {
                                Button("Edit feed", systemImage: "pencil") { editing = feed }
                            }
                        }
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if shelf != .unread && shelf != .memory && shelf != .later {
                        Button {
                            withAnimation(animation) { unreadOnly.toggle() }
                        } label: {
                            Label("Unread only", systemImage: unreadOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        }
                        .tint(unreadOnly ? .blue : .primary)
                        .accessibilityValue(unreadOnly ? String(localized: "On") : String(localized: "Aus"))
                    }
                    if shelf != .memory && shelf != .later {
                        Button("Next unread", systemImage: "arrow.down.circle") {
                            if let first = rows.first(where: { !$0.read }) { open(first, in: rows) }
                        }.disabled(!rows.contains { !$0.read })
                    }
                    Spacer()
                    Button("Suchen", systemImage: "magnifyingglass") {
                        withAnimation(animation) {
                            searching.toggle()
                            if !searching { search = "" }
                        }
                    }
                }
            }
            .onChange(of: model.requested, initial: true) { _, id in
                guard shelf == .five, let id else { return }
                model.requested = nil
                if let article = rows.first(where: { $0.id == id }) { open(article, in: rows) }
                else if let article = model.snapshot.articles.first(where: { $0.id == id }) { open(article, in: [article]) }
            }
            .onAppear {
                if shelf == .all && firstSearch { searching = true; firstSearch = false }
            }
            .sheet(item: $shared) { article in
                ArticleShare(article: article).presentationDetents([.medium, .large])
            }
            .sheet(item: $editing) { FeedEditor(feed: $0) }
            .sheet(item: $postponing) { article in
                LaterPicker(article: article) { postpone(article, until: $0) }
            }
            .confirmMarkAll($markAll) { request in
                perform(.readAll(request.articles, true), String(localized: "\(request.articles.count) marked as read"),
                        [.readAll(request.articles, false)])
            }
            .navigationDestination(item: $route) { route in
                let screen = ReadingScreen(rows: route.rows, start: route.start,
                    archived: shelf == .memory, currentID: $currentID)
                if reduceMotion || shelf == .unread || unreadOnly { screen }
                else { screen.navigationTransition(.zoom(sourceID: currentID ?? route.start, in: transition)) }
            }
            .onChange(of: currentID) { _, latest in
                if let latest, route != nil { proxy.scrollTo(latest) }
            }
            .safeAreaInset(edge: .bottom) {
                if let undo {
                    HStack {
                        Text(undo.title).font(.subheadline)
                        Spacer()
                        if !undo.actions.isEmpty {
                            Button("Rückgängig") {
                                self.undo = nil
                                Task { await model.edit(undo.actions, article: undo.article) }
                            }.font(.subheadline.bold())
                        }
                    }.padding().background(.regularMaterial, in: Capsule())
                        .padding(.horizontal).transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: undo.id) {
                            try? await Task.sleep(for: .seconds(5))
                            guard !Task.isCancelled, self.undo?.id == undo.id else { return }
                            withAnimation(animation) { self.undo = nil }
                        }
                }
            }
            .sensoryFeedback(.selection, trigger: lastAction)
        }
    }

    private var emptyTitle: LocalizedStringKey {
        switch shelf {
        case .unread: "Alles gelesen"
        case .later: "Nichts zurückgelegt"
        case .memory: "Noch nichts gemerkt"
        case .five: "Keine Empfehlungen"
        default: "Keine Beiträge"
        }
    }

    private var emptyDetail: LocalizedStringKey {
        switch shelf {
        case .later: "Touch and hold an article to save it for later."
        case .memory: "Das Lesezeichen im Artikel legt hier eine Kopie ab."
        default: "Ziehe nach unten, um zu aktualisieren."
        }
    }

    private func subtitle(_ rows: [Article]) -> LocalizedStringKey {
        let count = rows.filter { !$0.read }.count
        switch shelf {
        case .today: return "Letzte 24 Std. · \(count) ungelesen"
        case .five: return "Persönliche Auswahl"
        case .memory: return "\(rows.count) gemerkt"
        case .later: return rows.count == 1 ? "1 Beitrag" : "\(rows.count) Beiträge"
        default: return "\(count) ungelesen"
        }
    }

    private func open(_ article: Article, in rows: [Article]) {
        undo = nil
        currentID = article.id
        route = ReadingRoute(start: article.id, rows: rows)
    }

    private func row(_ article: Article, in rows: [Article]) -> some View {
        Button {
            open(article, in: rows)
        } label: {
            StoryRow(article: article, featured: shelf == .five, leading: rows.first?.id == article.id)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .matchedTransitionSource(id: article.id, in: transition)
        .listRowInsets(EdgeInsets(top: 0, leading: 15, bottom: 0, trailing: 16))
        .swipeActions(edge: .leading, allowsFullSwipe: fullSwipe) {
            ForEach(ListAction.actions(right)) { action in actionButton(action, article) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: fullSwipe) {
            ForEach(ListAction.actions(left)) { action in actionButton(action, article) }
        }
        .contextMenu {
            Section {
                if article.id > 0 {
                    Menu("Später lesen", systemImage: "clock") {
                        LaterOptions(isLater: article.isLater, pick: { postpone(article, until: $0) }, choose: { postponing = article })
                    }
                }
                actionButton(.read, article)
                actionButton(.keep, article)
            }
            if shelf == .five, let client = model.client {
                Section {
                    Button("Mehr davon", systemImage: "hand.thumbsup") { feedback(client, article, more: true) }
                    Button("Weniger davon", systemImage: "hand.thumbsdown") { feedback(client, article, more: false) }
                }
            }
            Section {
                if let url = ReaderDocument.externalURL(URL(string: article.url)) {
                    Link(destination: url) { Label("Original öffnen", systemImage: "safari") }
                }
                actionButton(.copy, article)
                actionButton(.share, article)
            }
        } preview: {
            VStack(alignment: .leading, spacing: 10) {
                Label { Text(article.source).font(.subheadline).foregroundStyle(.secondary) }
                    icon: { Badge(name: article.source) }
                Text(article.title).font(.title3.bold()).lineLimit(5)
                if !article.summary.isEmpty { Text(article.summary).font(.callout).lineLimit(5) }
                if shelf == .five, let reason = article.why, !reason.isEmpty {
                    Divider()
                    Text(reason).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
            }.frame(width: 286, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(20)
            // The preview is hosted on its own and does not inherit the model the badge needs.
            .environment(model)
        }
    }

    @ViewBuilder private func actionButton(_ action: ListAction, _ article: Article) -> some View {
        switch action {
        case .read where article.id > 0:
            Button {
                perform(.read(article.id, !article.read), article.read ? String(localized: "Ungelesen") : String(localized: "Gelesen"), [.read(article.id, article.read)], article)
            } label: {
                Label(article.read ? String(localized: "Als ungelesen markieren") : String(localized: "Als gelesen markieren"),
                      systemImage: article.read ? "circle" : "checkmark")
            }.tint(action.tint)
        case .later where article.id > 0:
            Button {
                postpone(article, until: article.isLater ? nil : "someday")
            } label: {
                Label(article.isLater ? String(localized: "Zurück in den Feed") : String(localized: "Später lesen"),
                      systemImage: article.isLater ? "arrow.uturn.backward" : "clock")
            }.tint(action.tint)
        case .keep where article.id > 0 && article.kept == nil:
            Button("Merken", systemImage: action.symbol) {
                perform(.keep(article.id), String(localized: "Saved to Memory"), [], article)
            }.tint(action.tint)
        case .share:
            Button("Teilen", systemImage: action.symbol) { shared = article }.tint(action.tint)
        case .copy:
            let url = ReaderDocument.externalURL(URL(string: article.url))
            Button(url == nil ? String(localized: "Copy title") : String(localized: "Copy link"), systemImage: action.symbol) {
                UIPasteboard.general.string = url?.absoluteString ?? article.title
                lastAction += 1
                undo = UndoAction(title: String(localized: "Copied"), actions: [])
            }.tint(action.tint)
        default: EmptyView()
        }
    }

    private var searchTerm: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func perform(_ action: ReadChange, _ title: String, _ inverse: [ReadChange], _ article: Article? = nil) {
        lastAction += 1
        withAnimation(animation) { undo = UndoAction(title: title, actions: inverse, article: article) }
        Task { await model.edit(action, article: article) }
    }

    private func postpone(_ article: Article, until: String?) {
        // A moment that has passed in the meantime cannot be restored.
        var inverse: [ReadChange] = [.later(article.id, article.isLater ? article.later : nil)]
        if article.read { inverse.append(.read(article.id, true)) }
        perform(.later(article.id, until),
                until == nil ? String(localized: "Zurück im Feed") : String(localized: "Für später abgelegt"), inverse, article)
    }

    private func saveSearch(_ client: ReadClient) {
        let term = searchTerm
        Task {
            do {
                try await client.addWatcher(name: term, words: term)
                lastAction += 1
                withAnimation(animation) { undo = UndoAction(title: String(localized: "Search saved"), actions: []) }
            } catch { model.problem = error.localizedDescription }
        }
    }

    private func feedback(_ client: ReadClient, _ article: Article, more: Bool) {
        Task {
            do {
                try await client.feedback(id: article.id, more: more)
                await model.refresh()
            } catch { model.problem = error.localizedDescription }
        }
    }
}

private struct ArticleShare: UIViewControllerRepresentable {
    let article: Article

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let items: [Any]
        if let url = ReaderDocument.externalURL(URL(string: article.url)) { items = [url] }
        else { items = [article.title + "\n\n" + article.summary] }
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct StoryRow: View {
    let article: Article
    let featured: Bool
    let leading: Bool
    var preview = false
    @AppStorage("images") private var images = 0
    @AppStorage("lines") private var lines = 1
    @AppStorage("titles") private var titles = false
    @AppStorage("excerpt") private var excerpt = false
    @AppStorage("icons") private var icons = true
    @Environment(\.dynamicTypeSize) private var type
    private var layout: Int { featured ? (leading ? 2 : 1) : images }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if layout == 2 { StoryImage(article: article, size: .large, preview: preview) }
            HStack(alignment: layout == 1 ? .center : .top, spacing: 0) {
                if layout != 2 {
                    Circle().fill(article.read ? Color.clear : Color.blue.mix(with: .white, by: 0.30))
                        .frame(width: 7, height: 7).padding(.top, layout == 1 ? 0 : 5).padding(.trailing, 7)
                    if icons, !type.isAccessibilitySize {
                        Badge(name: article.source).padding(.trailing, 10).padding(.top, layout == 1 ? 0 : 2)
                    }
                }
                VStack(alignment: .leading, spacing: layout == 2 ? 7 : 3) {
                    HStack(spacing: 5) {
                        if layout == 2, !article.read {
                            Circle().fill(.blue).frame(width: 7, height: 7)
                        }
                        if layout == 2, icons, !type.isAccessibilitySize { Badge(name: article.source) }
                        Text(article.source).lineLimit(type.isAccessibilitySize ? nil : 1)
                        Spacer(minLength: 3)
                        if article.kept != nil { Image(systemName: "bookmark.fill").foregroundStyle(.orange) }
                        if !type.isAccessibilitySize { metadata }
                    }.font(.footnote).foregroundStyle(.secondary)
                    if type.isAccessibilitySize { metadata.font(.footnote).foregroundStyle(.secondary) }
                    Text(article.title)
                        .font(layout == 2 ? .system(.title2, design: .serif, weight: .semibold) : .callout.weight(.semibold))
                        .tracking(-0.2)
                        .foregroundStyle(article.read ? Color.secondary : Color.primary)
                        .lineLimit(titles || type.isAccessibilitySize ? nil : lines)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if excerpt && !article.summary.isEmpty {
                        Text(article.summary).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(type.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if layout == 1, !type.isAccessibilitySize { StoryImage(article: article, size: .small, preview: preview) }
            }
        }
        .padding(.vertical, layout == 0 ? 12 : 13)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(featured ? article.why ?? "" : ""))
        .accessibilityValue(article.read ? String(localized: "Gelesen") : String(localized: "Ungelesen"))
    }

    private var metadata: some View {
        HStack(spacing: 3) {
            if let returns = article.returns {
                Image(systemName: "clock.arrow.circlepath").accessibilityLabel("Returns to the feed")
                Text(returns, format: Calendar.current.isDateInToday(returns)
                    ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).hour().minute())
            } else if Calendar.current.isDateInToday(article.published) {
                Text(article.published, style: .time)
            } else { Text(article.published, format: .dateTime.day().month(.abbreviated).hour().minute()) }
        }.monospacedDigit().layoutPriority(1)
    }
}
