import Foundation

/// The little that leaves the app for its extensions. Never the token, never article texts.
enum AppGroup {
    private static let store: UserDefaults? = {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "ReaderAppGroup") as? String,
              identifier.hasPrefix("group.") else { return nil }
        return UserDefaults(suiteName: identifier)
    }()

    static var five: FiveSummary? {
        get { store?.data(forKey: "five").flatMap { try? JSONDecoder().decode(FiveSummary.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) { store?.set(data, forKey: "five") }
            else { store?.removeObject(forKey: "five") }
        }
    }

    static func leave(address: String) { store?.set(address, forKey: "shared") }

    /// Each shared address is offered once.
    static func takeAddress() -> String? {
        defer { store?.removeObject(forKey: "shared") }
        return store?.string(forKey: "shared")
    }
}

struct FiveSummary: Codable, Equatable {
    struct Pick: Codable, Equatable, Identifiable {
        let id: Int
        let title: String
        let source: String
        let minutes: Int
        let done: Bool
    }
    let picks: [Pick]
    let nextChoice: Date?

    var done: Int { picks.filter(\.done).count }
    /// What is left comes first.
    var ordered: [Pick] { picks.filter { !$0.done } + picks.filter(\.done) }
}

enum AppLink: Equatable {
    case five, article(Int)

    var url: URL {
        switch self {
        case .five: URL(string: "readmobile://five")!
        case .article(let id): URL(string: "readmobile://article/\(id)")!
        }
    }

    init?(_ url: URL) {
        guard url.scheme == "readmobile" else { return nil }
        switch url.host() {
        case "five": self = .five
        case "article":
            guard let id = Int(url.lastPathComponent), id > 0 else { return nil }
            self = .article(id)
        default: return nil
        }
    }
}
