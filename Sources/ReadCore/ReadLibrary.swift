import Foundation

/// A snapshot and its unsent edits form one atomic file. The bearer is kept out of this file.
/// Use an account-specific file URL. Call invalidate() before signing out or replacing the account.
public actor ReadLibrary {
    private struct Storage: Codable {
        var server: URL
        var snapshot = ReadSnapshot()
        var pending: [ReadChange] = []
        var bodies: [Article] = []
        var archivedBodies: [Article] = []
        /// The first picture of an article, empty when it has none.
        var covers: [Int: String] = [:]

        init(server: URL) { self.server = server }

        /// Only the server's address is indispensable. Everything else can be loaded again,
        /// so an update of the app must never lock anyone out of their account.
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            server = try box.decode(URL.self, forKey: .server)
            snapshot = (try? box.decode(ReadSnapshot.self, forKey: .snapshot)) ?? ReadSnapshot()
            pending = box.lossyArray(forKey: .pending)
            bodies = box.lossyArray(forKey: .bodies)
            archivedBodies = box.lossyArray(forKey: .archivedBodies)
            covers = (try? box.decode([Int: String].self, forKey: .covers)) ?? [:]
        }
    }

    private let fileURL: URL
    private let client: ReadClient
    private let images: ImageStore
    /// Fetched ahead since the app started. Do not ask again on every refresh.
    private var prepared: Set<Int> = []
    private var rejected = 0
    /// Why some edits still wait although the server is reachable.
    public private(set) var delayed: ReadError?
    private var state: Storage
    private var active = true
    private var sync: Task<Void, Error>?
    private var revision = 0

    public init(client: ReadClient, fileURL: URL) throws {
        self.fileURL = fileURL
        self.client = client
        images = ImageStore(folder: fileURL.deletingLastPathComponent().appendingPathComponent("images", isDirectory: true))
        state = Storage(server: client.baseURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        // A file that cannot be opened right now is not a damaged one.
        let data = try Data(contentsOf: fileURL)
        if let saved = try? JSONDecoder().decode(Storage.self, from: data) {
            guard saved.server == client.baseURL else { throw ReadError.wrongCache }
            state = saved
        } else {
            let aside = Self.asideURL(fileURL)
            try? FileManager.default.removeItem(at: aside)
            try FileManager.default.moveItem(at: fileURL, to: aside)
        }
    }

    private static func asideURL(_ file: URL) -> URL {
        file.deletingPathExtension().appendingPathExtension("unreadable.json")
    }

    public var pendingCount: Int { state.pending.count }

    /// Edits the server refused for good since the last call.
    public func takeRejected() -> Int {
        defer { rejected = 0 }
        return rejected
    }

    public func cached() -> ReadSnapshot {
        var projected = state.snapshot
        for change in state.pending { projected.apply(change) }
        return projected
    }

    /// Optimistic UI is only returned after the operation is durably queued.
    @discardableResult
    public func change(_ change: ReadChange, article: Article? = nil) throws -> ReadSnapshot {
        var local = cached()
        var next = state
        if case let .readAll(ids, value) = change {
            let known = ids.filter { $0 > 0 && local.lookup($0) != nil }
            guard !known.isEmpty else { return local }
            next.pending.append(.readAll(known, value))
            try save(next)
            return cached()
        }
        guard let id = change.ids.first else { return local }
        // Search and watcher hits can be older than the locally synced feed window.
        if local.lookup(id) == nil, var article, article.id == id, article.id > 0 {
            article.content = nil
            next.snapshot.articles.append(article)
            next.snapshot.articles.sort { ($0.published, $0.id) > ($1.published, $1.id) }
            local.articles.append(article)
        }
        guard let item = local.lookup(id) else { throw ReadError.articleMissing }
        switch change {
        case .forget:
            guard item.kept != nil else { return local }
        case .read, .keep, .later, .opened, .readAll:
            guard item.id > 0 else { throw ReadError.articleMissing }
            if case let .later(_, until?) = change, !until.isEmpty, until != "someday" {
                let now = Date()
                guard let date = try? Date.readTimestamp(until),
                      date > now, date.timeIntervalSince(now) <= 365 * 86_400 else {
                    throw ReadError.invalidDeferral
                }
            }
        }
        next.pending.append(change)
        try save(next)
        return cached()
    }

    public func refresh(keepingChoice: Bool = false) async throws -> ReadSnapshot {
        try await synchronize(reload: true, keepingChoice: keepingChoice)
    }

    @discardableResult
    public func flush() async throws -> ReadSnapshot { try await synchronize(reload: false) }

    /// Serialize network writes across actor suspension points. Local edits remain responsive.
    private func synchronize(reload: Bool, keepingChoice: Bool = false) async throws -> ReadSnapshot {
        guard active else { throw CancellationError() }
        let predecessor = sync
        revision += 1
        let thisRevision = revision
        let task = Task {
            if let predecessor { _ = await predecessor.result }
            try Task.checkCancellation()
            guard self.active else { throw CancellationError() }
            try await self.sendPending()
            if !reload, let delayed = self.delayed { throw delayed }
            if reload {
                var fresh = try await self.client.snapshot(keepingChoiceOf: keepingChoice ? self.state.snapshot : nil)
                var next = self.state
                // Edits can arrive while fetching the server lists. An older item may
                // have left those lists, but replay still needs its local metadata.
                if !next.pending.isEmpty {
                    let missing = Set(next.pending.flatMap(\.ids)).subtracting(fresh.articles.map(\.id))
                    fresh.articles += next.snapshot.articles.filter { missing.contains($0.id) }
                    fresh.articles.sort { ($0.published, $0.id) > ($1.published, $1.id) }
                }
                next.snapshot = fresh
                let known = Set((fresh.articles + fresh.five).map(\.id))
                next.covers = next.covers.filter { known.contains($0.key) }
                try self.save(next)
            }
        }
        sync = task
        defer { if thisRevision == revision { sync = nil } }
        try await task.value
        return cached()
    }

    /// Edits of one article keep their order. One the server refuses or cannot process
    /// must not hold back the others, or every later refresh.
    private func sendPending() async throws {
        delayed = nil
        var held: Set<Int> = []
        var index = 0
        // Only this method removes entries, and synchronize() runs it one at a time.
        while index < state.pending.count {
            guard active else { throw CancellationError() }
            try Task.checkCancellation()
            let operation = state.pending[index]
            guard held.isDisjoint(with: operation.ids) else { index += 1; continue }
            let savedID: Int?
            do {
                savedID = try await send(operation)
            } catch ReadError.http(500) {
                held.formUnion(operation.ids)
                delayed = .http(500)
                index += 1
                continue
            } catch ReadError.http(let code) where [400, 404, 405, 409, 410, 413, 422].contains(code) {
                guard active else { throw CancellationError() }
                var next = state
                next.pending.remove(at: index)
                if code == 404 {
                    // A deleted feed item cannot be edited again. Its other edits would fail the same way.
                    next.pending.removeAll { change in
                        if case .forget = change { return false }
                        return change.ids == operation.ids
                    }
                }
                if case .opened = operation {} else { rejected += 1 }
                try save(next)
                index = min(index, state.pending.count)
                continue
            }
            guard active else { throw CancellationError() }
            var next = state
            if case let .forget(id) = operation {
                next.archivedBodies.removeAll { $0.id == id }
            }
            next.snapshot.apply(operation, savedID: savedID)
            next.pending.remove(at: index)
            try save(next)
        }
    }

    private func send(_ operation: ReadChange) async throws -> Int? {
        switch operation {
        case let .read(id, value):
            try await client.setRead(id: id, read: value)
        case let .readAll(ids, value):
            try await client.setRead(ids: ids, read: value)
        case let .opened(id):
            try await client.reportOpened(id: id)
        case let .later(id, until):
            // A timed deferral may have expired while offline.
            let expired = until.flatMap { try? Date.readTimestamp($0) }.map { $0 <= Date() } ?? false
            if expired { try await client.setRead(id: id, read: false) }
            try await client.setLater(id: id, later: expired ? nil : until)
        case let .keep(id):
            return try await client.keep(id: id)
        case let .forget(id):
            if let memoryID = state.snapshot.lookup(id)?.kept, memoryID > 0 {
                do { try await client.forget(id: memoryID) }
                catch ReadError.http(404) { /* A repeated delete already achieved its goal. */ }
            }
        }
        return nil
    }

    /// Return a previously fetched body when offline. This never marks an article read.
    public func article(id: Int, prefetch: Bool = false) async throws -> Article {
        guard active else { throw CancellationError() }
        let item: Article
        do {
            item = try await client.article(id: id, prefetch: prefetch)
        } catch let error as URLError {
            try Task.checkCancellation()
            guard let cached = state.bodies.first(where: { $0.id == id }) else {
                throw error
            }
            if !prefetch, !state.pending.contains(.opened(id)) {
                try change(.opened(id), article: cached)
            }
            return mergingState(cached)
        }
        guard active else { throw CancellationError() }
        var next = state
        if !prefetch { next.snapshot.apply(.opened(id)) }
        // A prefetch (or a failed full-page request) can return only the feed
        // excerpt after this article has already been opened in full.
        if item.page == "wanted",
           let full = state.bodies.first(where: { $0.id == id }),
           full.page != "wanted", full.content?.isEmpty == false {
            if !prefetch { try save(next) }
            return mergingState(full)
        }
        Self.cache(item, in: &next.bodies)
        next.covers[id] = Self.imagePaths(in: item.content ?? "").first ?? ""
        try save(next)
        return mergingState(item)
    }

    /// Signed proxy addresses in the server's cleaned HTML. Never the publisher's own.
    static func imagePaths(in html: String) -> [String] {
        html.matches(of: /<img\b[^>]*?\bsrc=["'](\/api\/v1\/image\?[^"']+)["']/.ignoresCase()).map {
            String($0.output.1).replacingOccurrences(of: "&amp;", with: "&")
        }
    }

    /// The picture for a list row, without storing the article's text.
    public func coverPath(id: Int) async throws -> String? {
        guard active, id > 0 else { return nil }
        if let known = state.covers[id] { return known.isEmpty ? nil : known }
        let html: String
        if let body = state.bodies.first(where: { $0.id == id })?.content { html = body }
        else { html = try await client.article(id: id, prefetch: true).content ?? "" }
        let path = Self.imagePaths(in: html).first
        // Written to disk along with the next change.
        state.covers[id] = path ?? ""
        return path
    }

    public func image(path: String) async throws -> Data {
        if let local = await images.data(path) { return local }
        let data = try await client.imageData(path: path)
        if active { await images.store(data, path: path) }
        return data
    }

    /// Texts and pictures for reading without a connection. Pictures wait for an unmetered network.
    public func prepareOffline(_ ids: [Int]) async {
        for id in ids.prefix(30) where id > 0 && !prepared.contains(id) {
            guard active, !Task.isCancelled else { return }
            var body = state.bodies.first { $0.id == id && $0.page != "wanted" && $0.content?.isEmpty == false }
            if body == nil {
                do { body = try await article(id: id, prefetch: true) }
                catch is URLError { return }
                catch { continue }
            }
            for path in Self.imagePaths(in: body?.content ?? "").prefix(12) {
                guard active, !Task.isCancelled else { return }
                if await images.contains(path) { continue }
                do {
                    let data = try await client.imageData(path: path, unmetered: true)
                    if active { await images.store(data, path: path) }
                } catch is URLError { return }
                catch { /* A single missing picture is not worth retrying now. */ }
            }
            prepared.insert(id)
        }
    }

    public func memoryArticle(id: Int) async throws -> Article {
        guard active else { throw CancellationError() }
        if id < 0 {
            guard let local = cached().memory.first(where: { $0.kept == id }) else { throw ReadError.articleMissing }
            if let body = state.bodies.first(where: { $0.id == local.id }) { return mergingState(body) }
            return try await article(id: local.id, prefetch: true)
        }
        let item: Article
        do {
            item = try await client.memoryArticle(id: id)
        } catch let error as URLError {
            try Task.checkCancellation()
            if let saved = state.archivedBodies.first(where: { $0.kept == id }) { return mergingState(saved) }
            if let local = cached().memory.first(where: { $0.kept == id }),
               let body = state.bodies.first(where: { $0.id == local.id }) { return mergingState(body) }
            throw error
        }
        var next = state
        Self.cache(item, in: &next.archivedBodies)
        try save(next)
        return mergingState(item)
    }

    private static func cache(_ item: Article, in articles: inout [Article]) {
        let limit = 8 * 1024 * 1024
        guard (item.content?.utf8.count ?? 0) <= limit else { return }
        articles.removeAll { $0.id == item.id }
        articles.insert(item, at: 0)
        var bytes = 0
        articles = Array(articles.prefix(80).prefix {
            bytes += $0.content?.utf8.count ?? 0
            return bytes <= limit
        })
    }

    private func mergingState(_ body: Article) -> Article {
        guard let live = cached().lookup(body.id) else { return body }
        var copy = body
        copy.read = live.read
        copy.later = live.later
        copy.kept = live.kept
        copy.why = live.why ?? body.why
        if copy.sourceId.isEmpty { copy.sourceId = live.sourceId }
        return copy
    }

    public func invalidate() async throws {
        active = false
        sync?.cancel()
        state = Storage(server: client.baseURL)
        await images.clear()
        try? FileManager.default.removeItem(at: Self.asideURL(fileURL))
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    private func save(_ next: Storage) throws {
        guard active else { throw CancellationError() }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(next)
        #if os(iOS)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
        state = next
    }
}

extension ReadSnapshot {
    func lookup(_ id: Int) -> Article? {
        articles.first { $0.id == id } ?? five.first { $0.id == id } ?? memory.first { $0.id == id }
    }

    public mutating func apply(_ change: ReadChange, savedID: Int? = nil) {
        if case let .readAll(ids, value) = change {
            for id in ids { apply(.read(id, value)) }
            return
        }
        guard let id = change.ids.first, var item = lookup(id) else { return }
        let counted = !item.read && !item.isLater
        let opened = item.opened == true || five.contains { $0.id == id && $0.opened == true }
        switch change {
        case .read(_, let value):
            item.read = value
            item.skipped = value && !opened ? true : nil
        case .later(_, let until):
            item.later = until
            if let until, !until.isEmpty {
                item.read = false
                item.skipped = nil
            }
        case .keep:
            item.kept = savedID ?? item.kept ?? -item.id
            if !memory.contains(where: { $0.id == item.id }) { memory.insert(item, at: 0) }
        case .forget:
            item.kept = nil
            memory.removeAll { $0.id == item.id }
        case .opened:
            item.opened = true
            item.skipped = nil
        case .readAll: break
        }
        let nowCounted = !item.read && !item.isLater
        if counted != nowCounted, let i = sources.firstIndex(where: { $0.id == item.sourceId }) {
            sources[i].unread = max(0, sources[i].unread + (nowCounted ? 1 : -1))
        }
        func reflect(_ list: inout [Article]) {
            if let i = list.firstIndex(where: { $0.id == item.id }) {
                list[i].kept = item.kept
                list[i].read = item.read
                list[i].later = item.later
                list[i].opened = item.opened ?? list[i].opened
                list[i].skipped = item.skipped
            }
        }
        reflect(&articles)
        reflect(&five)
        reflect(&memory)
    }
}
