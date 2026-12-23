import Foundation
import ReadCore

enum Examples {
    static let photos = ["space", "desk", "night", "camera", "hills", "road", "desk", "night"]
    static func summary(for article: Article) -> String {
        if article.id == 1 {
            return String(localized: "demo.summary")
        }
        return article.summary
    }

    static func snapshot() -> ReadSnapshot {
        let stories = [
            ("Orbit", String(localized: "demo.1.title"), String(localized: "demo.1.intro"),
             String(localized: "demo.1.body"), "Aus drei deiner Quellen"),
            ("Form", String(localized: "demo.2.title"), String(localized: "demo.2.intro"),
             String(localized: "demo.2.body"), "Passt zu deiner Sammlung Design"),
            ("Nachtzug", String(localized: "demo.3.title"), String(localized: "demo.3.intro"),
             String(localized: "demo.3.body"), "Eine häufig gelesene Quelle"),
            ("Blende", String(localized: "demo.4.title"), String(localized: "demo.4.intro"),
             String(localized: "demo.4.body"), "Aus drei deiner Quellen"),
            ("Draußen", String(localized: "demo.5.title"), String(localized: "demo.5.intro"),
             String(localized: "demo.5.body"), "Passt zu einem gemerkten Text"),
            ("Westwärts", String(localized: "demo.6.title"), String(localized: "demo.6.intro"),
             String(localized: "demo.6.body"), ""),
            ("Studio", String(localized: "demo.7.title"), String(localized: "demo.7.intro"),
             String(localized: "demo.7.body"), ""),
            ("Licht", String(localized: "demo.8.title"), String(localized: "demo.8.intro"),
             String(localized: "demo.8.body"), "")
        ]
        let now = Date()
        let rows = stories.enumerated().map { index, s in
            Article(id: index + 1, sourceId: String(index), source: s.0, title: s.1, url: "",
                    published: now.addingTimeInterval(index == 7 ? -90000 : Double(-240 - 1070 * index)),
                    summary: s.2, content: "<img src=\"/api/v1/image?u=demo&s=\(index)\"><p>\(s.2)</p><p>\(s.3)</p>",
                    minutes: [4, 3, 6, 2, 5, 7, 3, 4][index], why: s.4.isEmpty ? nil : NSLocalizedString(s.4, comment: ""))
        }
        #if DEBUG
        // A list long enough to scroll, for the interface tests.
        if ProcessInfo.processInfo.arguments.contains("--many") {
            let many = (9...90).map { id in
                Article(id: id, sourceId: "0", source: "Orbit", title: "Artikel \(id)", url: "",
                        published: now.addingTimeInterval(-100_000 - Double(id) * 60))
            }
            return ReadSnapshot(articles: rows + many, updatedAt: now)
        }
        #endif
        return ReadSnapshot(articles: rows, five: Array(rows.prefix(5)), fivePickedAt: now,
                            sources: rows.map { ReadSource(id: $0.sourceId, name: $0.source, unread: 1) }, updatedAt: now)
    }
}
