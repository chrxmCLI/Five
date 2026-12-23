import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// No cookies or shared URL cache. Even same-origin redirects are refused.
private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

// Older Foundation versions require the fractional-seconds option explicitly.
extension Date {
    static func readTimestamp(_ raw: String) throws -> Date {
        if let date = try? Date(raw, strategy: .iso8601) { return date }
        return try Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true))
    }
}

public struct ReadClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    public let baseURL: URL
    private let token: String
    private let language: [String: String]
    private let transport: Transport
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 70
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// Only accept a bare HTTPS origin. A token must never follow a pasted link.
    public static func serverURL(_ address: String) throws -> URL {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed, encodingInvalidCharacters: false) else { throw ReadError.invalidServer }
        try validateOrigin(url)
        return url
    }

    private static func validateOrigin(_ baseURL: URL) throws {
        guard let url = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              url.scheme?.lowercased() == "https", !(url.host ?? "").isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.percentEncodedPath.isEmpty || url.percentEncodedPath == "/",
              url.port.map({ (1...65535).contains($0) }) ?? true else { throw ReadError.invalidServer }
    }

    public init(baseURL: URL, token: String) throws {
        try self.init(baseURL: baseURL, token: token) { request in
            try await Self.session.data(for: request)
        }
    }

    init(baseURL: URL, token: String, preferredLanguage: String? = Locale.preferredLanguages.first,
         transport: @escaping Transport) throws {
        try Self.validateOrigin(baseURL)
        // The server selects its own fallback for unsupported languages.
        if let preferredLanguage, let code = Locale.Language(identifier: preferredLanguage).languageCode {
            language = ["lang": code.identifier]
        } else {
            language = [:]
        }
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ReadError.invalidToken }
        self.baseURL = baseURL
        self.token = value
        self.transport = transport
    }

    func request(
        _ endpoint: String, method: String = "GET", query: [String: String] = [:],
        body: Data? = nil, prefetch: Bool = false, image: Bool = false, unmetered: Bool = false
    ) async throws -> Data {
        guard var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw ReadError.invalidServer
        }
        parts.path = "/api/v1/" + endpoint
        if !query.isEmpty {
            parts.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
            // Go decodes + as whitespace in queries, including in signed image URLs.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw ReadError.invalidServer }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue(image ? "image/*" : "application/json", forHTTPHeaderField: "Accept")
        if unmetered {
            req.allowsExpensiveNetworkAccess = false
            req.allowsConstrainedNetworkAccess = false
        }
        if prefetch { req.setValue("prefetch", forHTTPHeaderField: "Purpose") }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await transport(req)
        guard let http = response as? HTTPURLResponse else { throw ReadError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw ReadError.http(http.statusCode) }
        if image {
            guard http.mimeType?.lowercased().hasPrefix("image/") == true, !data.isEmpty,
                  data.count <= 10 * 1024 * 1024 else { throw ReadError.invalidImage }
        }
        return data
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            return try Date.readTimestamp(raw)
        }
        do { return try decoder.decode(type, from: data) }
        catch { throw ReadError.invalidResponse }
    }

    private struct ListPage: Decodable { let items: [Article]; let next: String? }
    private struct SourceList: Decodable { let sources: [ReadSource] }
    public struct Five: Decodable, Sendable {
        public let picks: [Article]
        public let upcoming: [Article]?
        /// Empty while the server has nothing to choose from.
        let pickedAt: String?
        public var chosenAt: Date? { pickedAt.flatMap { try? Date.readTimestamp($0) } }
    }
    private struct Item: Decodable { let item: Article }
    private struct Kept: Decodable {
        let id: Int
        let itemId: Int?
        let source, title, url: String
        let published: Date
        let author, content, note: String?

        var article: Article {
            Article(id: itemId ?? -id, sourceId: "", source: source, title: title, url: url, published: published,
                    summary: note ?? "", author: author, content: content, read: true, kept: id)
        }
    }
    private struct MemoryPage: Decodable { let kept: [Kept]; let next: String? }
    private struct MemoryRecord: Decodable { let kept: Kept }
    private struct Saved: Decodable { struct Record: Decodable { let id: Int }; let kept: Record }

    /// Keep all unread/deferred items and at least the last 24h, without redownloading the entire read history.
    /// Asking for today's choice can make the server choose anew. Pass the current state to leave it alone.
    public func snapshot(keepingChoiceOf current: ReadSnapshot? = nil) async throws -> ReadSnapshot {
        async let recent = items(show: "all", through: Date().addingTimeInterval(-86_400))
        async let unread = items(show: "unread")
        async let deferred = items(show: "later")
        async let sources = sources()
        async let five = current == nil ? five() : nil
        async let memory = memory()
        let (recentItems, unreadItems, laterItems, feeds, choice, kept) =
            try await (recent, unread, deferred, sources, five, memory)
        let picks = (choice?.picks ?? []).map { pick in
            var copy = pick
            if pick.read, pick.skipped != true { copy.opened = true }
            return copy
        }
        var known = Set<Int>()
        var articles = (recentItems + unreadItems + laterItems + picks).filter { known.insert($0.id).inserted }
        articles.sort { ($0.published, $0.id) > ($1.published, $1.id) }
        let byID = Dictionary(uniqueKeysWithValues: articles.map { ($0.id, $0) })
        let archive = kept.map { article in
            var copy = article
            if let current = byID[article.id] {
                copy.sourceId = current.sourceId
                copy.read = current.read
                copy.later = current.later
            }
            return copy
        }
        if let current {
            let kept = current.five.map { pick in
                var copy = pick
                if let live = byID[pick.id] {
                    copy.read = live.read
                    copy.later = live.later
                    copy.kept = live.kept
                    if !live.read { copy.skipped = nil }
                }
                return copy
            }
            return ReadSnapshot(articles: articles, five: kept, upcoming: current.upcoming, fivePickedAt: current.fivePickedAt,
                                memory: archive, sources: feeds, updatedAt: Date())
        }
        return ReadSnapshot(articles: articles, five: picks, upcoming: choice?.upcoming ?? [], fivePickedAt: choice?.chosenAt,
                            memory: archive, sources: feeds, updatedAt: Date())
    }

    private func items(show: String, through: Date? = nil) async throws -> [Article] {
        var query = ["show": show, "limit": "200"]
        var result: [Article] = []
        var visited = Set<String>()
        while true {
            try Task.checkCancellation()
            let page = try decode(ListPage.self, await request("items", query: query))
            result += page.items
            if let through, let last = page.items.last, last.published < through { break }
            guard let next = page.next, !next.isEmpty else { break }
            guard visited.insert(next).inserted else { throw ReadError.invalidResponse }
            query["before"] = next
        }
        return result
    }

    public func sources() async throws -> [ReadSource] {
        try decode(SourceList.self, await request("sources")).sources
    }

    public func five() async throws -> Five {
        try decode(Five.self, await request("today", query: language))
    }

    public func feedback(id: Int, more: Bool) async throws {
        _ = try await request("today/feedback/\(id)", method: "POST", query: language,
                              body: JSONEncoder().encode(["more": more]))
    }

    public func memory() async throws -> [Article] {
        var query: [String: String] = [:]
        var result: [Article] = []
        var visited = Set<String>()
        while true {
            try Task.checkCancellation()
            let page = try decode(MemoryPage.self, await request("memory", query: query))
            result += page.kept.map(\.article)
            guard let next = page.next, !next.isEmpty else { break }
            guard visited.insert(next).inserted else { throw ReadError.invalidResponse }
            query["before"] = next
        }
        return result
    }

    public func article(id: Int, prefetch: Bool = false) async throws -> Article {
        guard id > 0 else { throw ReadError.articleMissing }
        let item = try decode(Item.self, await request("items/\(id)", prefetch: prefetch)).item
        if !prefetch, item.page == "wanted" {
            do {
                return try decode(Item.self, await request("items/\(id)/page", method: "POST")).item
            } catch {
                try Task.checkCancellation()
                // If the publisher refuses a complete page, preserve the feed's content.
            }
        }
        return item
    }

    public func memoryArticle(id: Int) async throws -> Article {
        guard id > 0 else { throw ReadError.articleMissing }
        return try decode(MemoryRecord.self, await request("memory/\(id)")).kept.article
    }

    public func setRead(id: Int, read: Bool) async throws {
        _ = try await request("items/\(id)", method: "PATCH", body: JSONEncoder().encode(["read": read]))
    }

    /// Repeating this is harmless, so an interrupted batch can simply be sent again.
    public func setRead(ids: [Int], read: Bool) async throws {
        for start in stride(from: 0, to: ids.count, by: 6) {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for id in ids[start..<min(start + 6, ids.count)] {
                    group.addTask {
                        do { try await setRead(id: id, read: read) }
                        catch ReadError.http(404) { /* The feed no longer has this article. */ }
                    }
                }
                try await group.waitForAll()
            }
        }
    }

    /// Read counts an article as opened when it is fetched without the prefetch header.
    public func reportOpened(id: Int) async throws {
        _ = try await request("items/\(id)")
    }

    public func setLater(id: Int, later: String?) async throws {
        struct State: Encodable { let later: String; let read: Bool? }
        let value = later ?? ""
        let state = State(later: value, read: value.isEmpty ? nil : false)
        _ = try await request("items/\(id)", method: "PATCH", body: JSONEncoder().encode(state))
    }

    public func keep(id: Int) async throws -> Int {
        let data = try await request("memory", method: "POST", body: JSONEncoder().encode(["itemId": id]))
        return try decode(Saved.self, data).kept.id
    }

    public func forget(id: Int) async throws {
        _ = try await request("memory/\(id)", method: "DELETE")
    }

    public func addSource(url: String, folder: String = "") async throws {
        _ = try await request("sources", method: "POST", body: JSONEncoder().encode(["url": url, "folder": folder]))
    }

    public func summary(id: Int) async throws -> String {
        struct Summary: Decodable { let summary: String }
        let data = try await request("items/\(id)/summary", method: "POST", body: JSONEncoder().encode(language))
        return try decode(Summary.self, data).summary
    }

    public func sendToOpenTodo(id: Int) async throws {
        let status = try await taskStatus(id: id)
        guard !status.sent else { throw TaskLinkError.alreadySent }
        guard status.linked else { throw TaskLinkError.notLinked }
        let data = try await request("items/\(id)/opentodo", method: "POST")
        guard try decode(TaskStatus.self, data).sent else { throw ReadError.invalidResponse }
    }

    /// Only forward signed paths to the configured origin. Never accept an article-supplied host.
    public func imageData(path: String, unmetered: Bool = false) async throws -> Data {
        guard path.hasPrefix("/api/v1/image?"), let parts = URLComponents(string: path),
              parts.path == "/api/v1/image", parts.host == nil, parts.scheme == nil, parts.fragment == nil,
              let items = parts.queryItems, items.count == 2,
              let url = items.first(where: { $0.name == "u" })?.value, !url.isEmpty,
              let signature = items.first(where: { $0.name == "s" })?.value, !signature.isEmpty else {
            throw ReadError.invalidImage
        }
        return try await request("image", query: ["u": url, "s": signature], image: true, unmetered: unmetered)
    }
}

