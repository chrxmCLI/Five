import Foundation
import Observation
import ReadCore
import WidgetKit

@MainActor @Observable
final class LibraryModel {
    var snapshot = ReadSnapshot() {
        didSet {
            // Extra articles belong to one day's choice.
            if snapshot.fivePickedAt != oldValue.fivePickedAt, !fiveExtra.isEmpty { fiveExtra = [] }
            if ready { publishFive(); updateBadge() }
        }
    }
    var problem: String?
    var offline = false
    /// Why syncing fails although the network is there.
    var issue: String?
    var fiveExtra: [Int] = []
    /// An article the widget asked for. The list opens it once it is on screen.
    var requested: Int?
    var syncing = false
    var pending = 0
    var ready = false
    var demoNotes: [Int: [Annotation]] = [:]
    private(set) var client: ReadClient?
    private(set) var library: ReadLibrary?
    private var generation = UUID()
    private var bootFailed = false
    private(set) var unreadableSession = false
    private var badge: Int?
    private var preparation: Task<Void, Never>?
    private func cacheDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appendingPathComponent("ReadCache", isDirectory: true)
    }

    private func cacheURL(startingSession: Bool = false) throws -> URL {
        var directory = try cacheDirectory()
        let files = FileManager.default
        if startingSession, files.fileExists(atPath: directory.path) {
            try files.removeItem(at: directory)
        }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        // Apply to the directory so atomic replacements and recovery copies inherit the policy.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent("library.json")
    }

    var demo: Bool { library == nil }

    func boot() async {
        guard !ready || bootFailed else { return }
        defer { ready = true }
        bootFailed = false
        unreadableSession = false
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo") {
            snapshot = Examples.snapshot()
            return
        }
        #endif
        do {
            if let session = try Credentials.load() {
                let reader = try ReadClient(baseURL: session.server, token: session.token)
                let store = try ReadLibrary(client: reader, fileURL: cacheURL())
                snapshot = await store.cached()
                pending = await store.pendingCount
                client = reader
                library = store
                ready = true
                problem = nil
                await refresh()
                return
            }
        } catch is Credentials.UnreadableSession {
            unreadableSession = true
            problem = String(localized: "The saved connection is unreadable. You can reset it in Settings.")
        } catch {
            // Usually a locked iPhone. The next activation tries again.
            bootFailed = true
            problem = error.localizedDescription
        }
        snapshot = Examples.snapshot()
    }

    /// Keeps the icon and the widget current. A locked iPhone hides the token after a cold start,
    /// then everything stays as it is.
    func refreshInBackground() async {
        if library == nil {
            guard (try? Credentials.load()) != nil else { return }
            await boot()
        } else if let library, !syncing {
            syncing = true
            defer { syncing = false }
            let epoch = generation
            guard let loaded = try? await library.refresh(keepingChoice: true), epoch == generation else { return }
            snapshot = loaded
            await settle(library)
        }
    }

    func updateBadge() {
        guard !bootFailed else { return }
        let count = !demo ? IconBadge.selected.count(snapshot, extra: fiveExtra) : 0
        guard count != badge else { return }
        badge = count
        IconBadge.show(count)
    }

    /// Switching apps for a moment must not download everything again.
    func activate() async {
        if bootFailed { await boot(); return }
        guard ready, library != nil else { return }
        let choiceIsOld = snapshot.nextChoice.map { $0 <= .now } ?? false
        let age = snapshot.updatedAt.map { Date.now.timeIntervalSince($0) } ?? .infinity
        if age > 600 || choiceIsOld || offline || issue != nil { await refresh(quietly: true) }
        else if pending > 0 { await flush() }
    }

    func connect(address: String, token: String) async throws {
        let server = try ReadClient.serverURL(address)
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let reader = try ReadClient(baseURL: server, token: value)
        guard try Credentials.load() == nil else { throw ConnectionError.existingSession }
        // Never replay edits left by another session under a newly supplied token.
        // Without a token this is a leftover, for example from a restored backup.
        let store = try ReadLibrary(client: reader, fileURL: cacheURL(startingSession: true))
        let fresh: ReadSnapshot
        do {
            fresh = try await store.refresh()
            try Credentials(server: server, token: value).save()
        } catch {
            try? await store.invalidate()
            throw error
        }
        generation = UUID()
        client = reader
        library = store
        snapshot = fresh
        offline = false
        issue = nil
        demoNotes.removeAll()
        prepareOffline()
    }

    /// Recheck after confirmation. Never erase a readable session or a locked Keychain item.
    func resetUnreadableSession() throws {
        guard unreadableSession, library == nil else { return }
        do {
            _ = try Credentials.load()
            throw ConnectionError.existingSession
        } catch is Credentials.UnreadableSession {
            let directory = try cacheDirectory()
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            try Credentials.remove()
            unreadableSession = false
            problem = nil
            resetSession()
        }
    }

    /// The settings name the number of unsent edits before asking for confirmation.
    func disconnect(discarding confirmed: Int) async throws {
        guard let library else { return }
        guard await library.pendingCount <= confirmed else { throw ConnectionError.pending }
        preparation?.cancel()
        try Credentials.remove()
        defer { resetSession() }
        try await library.invalidate()
    }

    private func resetSession() {
        generation = UUID()
        self.library = nil
        client = nil
        offline = false
        issue = nil
        pending = 0
        syncing = false
        snapshot = Examples.snapshot()
    }

    func refresh(quietly: Bool = false) async {
        guard let library, !syncing else { return }
        let epoch = generation
        syncing = true
        defer { if epoch == generation { syncing = false } }
        do {
            let loaded = try await library.refresh()
            guard epoch == generation else { return }
            snapshot = loaded
            await settle(library)
            prepareOffline()
        } catch {
            guard epoch == generation, !Task.isCancelled else { return }
            syncFailure(error, quietly: quietly)
        }
    }

    private func flush() async {
        guard let library else { return }
        let epoch = generation
        do {
            let result = try await library.flush()
            guard epoch == generation else { return }
            snapshot = result
            await settle(library)
        } catch {
            guard epoch == generation, !Task.isCancelled else { return }
            pending = await library.pendingCount
            syncFailure(error, quietly: true)
        }
    }

    private func settle(_ library: ReadLibrary) async {
        pending = await library.pendingCount
        offline = false
        issue = await library.delayed?.localizedDescription
        let refused = await library.takeRejected()
        if refused > 0 { problem = String(localized: "Read refused \(refused) changes. They were undone here.") }
    }

    private func syncFailure(_ error: Error, quietly: Bool) {
        offline = error is URLError
        issue = offline ? nil : error.localizedDescription
        if !offline, !quietly { problem = error.localizedDescription }
    }

    /// What is most likely to be read next, with its pictures.
    private func prepareOffline() {
        guard let library else { return }
        let ids = (snapshot.fivePicks(extra: fiveExtra) + snapshot.selection(.later).prefix(20)).map(\.id)
        preparation?.cancel()
        preparation = Task(priority: .utility) { await library.prepareOffline(ids) }
    }

    func edit(_ change: ReadChange, article: Article? = nil) async {
        guard let library else {
            snapshot.apply(change)
            if case let .forget(id) = change { demoNotes[id] = nil }
            return
        }
        let epoch = generation
        do {
            let updated = try await library.change(change, article: article)
            guard epoch == generation else { return }
            snapshot = updated
            pending = await library.pendingCount
        } catch { problem = error.localizedDescription; return }
        await flush()
    }

    func edit(_ changes: [ReadChange], article: Article? = nil) async {
        for change in changes { await edit(change, article: article) }
    }

    func offerMoreForFive() {
        fiveExtra += snapshot.moreForFive(extra: fiveExtra)
        publishFive()
        updateBadge()
        prepareOffline()
    }

    /// The widget shows personal articles only. Examples and signing out leave it empty.
    private func publishFive() {
        guard !bootFailed else { return }
        let summary = demo ? nil : FiveSummary(picks: snapshot.fivePicks(extra: fiveExtra).map {
            .init(id: $0.id, title: $0.title, source: $0.source, minutes: $0.minutes ?? 0, done: $0.read || $0.isLater)
        }, nextChoice: snapshot.nextChoice)
        guard summary != AppGroup.five else { return }
        AppGroup.five = summary
        WidgetCenter.shared.reloadAllTimelines()
    }

    func live(_ article: Article) -> Article {
        snapshot.articles.first { $0.id == article.id } ??
        snapshot.memory.first { $0.id == article.id } ?? article
    }

    func load(_ article: Article, archived: Bool) async throws -> Article {
        guard let library else {
            snapshot.apply(.opened(article.id))
            return live(article)
        }
        if archived, let kept = article.kept { return try await library.memoryArticle(id: kept) }
        let loaded = try await library.article(id: article.id)
        pending = await library.pendingCount
        return loaded
    }

    func marks(for article: Article) async throws -> [Annotation] {
        guard let client else { return demoNotes[article.id] ?? [] }
        guard let kept = live(article).kept, kept > 0 else { return [] }
        return try await client.highlights(memoryID: kept)
    }

    func annotate(_ article: Article, quote: String, at: Int, note: String) async throws -> Annotation {
        let session = generation
        if live(article).kept == nil { await edit(.keep(article.id), article: article) }
        guard session == generation else { throw CancellationError() }
        guard let client else {
            let id = (demoNotes[article.id]?.map(\.id).max() ?? 0) + 1
            let mark = Annotation(id: id, quote: quote, note: note, at: at)
            demoNotes[article.id, default: []].append(mark)
            return mark
        }
        guard let kept = live(article).kept, kept > 0 else { throw ConnectionError.pending }
        guard let mark = try await client.highlight(memoryID: kept, quote: quote, note: note, at: at)
        else { throw ReadError.invalidResponse }
        return mark
    }

    func updateHighlight(_ mark: Annotation, on article: Article, note: String) async throws -> Annotation {
        let updated = Annotation(id: mark.id, quote: mark.quote, note: note, at: mark.at)
        if let client {
            try await client.changeHighlight(id: mark.id, note: note)
        } else if let i = demoNotes[article.id]?.firstIndex(where: { $0.id == mark.id }) {
            demoNotes[article.id]?[i] = updated
        } else { throw ReadError.articleMissing }
        return updated
    }

    func removeHighlight(_ mark: Annotation, on article: Article) async throws {
        if let client {
            try await client.removeHighlight(id: mark.id)
        } else {
            demoNotes[article.id]?.removeAll { $0.id == mark.id }
        }
    }
}

enum ConnectionError: LocalizedError {
    case pending, existingSession
    var errorDescription: String? {
        switch self {
        case .pending: String(localized: "Still waiting to sync. Reconnect and try again.")
        case .existingSession: String(localized: "Local reading data still exists. Unlock your iPhone and reopen the app. Changes will not be sent to a different account.")
        }
    }
}
