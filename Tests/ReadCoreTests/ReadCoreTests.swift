import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ReadCore

private let host = URL(string: "https://read.example.test")!
private let sample = """
{"id":7,"sourceId":"s","source":"Studio","title":"A title","url":"https://example.test/7",
"published":"2026-12-23T09:00:00.123Z","read":false,"summary":"Intro","minutes":3}
"""

private func reply(_ request: URLRequest, _ json: String, status: Int = 200, mime: String = "application/json")
    -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status,
                                    httpVersion: nil, headerFields: ["Content-Type": mime])!)
}

private actor Fixture {
    private var offline = false
    private(set) var writes: [URLRequest] = []

    func disconnect(_ value: Bool) { offline = value }

    func handle(_ req: URLRequest) throws -> (Data, URLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        let url = req.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if req.httpMethod != "GET" { writes.append(req) }
        switch url.path {
        case "/api/v1/sources":
            return reply(req, #"{"sources":[{"id":"s","name":"Studio","title":"Studio","folder":"Tech","url":"","siteUrl":"","unread":1}]}"#)
        case "/api/v1/today":
            return reply(req, "{\"picks\":[\(sample)]}")
        case "/api/v1/items":
            if query.contains(URLQueryItem(name: "show", value: "later")) {
                return reply(req, #"{"items":[]}"#)
            }
            if query.contains(URLQueryItem(name: "show", value: "unread")) {
                if query.contains(URLQueryItem(name: "before", value: "12.7")) {
                    let older = sample.replacingOccurrences(of: "\"id\":7", with: "\"id\":5")
                    return reply(req, "{\"items\":[\(older)]}")
                }
                return reply(req, "{\"items\":[\(sample)],\"next\":\"12.7\"}")
            }
            return reply(req, "{\"items\":[\(sample)]}")
        case "/api/v1/items/7":
            if req.httpMethod == "PATCH" { return reply(req, "", status: 204) }
            let body = String(sample.dropLast()) + #","content":"<p>Text</p>","page":"wanted"}"#
            return reply(req, "{\"item\":\(body)}")
        case "/api/v1/items/7/page":
            return reply(req, "", status: 422)
        case "/api/v1/memory":
            if req.httpMethod == "POST" { return reply(req, #"{"kept":{"id":21}}"#, status: 201) }
            return reply(req, #"{"kept":[{"id":9,"source":"Old","title":"Detached","url":"","published":"2026-12-22T00:00:00Z"}]}"#)
        case "/api/v1/memory/21": return reply(req, "", status: 204)
        case "/api/v1/today/feedback/7": return reply(req, #"{"picks":[]}"#)
        default: throw ReadError.invalidResponse
        }
    }
}

private func cacheURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("read.json")
}

@Test func validatesCredentialsAndTransport() async throws {
    for unsafe in ["http://read.example.test", "https://me@read.example.test", "https://read.example.test/other"] {
        #expect(throws: ReadError.invalidServer) { try ReadClient(baseURL: URL(string: unsafe)!, token: "fixture") }
    }
    #expect(throws: ReadError.invalidToken) { try ReadClient(baseURL: host, token: "one\r\ntwo") }
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        #expect(req.value(forHTTPHeaderField: "Purpose") == "prefetch")
        #expect(req.url?.host == "read.example.test")
        return reply(req, "", status: 302)
    }
    await #expect(throws: ReadError.http(302)) { try await client.article(id: 7, prefetch: true) }
}

@Test func imageAcceptsOnlySignedRelativePath() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        #expect(req.url?.host == "read.example.test")
        #expect(req.url?.path == "/api/v1/image")
        #expect(req.url?.absoluteString.contains("a%2Bb") == true)
        return reply(req, "image bytes", mime: "image/png")
    }
    for bad in ["https://other.example.test/api/v1/image?u=x&s=y", "//evil.test/", "/api/v1/image?u=x", "/api/v1/items/7"] {
        await #expect(throws: ReadError.invalidImage) { try await client.imageData(path: bad) }
    }
    let bytes = try await client.imageData(path: "/api/v1/image?u=https%3A%2F%2Fexample.test%2Fa%2Bb&s=sign")
    #expect(!bytes.isEmpty)
}

@Test func decodesScrollsAndPreservesFeedOnPageFailure() async throws {
    let fixture = Fixture()
    let client = try ReadClient(baseURL: host, token: "fixture") { try await fixture.handle($0) }
    let state = try await client.snapshot()
    #expect(state.articles.map(\.id) == [7, 5])
    #expect(state.five.map(\.id) == [7])
    #expect(state.memory.first?.id == -9)
    #expect(state.memory.first?.kept == 9)
    #expect(state.sources.first?.folder == "Tech")
    _ = try await client.article(id: 7, prefetch: true)
    #expect(await fixture.writes.isEmpty)
    let opened = try await client.article(id: 7)
    #expect(opened.content == "<p>Text</p>")
    try await client.feedback(id: 7, more: false)
    let writes = await fixture.writes
    #expect(writes.map { $0.url!.path } == ["/api/v1/items/7/page", "/api/v1/today/feedback/7"])
    #expect(try JSONDecoder().decode([String: Bool].self, from: writes[1].httpBody!) == ["more": false])
}

@Test func pendingStateSurvivesRestartAndFlushesInOrder() async throws {
    let fixture = Fixture()
    let client = try ReadClient(baseURL: host, token: "fixture") { try await fixture.handle($0) }
    let url = cacheURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = try ReadLibrary(client: client, fileURL: url)
    _ = try await store.refresh()
    await #expect(throws: ReadError.invalidDeferral) { try await store.change(.later(7, "unparseable")) }
    #expect(await store.pendingCount == 0)
    _ = try await store.article(id: 7, prefetch: true)
    await fixture.disconnect(true)
    try await store.change(.read(7, true))
    try await store.change(.later(7, "someday"))
    try await store.change(.keep(7))
    await #expect(throws: URLError.self) { try await store.flush() }
    let restored = try ReadLibrary(client: client, fileURL: url)
    #expect(await restored.pendingCount == 3)
    let view = await restored.cached()
    #expect(view.five.first?.read == false)
    #expect(view.articles.first?.isLater == true)
    #expect(view.sources.first?.unread == 0)
    #expect(view.memory.first?.kept == -7)
    #expect(try await restored.memoryArticle(id: -7).content == "<p>Text</p>")
    #expect(try !String(contentsOf: url, encoding: .utf8).contains("fixture"))
    await fixture.disconnect(false)
    async let a = restored.flush()
    async let b = restored.flush()
    let (fresh, _) = try await (a, b)
    #expect(fresh.memory.first?.kept == 21)
    #expect(await restored.pendingCount == 0)
    try await restored.change(.forget(7))
    let final = try await restored.flush()
    #expect(final.memory.map(\.id) == [-9])
    #expect(final.five.first?.kept == nil)
    let writes = await fixture.writes
    #expect(writes.map { $0.httpMethod } == ["PATCH", "PATCH", "POST", "DELETE"])
    #expect(writes.last?.url?.path == "/api/v1/memory/21")
    let later = try #require(JSONSerialization.jsonObject(with: writes[1].httpBody!) as? [String: Any])
    #expect(later["read"] as? Bool == false)
    #expect(later["later"] as? String == "someday")
    let other = try ReadClient(baseURL: URL(string: "https://other.test")!, token: "fixture")
    #expect(throws: ReadError.wrongCache) { try ReadLibrary(client: other, fileURL: url) }
    try await restored.invalidate()
    #expect(!FileManager.default.fileExists(atPath: url.path))
}

@Test func malformedListsDoNotReplaceAnExpectedCollectionWithEmpty() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { reply($0, "{}") }
    await #expect(throws: ReadError.invalidResponse) { try await client.snapshot() }
}

@Test func annotationsUseMemoryIDAndStaySeparateFromTasks() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        switch (req.httpMethod, req.url?.path) {
        case ("GET", "/api/v1/memory/17"):
            return reply(req, #"{"kept":{"marks":[{"id":91,"quote":"Tage","note":"Lesen"}]}}"#)
        case ("POST", "/api/v1/memory/17/marks"):
            let data = try #require(req.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(fields["quote"] as? String == "Tage")
            #expect(fields["note"] as? String == "Lesen")
            #expect(fields["at"] as? Int == 0)
            return reply(req, "{}", status: 201)
        default: throw ReadError.invalidResponse
        }
    }
    try await client.highlight(memoryID: 17, quote: "Tage", note: "Lesen")
    let marks = try await client.highlights(memoryID: 17)
    #expect(marks == [Annotation(id: 91, quote: "Tage", note: "Lesen")])
}