public struct Watcher: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let words: String
    public var new: Int
    // Set on the website. Changing a watcher replaces every field, so they travel along.
    public var hook: String? = nil
    public var entityId: Int? = nil
}

public struct FeedPreview: Decodable, Sendable {
    public let url: String
    public let title: String
    public let description: String?
    public let following: Bool
    public let folder: String?
}

public extension ReadClient {
    func previewSource(url: String) async throws -> FeedPreview {
        struct Response: Decodable { let preview: FeedPreview }
        let body = try JSONEncoder().encode(["url": url])
        return try decode(Response.self, await request("sources/preview", method: "POST", body: body)).preview
    }

    func watchers() async throws -> [Watcher] {
        struct Response: Decodable { let watchers: [Watcher] }
        return try decode(Response.self, await request("watchers")).watchers
    }

    /// The newest matches. A broad search can cover the whole archive.
    func matches(for watcher: Watcher) async throws -> [Article] {
        guard !watcher.id.isEmpty else { throw ReadError.invalidResponse }
        return try decode(ListPage.self, await request("items", query: [
            "show": "all", "limit": "100", "watcher": watcher.id
        ])).items
    }

    /// Server-generated identifiers must occupy exactly one path segment.
    private func pathID(_ id: String) throws -> String {
        guard !id.isEmpty, id != ".", id != "..",
              id.utf8.allSatisfy({ byte in
                  switch byte {
                  case 48...57, 65...90, 97...122: true
                  default: "-._~+".utf8.contains(byte)
                  }
              }) else { throw ReadError.invalidResponse }
        return id
    }

