import Foundation

/// Server IDs are positive. Negative ids identify archived copies whose feed item no longer exists.
public struct Article: Identifiable, Codable, Hashable, Sendable {
    public var id: Int
    public var sourceId: String
    public var source: String
    public var title: String
    public var url: String
    public var published: Date
    public var summary: String
    public var author: String?
    public var content: String?
    public var minutes: Int?
    public var read: Bool
    public var later: String?
    /// The memory record id. Negative while the local save is waiting to sync.
    public var kept: Int?
    public var why: String?
    public var page: String?
    /// Marked read without having been opened. Read keeps these apart when it learns what you like.
    public var skipped: Bool?
    public var opened: Bool?

    public init(
        id: Int, sourceId: String, source: String, title: String, url: String, published: Date,
        summary: String = "", author: String? = nil, content: String? = nil, minutes: Int? = nil,
        read: Bool = false, later: String? = nil, kept: Int? = nil, why: String? = nil, page: String? = nil
    ) {
        self.id = id
        self.sourceId = sourceId
        self.source = source
        self.title = title
        self.url = url
        self.published = published
        self.summary = summary
        self.author = author
        self.content = content
        self.minutes = minutes
        self.read = read
        self.later = later
        self.kept = kept
        self.why = why
        self.page = page
    }

    public var isLater: Bool {
        guard let later, !later.isEmpty else { return false }
        if later == "someday" { return true }
        return (try? Date.readTimestamp(later))?.timeIntervalSinceNow ?? 0 > 0
    }
}

public struct ReadSource: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var title: String
    public var folder: String
    public var url: String
    public var siteUrl: String
    public var unread: Int
    /// Why the server's last fetch failed, in its own words. Nil when the feed answers.
    public var error: String?

    public var displayName: String { name.isEmpty ? title : name }

    public init(
        id: String, name: String, title: String = "", folder: String = "",
        url: String = "", siteUrl: String = "", unread: Int = 0, error: String? = nil
    ) {
        self.id = id
        self.name = name
        self.title = title
        self.folder = folder
        self.url = url
        self.siteUrl = siteUrl
        self.unread = unread
        self.error = error
    }
}

public struct ReadSnapshot: Codable, Equatable, Sendable {
    public var articles: [Article]
    public var five: [Article]
    /// The server's next best articles beyond the five.
    public var upcoming: [Article]
    public var fivePickedAt: Date?
    public var memory: [Article]
    public var sources: [ReadSource]
    public var updatedAt: Date?

    public init(
        articles: [Article] = [], five: [Article] = [], upcoming: [Article] = [], fivePickedAt: Date? = nil,
        memory: [Article] = [], sources: [ReadSource] = [], updatedAt: Date? = nil
    ) {
        self.articles = articles
        self.five = five
        self.upcoming = upcoming
        self.fivePickedAt = fivePickedAt
        self.memory = memory
        self.sources = sources
        self.updatedAt = updatedAt
    }

    /// Files written by another version of the app keep whatever can still be read.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        articles = box.lossyArray(forKey: .articles)
        five = box.lossyArray(forKey: .five)
        upcoming = box.lossyArray(forKey: .upcoming)
        fivePickedAt = try? box.decodeIfPresent(Date.self, forKey: .fivePickedAt)
        memory = box.lossyArray(forKey: .memory)
        sources = box.lossyArray(forKey: .sources)
        updatedAt = try? box.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

extension KeyedDecodingContainer {
    func lossyArray<Value: Decodable>(forKey key: Key) -> [Value] {
        ((try? decodeIfPresent([Lossy<Value>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
}

public enum ReadChange: Codable, Hashable, Sendable {
    case read(Int, Bool)
    case later(Int, String?)
    case keep(Int)
    case forget(Int)
    /// Opened from the offline copy. The server only learns about it afterwards.
    case opened(Int)
    case readAll([Int], Bool)

    var ids: [Int] {
        switch self {
        case .read(let id, _), .later(let id, _), .keep(let id), .forget(let id), .opened(let id): [id]
        case .readAll(let ids, _): ids
        }
    }
}

public enum ReadError: Error, LocalizedError, Equatable, Sendable {
    case invalidServer, invalidToken, invalidResponse, invalidImage, wrongCache, articleMissing, invalidDeferral
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidServer: NSLocalizedString("The server address must start with https:// and have no path.", bundle: .module, comment: "")
        case .invalidToken: NSLocalizedString("Enter a valid Read token.", bundle: .module, comment: "")
        case .invalidResponse: NSLocalizedString("Read returned an incomplete or invalid response.", bundle: .module, comment: "")
        case .invalidImage: NSLocalizedString("The article image is invalid or too large.", bundle: .module, comment: "")
        case .wrongCache: NSLocalizedString("The saved articles belong to another server.", bundle: .module, comment: "")
        case .invalidDeferral: NSLocalizedString("Choose a time within the next 365 days.", bundle: .module, comment: "")
        case .articleMissing: NSLocalizedString("This article is unavailable.", bundle: .module, comment: "")
        case .http(401), .http(403): NSLocalizedString("Access denied. Check your Read token.", bundle: .module, comment: "")
        case .http(429): NSLocalizedString("Too many requests. Try again later.", bundle: .module, comment: "")
        case .http(let code): String(format: NSLocalizedString("Read declined the request (HTTP %ld).", bundle: .module, comment: "HTTP status code"), code)
        }
    }
}