@Test func explicitSendAndSummaryUseFeedItemID() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture", preferredLanguage: "de-AT") { req in
        switch req.url?.path {
        case "/api/v1/items/7/opentodo":
            if req.httpMethod == "GET" { return reply(req, #"{"sent":false,"linked":true}"#) }
            #expect(req.httpMethod == "POST")
            return reply(req, #"{"sent":true,"linked":true}"#)
        case "/api/v1/items/7/summary":
            #expect(req.httpMethod == "POST")
            let body = try JSONDecoder().decode([String: String].self, from: #require(req.httpBody))
            #expect(body == ["lang": "de"])
            return reply(req, #"{"summary":"Fünf Zeilen."}"#)
        default: throw ReadError.invalidResponse
        }
    }
    try await client.sendToOpenTodo(id: 7)
    let summary = try await client.summary(id: 7)
    #expect(summary == "Fünf Zeilen.")
}

@Test func previewAndWatcherQueriesDoNotSubscribeOrMarkSeen() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        let url = try #require(req.url)
        switch (req.httpMethod, url.path) {
        case ("POST", "/api/v1/sources/preview"):
            let body = try JSONDecoder().decode([String: String].self, from: #require(req.httpBody))
            #expect(body["url"] == "https://example.test")
            return reply(req, #"{"preview":{"url":"https://example.test/feed","title":"Studio","following":true}}"#)
        case ("GET", "/api/v1/watchers"):
            return reply(req, #"{"watchers":[{"id":"w+2","name":"Design","words":"Studio","new":1}]}"#)
        case ("GET", "/api/v1/items"):
            #expect(url.absoluteString.contains("watcher=w%2B2"))
            if url.absoluteString.contains("before=") { return reply(req, #"{"items":[]}"#) }
            return reply(req, #"{"items":[\#(sample)],"next":"older"}"#)
        default: throw ReadError.invalidResponse
        }
    }
    let preview = try await client.previewSource(url: "https://example.test")
    #expect(preview.following)
    #expect(preview.url == "https://example.test/feed")
    let watchers = try await client.watchers()
    let watcher = try #require(watchers.first)
    #expect(watcher.new == 1)
    let rows = try await client.matches(for: watcher)
    #expect(rows.map(\.id) == [7])
}

@Test func similarResultsCanBeSavedOutsideTheCachedFeed() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        #expect(req.httpMethod == "GET")
        #expect(req.url?.path == "/api/v1/items/3/similar")
        return reply(req, #"{"items":[\#(sample)]}"#)
    }
    let results = try await client.similar(id: 3)
    let item = try #require(results.first)
    let url = cacheURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let library = try ReadLibrary(client: client, fileURL: url)
    try await library.change(.keep(item.id), article: item)
    let restored = try ReadLibrary(client: client, fileURL: url)
    #expect(await restored.cached().memory.first?.id == 7)
    await #expect(throws: ReadError.articleMissing) { try await library.change(.read(8, true), article: item) }
}

@Test func memoryKeywordSearchWorksForDetachedCopies() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        #expect(req.httpMethod == "GET")
        #expect(req.url?.path == "/api/v1/memory")
        #expect(req.url?.query == "q=Sternwind")
        return reply(req, #"{"kept":[{"id":91,"url":"","source":"Orbit","title":"Stern","published":"2026-12-22T00:00:00Z"}]}"#)
    }
    let results = try await client.searchMemory(" Sternwind ")
    #expect(results.first?.kept == 91)
    #expect(results.first?.id == -91)
    #expect(try await client.searchMemory("  ").isEmpty)
}

@Test func acceptsOnlyBareHTTPSOrigins() throws {
    let origin = try ReadClient.serverURL("  https://read.example.test:8443/  ")
    #expect(origin.host == "read.example.test")
    #expect(origin.port == 8443)
    for address in ["", "http://read.example.test", "https://", "https://user:pass@read.example.test",
                    "https://read.example.test/api", "https://read.example.test?key=value",
                    "https://read.example.test#fragment", "https://read.example.test:65536",
                    "https://read.example.test/%2F", "https://invalid host.test"] {
        #expect(throws: ReadError.invalidServer) { try ReadClient.serverURL(address) }
    }
}

@Test func preferredLanguageIsConsistentAcrossReadRequests() async throws {
    for (preference, expected) in [("it-IT", "it"), ("fr-CA", "fr"), (nil, nil)] {
        let client = try ReadClient(baseURL: host, token: "fixture", preferredLanguage: preference) { request in
            let url = try #require(request.url)
            if url.path.hasSuffix("/summary") {
                let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
                #expect(body["lang"] == expected)
                return reply(request, #"{"summary":"OK"}"#)
            }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            #expect(query?.first { $0.name == "lang" }?.value == expected)
            return reply(request, #"{"picks":[]}"#)
        }
        _ = try await client.five()
        try await client.feedback(id: 1, more: true)
        _ = try await client.summary(id: 1)
    }
}

@Test func serverTimestampsWorkWithAndWithoutFractions() async throws {
    for suffix in ["Z", ".123Z", ".123456789Z", ".125+00:00"] {
        let stamp = "2099-02-01T10:00:00" + suffix
        let client = try ReadClient(baseURL: host, token: "fixture") { req in
            reply(req, #"{"picks":[],"pickedAt":"\#(stamp)"}"#)
        }
        let choice = try await client.five()
        let date = try #require(choice.chosenAt)
        var article = try client.decode(Article.self, Data(sample.utf8))
        article.later = stamp
        #expect(article.isLater)
        #expect(article.returns == date)
        article.later = "broken"
        #expect(!article.isLater)
        #expect(article.returns == nil)
    }
}

@Test func unsafeIDsNeverReachTransport() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { _ in
        Issue.record("Unexpected request with an invalid identifier")
        throw ReadError.invalidResponse
    }
    for id in ["", ".", "..", "a/b", "a%2fb", "a?b", "a#b", "a\\b", "a\nb"] {
        let watcher = Watcher(id: id, name: "Fixture", words: "example", new: 0)
        await #expect(throws: ReadError.invalidResponse) { try await client.markSeen(watcher) }
        await #expect(throws: ReadError.invalidResponse) { try await client.change(watcher, name: "Name", words: "word") }
        await #expect(throws: ReadError.invalidResponse) { try await client.remove(watcher) }
        await #expect(throws: ReadError.invalidResponse) { try await client.changeSource(id: id, name: "Name", folder: "") }
        await #expect(throws: ReadError.invalidResponse) { try await client.fetchSource(id: id) }
        await #expect(throws: ReadError.invalidResponse) { try await client.removeSource(id: id) }
    }
}

@Test func validPathIdentifiersRemainIntact() async throws {
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        #expect(["/api/v1/watchers/w+2/seen", "/api/v1/sources/feed-3_A.b/refresh"].contains(req.url?.path))
        return reply(req, "", status: 204)
    }
    try await client.markSeen(Watcher(id: "w+2", name: "Fixture", words: "example", new: 0))
    try await client.fetchSource(id: "feed-3_A.b")
}
