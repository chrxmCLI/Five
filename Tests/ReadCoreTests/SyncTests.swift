import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ReadCore

private let host = URL(string: "https://sync.example.test")!

private func reply(_ request: URLRequest, _ json: String, _ status: Int = 200, mime: String = "application/json") -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": mime])!)
}

private func story(_ id: Int, extra: String = "") -> String {
    #"{"id":\#(id),"sourceId":"s","source":"Studio","title":"Title \#(id)","url":"https://example.test/\#(id)","published":"2026-01-01T10:00:0\#(id)Z","read":false,"summary":"","minutes":\#(id)\#(extra)}"#
}

/// Seven unread articles, the first five of them chosen.
private actor Server {
    var statuses: [Int: Int] = [:]
    var everything: Int?
    var offline = false
    private(set) var requests: [URLRequest] = []

    func set(_ id: Int, _ status: Int?) { statuses[id] = status }
    func all(_ status: Int?) { everything = status }
    func disconnect(_ value: Bool) { offline = value }
    func forget() { requests = [] }

    func handle(_ request: URLRequest) throws -> (Data, URLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        requests.append(request)
        if let everything { return reply(request, "{}", everything) }
        let path = request.url!.path.replacingOccurrences(of: "/api/v1/", with: "")
        switch path {
        case "items": return reply(request, #"{"items":[\#((1...7).map { story($0) }.joined(separator: ","))]}"#)
        case "today":
            let picks = (1...5).map { story($0) }.joined(separator: ",")
            return reply(request, #"{"picks":[\#(picks)],"upcoming":[\#(story(7))],"pickedAt":"2026-01-01T08:00:00Z"}"#)
        case "sources": return reply(request, #"{"sources":[{"id":"s","name":"","title":"Studio","folder":"","url":"","siteUrl":"","unread":7,"error":"404 Not Found"}]}"#)
        case "memory": return reply(request, #"{"kept":[]}"#)
        case "image": return reply(request, "picture", mime: "image/png")
        default:
            let id = Int(path.split(separator: "/").last ?? "") ?? 0
            if let status = statuses[id] { return reply(request, "{}", status) }
            if request.httpMethod == "PATCH" { return reply(request, "", 204) }
            return reply(request, #"{"item":\#(story(id, extra: #","content":"<p>Text</p><img src=\"/api/v1/image?u=a\#(id)&amp;s=x\">""#))}"#)
        }
    }
}

private struct Setup {
    let server = Server()
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("library.json")

    func library() throws -> ReadLibrary {
        let server = server
        return try ReadLibrary(client: ReadClient(baseURL: host, token: "fixture") { try await server.handle($0) }, fileURL: file)
    }
    func clean() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

@Test(arguments: [400, 409, 422]) func refusedEditIsDroppedAndOthersContinue(status: Int) async throws {
    let setup = Setup(); defer { setup.clean() }
    let library = try setup.library()
    _ = try await library.refresh()
    await setup.server.set(1, status)
    try await library.change(.read(1, true))
    try await library.change(.read(2, true))
    let result = try await library.flush()
    #expect(await library.pendingCount == 0)
    #expect(await library.takeRejected() == 1)
    #expect(await library.takeRejected() == 0)
    #expect(result.articles.filter(\.read).map(\.id) == [2])
    _ = try await library.refresh()
}

@Test func brokenEditWaitsWithoutBlockingRefresh() async throws {
    let setup = Setup(); defer { setup.clean() }
    let library = try setup.library()
    _ = try await library.refresh()
    await setup.server.set(1, 500)
    try await library.change(.read(1, true))
    try await library.change(.later(1, "someday"))
    try await library.change(.read(2, true))
    let result = try await library.refresh()
    #expect(await library.pendingCount == 2)
    #expect(await library.delayed == .http(500))
    #expect(result.articles.first { $0.id == 1 }?.isLater == true)
    await #expect(throws: ReadError.http(500)) { try await library.flush() }
    await setup.server.set(1, nil)
    _ = try await library.flush()
    #expect(await library.pendingCount == 0)
    #expect(await library.delayed == nil)
}

@Test(arguments: [401, 429, 503]) func editsSurviveARevokedTokenOrUnavailableServer(status: Int) async throws {
    let setup = Setup(); defer { setup.clean() }
    let library = try setup.library()
    _ = try await library.refresh()
    try await library.change(.read(1, true))
    try await library.change(.read(2, true))
    await setup.server.all(status)
    await setup.server.forget()
    await #expect(throws: ReadError.http(status)) { try await library.refresh() }
    #expect(await setup.server.requests.count == 1)
    #expect(await library.pendingCount == 2)
    #expect(await library.takeRejected() == 0)
}

@Test func cacheOfAnotherAppVersionKeepsEditsAndNeverLocksOut() async throws {
    let setup = Setup(); defer { setup.clean() }
    let folder = setup.file.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let foreign = #"{"server":"https://sync.example.test","snapshot":{"articles":[{"id":1},{"id":2,"sourceId":"s","source":"S","title":"T","url":"","published":1000,"summary":"","read":false}]},"pending":[{"read":{"_0":2,"_1":true}},{"unknown":{"_0":4}}]}"#
    try Data(foreign.utf8).write(to: setup.file)
    let library = try setup.library()
    #expect(await library.pendingCount == 1)
    #expect(await library.cached().articles.map(\.id) == [2])
    #expect(await library.cached().articles.first?.read == true)

    try Data("damaged".utf8).write(to: setup.file)
    let fresh = try setup.library()
    #expect(await fresh.cached() == ReadSnapshot())
    #expect(try await fresh.refresh().articles.count == 7)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["library.json", "library.unreadable.json"])
    try await fresh.invalidate()
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}

@Test func offlineReadingIsReportedAsOpened() async throws {
    let setup = Setup(); defer { setup.clean() }
    let library = try setup.library()
    _ = try await library.refresh()
    _ = try await library.article(id: 1, prefetch: true)
    await setup.server.disconnect(true)
    _ = try await library.article(id: 1)
    _ = try await library.article(id: 1)
    _ = try await library.article(id: 1, prefetch: true)
    try await library.change(.read(1, true))
    #expect(await library.pendingCount == 2)
    // Reading offline must not look like skipping.
    #expect(await library.cached().selection(.five).map(\.id) == [1, 2, 3, 4, 5])
    await setup.server.disconnect(false)
    await setup.server.forget()
    _ = try await library.flush()
    let sent = await setup.server.requests
    #expect(sent.map(\.httpMethod) == ["GET", "PATCH"])
    #expect(sent.first?.value(forHTTPHeaderField: "Purpose") == nil)
}

@Test func fiveCountsDecisionsAndOffersMore() async throws {
    let setup = Setup(); defer { setup.clean() }
    let library = try setup.library()
    var state = try await library.refresh()
    #expect(state.fiveProgress().next?.id == 1)
    #expect(state.fiveProgress().minutesLeft == 15)
    #expect(state.nextChoice == (try Date("2026-01-02T00:00:00Z", strategy: .iso8601)))
    #expect(state.sources.first?.error == "404 Not Found")
    #expect(state.sources.first?.displayName == "Studio")
    _ = try await library.article(id: 1)
    try await library.change(.read(1, true))
    try await library.change(.read(2, true))
    try await library.change(.later(3, "someday"))
    state = await library.cached()
    #expect(state.selection(.five).map(\.id) == [1, 4, 5])
    #expect(state.fiveProgress() == FiveProgress(total: 5, done: 3, minutesLeft: 9, next: state.five[3]))
    try await library.change(.readAll([4, 5, 99, -3], true))
    state = try await library.flush()
    #expect(state.fiveProgress().finished)
    #expect(state.moreForFive() == [7, 6])
    #expect(state.fiveProgress(extra: [7, 6]).done == 5)
    #expect(state.fiveProgress(extra: [7, 6]).next?.id == 7)
    #expect(state.selection(.five, extra: [7, 6]).map(\.id) == [1, 7, 6])
    try await library.change(.readAll([4, 5], false))
    #expect(await library.cached().selection(.five).map(\.id) == [1, 4, 5])
}

@Test func laterMatchesTheWebsite() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
    func choices(_ now: String) throws -> [String] {
        LaterChoice.choices(now: try Date(now, strategy: .iso8601), calendar: calendar).map { "\($0.kind) \($0.value)" }
    }
    #expect(try choices("2026-12-23T11:00:00Z") == [
        "tonight 2026-12-23T18:00:00Z", "tomorrow 2026-12-24T07:00:00Z", "weekend 2026-12-26T08:00:00Z", "someday someday"
    ])
    // Friday evening: tomorrow already is the weekend. On Saturday it means the next one.
    #expect(try choices("2026-12-25T18:00:00Z").map { $0.split(separator: " ")[0] } == ["tomorrow", "someday"])
    #expect(try choices("2026-12-26T18:00:00Z")[1] == "weekend 2027-01-02T08:00:00Z")
}

@Test func picturesStayAvailableOfflineAndLeaveOnSignOut() async throws {
    let setup = Setup(); defer { setup.clean() }
    let library = try setup.library()
    _ = try await library.refresh()
    await setup.server.forget()
    await library.prepareOffline([1, 2])
    await library.prepareOffline([1, 2])
    let requests = await setup.server.requests
    #expect(requests.count == 4)
    #expect(requests.filter { $0.url?.path == "/api/v1/image" }.allSatisfy { !$0.allowsExpensiveNetworkAccess && !$0.allowsConstrainedNetworkAccess })
    #expect(requests.filter { $0.url?.path != "/api/v1/image" }.allSatisfy { $0.value(forHTTPHeaderField: "Purpose") == "prefetch" })
    await setup.server.disconnect(true)
    let restored = try setup.library()
    let path = try #require(try await restored.coverPath(id: 1))
    #expect(path == "/api/v1/image?u=a1&s=x")
    #expect(try await restored.image(path: path) == Data("picture".utf8))
    await #expect(throws: URLError.self) { try await restored.image(path: "/api/v1/image?u=other&s=x") }
    try await restored.invalidate()
    #expect(try FileManager.default.contentsOfDirectory(atPath: setup.file.deletingLastPathComponent().path).isEmpty)
}

@Test func pictureStoreRemovesTheLeastRecentlyUsed() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ImageStore(folder: folder, limit: 1000)
    for name in ["a", "b", "c", "d"] {
        await store.store(Data(count: 240), path: name)
        try await Task.sleep(for: .milliseconds(15))
    }
    _ = await store.data("a")
    try await Task.sleep(for: .milliseconds(15))
    await store.store(Data(count: 240), path: "e")
    #expect(await store.contains("a"))
    #expect(await !store.contains("b"))
    #expect(await store.contains("e"))
    await store.store(Data(count: 900), path: "huge")
    #expect(await !store.contains("huge"))
}

@Test func managingFeedsAndSearchesSendsCompleteFields() async throws {
    let setup = Setup(); defer { setup.clean() }
    let recorder = Server()
    let client = try ReadClient(baseURL: host, token: "fixture") { request in
        _ = try await recorder.handle(request)
        return reply(request, request.url?.path == "/api/v1/items" ? #"{"items":[\#(story(3))],"next":"9.9"}"# : "{}")
    }
    let watcher = try JSONDecoder().decode(Watcher.self, from: Data(#"{"id":"w","name":"A","words":"b","new":2,"hook":"https://ntfy.example.test/x","entityId":4}"#.utf8))
    try await client.change(watcher, name: "Neu", words: "codex")
    try await client.markSeen(watcher)
    try await client.changeSource(id: "s", name: "Studio", folder: "Apple")
    #expect(try await client.search(" Sternwind ", source: "s").map(\.id) == [3])
    #expect(try await client.matches(for: watcher).map(\.id) == [3])
    #expect(try await client.search("  ").isEmpty)
    let sent = await recorder.requests
    #expect(sent.map { "\($0.httpMethod!) \($0.url!.path)" } == [
        "PATCH /api/v1/watchers/w", "POST /api/v1/watchers/w/seen", "PATCH /api/v1/sources/s", "GET /api/v1/items", "GET /api/v1/items"
    ])
    let fields = try #require(JSONSerialization.jsonObject(with: sent[0].httpBody!) as? [String: Any])
    #expect(fields["hook"] as? String == "https://ntfy.example.test/x")
    #expect(fields["entityId"] as? Int == 4)
    #expect(sent[3].url?.query == "limit=100&q=Sternwind&show=all&source=s")
}

@Test func backgroundRefreshLeavesTodaysChoiceAlone() async throws {
    let setup = Setup(); defer { setup.clean() }
    let library = try setup.library()
    let before = try await library.refresh()
    try await library.change(.read(1, true))
    await setup.server.forget()
    let after = try await library.refresh(keepingChoice: true)
    #expect(await setup.server.requests.allSatisfy { $0.url?.path != "/api/v1/today" })
    #expect(after.five.map(\.id) == before.five.map(\.id))
    #expect(after.fivePickedAt == before.fivePickedAt && after.upcoming == before.upcoming)
    #expect(after.articles.count == 7)
}
