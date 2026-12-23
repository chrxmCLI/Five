import Foundation

public enum Shelf: Hashable, Sendable {
    case today, unread, later, memory, five, all
    case source(String, String)

    public var name: String {
        switch self {
        case .all: NSLocalizedString("All articles", bundle: .module, comment: "")
        case .today: NSLocalizedString("Today", bundle: .module, comment: "")
        case .unread: NSLocalizedString("All unread", bundle: .module, comment: "")
        case .later: NSLocalizedString("Later", bundle: .module, comment: "")
        case .memory: NSLocalizedString("Memory", bundle: .module, comment: "")
        case .five: NSLocalizedString("Your 5", bundle: .module, comment: "")
        case .source(_, let title): title
        }
    }
}

public extension ReadSnapshot {
    func selection(_ shelf: Shelf, now: Date = .now, query: String = "", extra: [Int] = []) -> [Article] {
        let rows: [Article]
        switch shelf {
        case .all: rows = articles
        case .memory: rows = memory
        case .five: rows = fivePicks(extra: extra).filter { !$0.isLater && $0.skipped != true }
        case .later: rows = articles.filter { $0.isLater && !$0.read }
        case .today:
            let since = now.addingTimeInterval(-86400)
            rows = articles.filter { !$0.isLater && $0.published >= since && $0.published <= now }
        case .unread: rows = articles.filter { !$0.isLater && !$0.read }
        case .source(let id, _): rows = articles.filter { !$0.isLater && $0.sourceId == id }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return rows }
        return rows.filter { item in
            [item.title, item.source, item.summary, item.author ?? ""].contains { $0.localizedStandardContains(needle) }
        }
    }
}

/// How far today's choice has been read. Put off and skipped articles count as decided, as on the website.
public struct FiveProgress: Equatable, Sendable {
    public let total: Int
    public let done: Int
    public let minutesLeft: Int
    public let next: Article?
    public var finished: Bool { total > 0 && done == total }
}

public extension ReadSnapshot {
    /// How long the server keeps a choice before the next visit makes a new one.
    static let choiceLasts: TimeInterval = 16 * 3600

    var nextChoice: Date? { fivePickedAt?.addingTimeInterval(Self.choiceLasts) }

    func fivePicks(extra: [Int] = []) -> [Article] {
        let chosen = Set(five.map(\.id))
        return five + extra.filter { !chosen.contains($0) }.compactMap { id in articles.first { $0.id == id } }
    }

    func fiveProgress(extra: [Int] = []) -> FiveProgress {
        let picks = fivePicks(extra: extra)
        let open = picks.filter { !$0.read && !$0.isLater }
        return FiveProgress(total: picks.count, done: picks.count - open.count,
                            minutesLeft: open.reduce(0) { $0 + max(1, $1.minutes ?? 1) }, next: open.first)
    }

    /// Five more on request: first what the server ranked next, then the newest.
    func moreForFive(extra: [Int] = []) -> [Int] {
        var taken = Set(five.map(\.id) + extra)
        let candidates = upcoming.compactMap { next in articles.first { $0.id == next.id } } + articles
        return Array(candidates.filter { !$0.read && !$0.isLater && taken.insert($0.id).inserted }.prefix(5).map(\.id))
    }
}

/// The same moments the website offers.
public struct LaterChoice: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case tonight, tomorrow, weekend, someday }
    public let kind: Kind
    public let date: Date?
    public var id: Kind { kind }
    public var value: String { date.map(Self.value) ?? "someday" }

    public static func value(_ date: Date) -> String { date.formatted(.iso8601) }

    public static func choices(now: Date = .now, calendar: Calendar = .current) -> [LaterChoice] {
        func at(_ days: Int, _ hour: Int) -> Date? {
            calendar.date(byAdding: .day, value: days, to: now)
                .flatMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
        }
        var choices: [LaterChoice] = []
        if calendar.component(.hour, from: now) < 17, let date = at(0, 19) { choices.append(.init(kind: .tonight, date: date)) }
        if let date = at(1, 8) { choices.append(.init(kind: .tomorrow, date: date)) }
        // Gregorian weekdays start with Sunday as 1, Saturday is 7.
        let days = (7 - calendar.component(.weekday, from: now)) % 7
        let saturday = days == 0 ? 7 : days
        if saturday > 1, let date = at(saturday, 9) { choices.append(.init(kind: .weekend, date: date)) }
        choices.append(.init(kind: .someday, date: nil))
        return choices
    }
}

public extension Article {
    /// When a deferred article returns to the feed. Nil without a date.
    var returns: Date? {
        guard isLater, let later, later != "someday" else { return nil }
        return try? Date.readTimestamp(later)
    }
}

public struct Annotation: Decodable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let quote: String
    public let note: String?
    /// Start in the whitespace-normalized article, counted in Unicode scalars.
    public let at: Int?

    public init(id: Int, quote: String, note: String?, at: Int? = nil) {
        self.id = id
        self.quote = quote
        self.note = note
        self.at = at
    }
}

public extension ReadClient {
    func highlights(memoryID: Int) async throws -> [Annotation] {
        guard memoryID > 0 else { throw ReadError.articleMissing }
        struct Response: Decodable {
            struct Entry: Decodable { let marks: [Annotation]? }
            let kept: Entry
        }
        return try decode(Response.self, await request("memory/\(memoryID)")).kept.marks ?? []
    }

    @discardableResult
    func highlight(memoryID: Int, quote: String, note: String, at: Int = 0) async throws -> Annotation? {
        guard memoryID > 0 else { throw ReadError.articleMissing }
        struct Mark: Encodable { let quote: String; let at: Int; let note: String }
        struct Response: Decodable { let mark: Annotation? }
        let body = try JSONEncoder().encode(Mark(quote: quote, at: max(0, at), note: note))
        let data = try await request("memory/\(memoryID)/marks", method: "POST", body: body)
        return try decode(Response.self, data).mark
    }

    func changeHighlight(id: Int, note: String) async throws {
        guard id > 0 else { throw ReadError.articleMissing }
        let body = try JSONEncoder().encode(["note": note])
        _ = try await request("marks/\(id)", method: "PATCH", body: body)
    }

    func removeHighlight(id: Int) async throws {
        guard id > 0 else { throw ReadError.articleMissing }
        _ = try await request("marks/\(id)", method: "DELETE")
    }
}

public enum TaskLinkError: LocalizedError, Sendable {
    case alreadySent, notLinked

    public var errorDescription: String? {
        switch self {
        case .alreadySent: NSLocalizedString("This article has already been sent to OpenTodo.", bundle: .module, comment: "")
        case .notLinked: NSLocalizedString("Connect OpenTodo in Read’s web settings first.", bundle: .module, comment: "")
        }
    }
}

public extension ReadClient {
    struct TaskStatus: Decodable, Sendable {
        public let linked: Bool
        public let sent: Bool
    }

    func taskStatus(id: Int) async throws -> TaskStatus {
        guard id > 0 else { throw ReadError.articleMissing }
        return try decode(TaskStatus.self, await request("items/\(id)/opentodo"))
    }
}
