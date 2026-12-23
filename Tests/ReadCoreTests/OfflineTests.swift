import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ReadCore

private let host = URL(string: "https://offline.example.test")!
private let item = """
{"id":7,"sourceId":"s","source":"Studio","title":"A title","url":"https://example.test/7",
"published":"2026-01-01T10:00:00Z","read":false,"summary":"Intro"}
"""

private func reply(_ request: URLRequest, _ json: String) -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
}

private func cacheURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("read.json")
}

@Test func editsDuringRefreshRetainTheirArticleForReplay() async throws {
    let url = cacheURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let initial = try ReadClient(baseURL: host, token: "fixture") { request in
        switch request.url?.lastPathComponent {
        case "items": return reply(request, #"{"items":[\#(item)]}"#)
        case "today": return reply(request, #"{"picks":[]}"#)
        case "sources": return reply(request, #"{"sources":[]}"#)
        case "memory": return reply(request, #"{"kept":[]}"#)
        default: throw ReadError.invalidResponse
        }
    }
    _ = try await ReadLibrary(client: initial, fileURL: url).refresh()

    // An old article no longer appears in the server's timeline. Edit it locally during the fetch.
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let client = try ReadClient(baseURL: host, token: "fixture") { request in
        switch (request.httpMethod, request.url?.lastPathComponent) {
        case ("GET", "items"): return reply(request, #"{"items":[]}"#)
        case ("GET", "today"): return reply(request, #"{"picks":[]}"#)
        case ("GET", "sources"):
            started.continuation.yield()
            for await _ in resume.stream { break }
            return reply(request, #"{"sources":[]}"#)
        case ("GET", "memory"): return reply(request, #"{"kept":[]}"#)
        case ("POST", "memory"): return reply(request, #"{"kept":{"id":21}}"#)
        default: throw ReadError.invalidResponse
        }
    }
    let store = try ReadLibrary(client: client, fileURL: url)
    async let refresh = store.refresh()
    for await _ in started.stream { break }
    defer { resume.continuation.finish() }
    try await store.change(.keep(7))
    resume.continuation.finish()
    let refreshed = try await refresh
    #expect(refreshed.memory.first?.kept == -7)
    let restored = try ReadLibrary(client: client, fileURL: url)
    #expect(await restored.cached().memory.first?.kept == -7)
    let replayed = try await restored.flush()
    #expect(replayed.memory.first?.kept == 21)
    #expect(await restored.pendingCount == 0)
}

@Test func oversizedArticleDoesNotEvictPreviouslyCachedText() async throws {
    let url = cacheURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let client = try ReadClient(baseURL: host, token: "fixture") { request in
        let id = try #require(request.url?.lastPathComponent)
        let article = item.replacingOccurrences(of: #""id":7"#, with: #""id":\#(id)"#)
        let text = id == "7" ? "Offline text" : String(repeating: "A", count: 8 * 1024 * 1024 + 1)
        return reply(request, #"{"item":\#(article.dropLast()),"content":"\#(text)"}}"#)
    }
    let store = try ReadLibrary(client: client, fileURL: url)
    _ = try await store.article(id: 7)
    _ = try await store.article(id: 8)
    let offline = try ReadClient(baseURL: host, token: "fixture") { _ in throw URLError(.notConnectedToInternet) }
    let restored = try ReadLibrary(client: offline, fileURL: url)
    #expect(try await restored.article(id: 7).content == "Offline text")
    await #expect(throws: URLError.self) { try await restored.article(id: 8) }
}

@Test func prefetchCannotReplaceFullPageWithFeedExcerpt() async throws {
    let url = cacheURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let client = try ReadClient(baseURL: host, token: "fixture") { request in
        let full = request.url?.lastPathComponent == "page"
        let body = full ? #""content":"Full page""# : #""content":"Excerpt","page":"wanted""#
        return reply(request, #"{"item":\#(item.dropLast()),\#(body)}}"#)
    }
    let store = try ReadLibrary(client: client, fileURL: url)
    #expect(try await store.article(id: 7).content == "Full page")
    _ = try await store.article(id: 7, prefetch: true)
    let offline = try ReadClient(baseURL: host, token: "fixture") { _ in throw URLError(.notConnectedToInternet) }
    let restored = try ReadLibrary(client: offline, fileURL: url)
    #expect(try await restored.article(id: 7).content == "Full page")
}
