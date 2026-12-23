import Foundation
import XCTest
@testable import ReadCore

final class ShelfTests: XCTestCase {
    func testTodayAndPicksRemainIndependent() {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        func story(_ id: Int, secondsAgo: Double) -> Article {
            Article(id: id, sourceId: "a", source: "Welt", title: "Licht \(id)", url: "", published: now.addingTimeInterval(-secondsAgo))
        }
        let latest = story(1, secondsAgo: 0)
        let old = story(2, secondsAgo: 86401)
        let edge = story(3, secondsAgo: 86400)
        let future = story(4, secondsAgo: -60)
        var s = ReadSnapshot(articles: [latest, edge, old, future], five: [old])
        XCTAssertEqual(s.selection(.today, now: now).map(\.id), [1, 3])
        XCTAssertEqual(s.selection(.five).map(\.id), [2])
        s.apply(.read(1, true))
        XCTAssertEqual(s.selection(.today, now: now).count, 2)
        XCTAssertFalse(s.selection(.unread).contains(where: { $0.id == 1 }))
        s.apply(.later(3, "someday"))
        XCTAssertEqual(s.selection(.today, now: now).map(\.id), [1])
        XCTAssertEqual(s.selection(.later).map(\.id), [3])
        s.apply(.keep(2), savedID: 11)
        XCTAssertEqual(s.selection(.memory, query: "licht").first?.kept, 11)
        XCTAssertTrue(s.selection(.memory, query: "anders").isEmpty)
    }
}