    func markSeen(_ watcher: Watcher) async throws {
        _ = try await request("watchers/\(pathID(watcher.id))/seen", method: "POST")
    }

    func addWatcher(name: String, words: String) async throws {
        _ = try await request("watchers", method: "POST", body: JSONEncoder().encode(["name": name, "words": words]))
    }

    func change(_ watcher: Watcher, name: String, words: String) async throws {
        struct Fields: Encodable { let name, words: String; let hook: String?; let entityId: Int? }
        let body = try JSONEncoder().encode(Fields(name: name, words: words, hook: watcher.hook, entityId: watcher.entityId))
        _ = try await request("watchers/\(pathID(watcher.id))", method: "PATCH", body: body)
    }

    func remove(_ watcher: Watcher) async throws {
        _ = try await request("watchers/\(pathID(watcher.id))", method: "DELETE")
    }

    /// Titles and full texts of everything the server still has, newest first.
    func search(_ words: String, source: String? = nil) async throws -> [Article] {
        let term = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.utf8.count <= 200 else { return [] }
        var query = ["show": "all", "limit": "100", "q": term]
        query["source"] = source
        return try decode(ListPage.self, await request("items", query: query)).items
    }

    /// The server replaces both values. An empty name returns to the feed's own title.
    func changeSource(id: String, name: String, folder: String) async throws {
        _ = try await request("sources/\(pathID(id))", method: "PATCH", body: JSONEncoder().encode(["name": name, "folder": folder]))
    }

    func removeSource(id: String) async throws {
        _ = try await request("sources/\(pathID(id))", method: "DELETE")
    }

    func fetchSource(id: String) async throws {
        _ = try await request("sources/\(pathID(id))/refresh", method: "POST")
    }

    func similar(id: Int) async throws -> [Article] {
        guard id > 0 else { throw ReadError.articleMissing }
        return try decode(ListPage.self, await request("items/\(id)/similar")).items
    }

    func searchMemory(_ words: String) async throws -> [Article] {
        let term = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let data = try await request("memory", query: ["q": term])
        return try decode(MemoryPage.self, data).kept.map(\.article)
    }
}
