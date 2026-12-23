import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ReadCore

struct TaskLinkTests {
    private func client(_ json: String, path: String = "opentodo", status: Int = 200) throws -> ReadClient {
        try ReadClient(baseURL: URL(string: "https://read.example.test")!, token: "fixture") { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.path == "/api/v1/" + path)
            #expect(request.httpBody == nil)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), response)
        }
    }

    @Test func existingTaskIsDetectedWithoutSending() async throws {
        let reader = try client(#"{"sent":true,"linked":true,"closed":"opentodo"}"#, path: "items/8/opentodo")
        let status = try await reader.taskStatus(id: 8)
        #expect(status.sent && status.linked)
        await #expect(throws: ReadError.articleMissing) { try await reader.taskStatus(id: -8) }
        let unlinked = try client(#"{"sent":false,"linked":false}"#, path: "items/8/opentodo")
        let unavailable = try await unlinked.taskStatus(id: 8)
        #expect(!unavailable.sent && !unavailable.linked)
    }
}

@Test func explicitSendStillChecksForExistingAndMissingLinks() async throws {
    let host = URL(string: "https://read.example.test")!
    for sent in [true, false] {
        let client = try ReadClient(baseURL: host, token: "fixture") { req in
            #expect(req.httpMethod == "GET")
            #expect(req.url?.path == "/api/v1/items/8/opentodo")
            let data = try JSONEncoder().encode(["linked": sent, "sent": sent])
            return (data, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let expected = sent ? TaskLinkError.alreadySent : TaskLinkError.notLinked
        await #expect(throws: expected) { try await client.sendToOpenTodo(id: 8) }
    }
}

@Test func laterAndReadSyncWithoutInspectingOrChangingTaskSettings() async throws {
    let host = URL(string: "https://read.example.test")!
    let client = try ReadClient(baseURL: host, token: "fixture") { req in
        let url = try #require(req.url)
        let data: String
        switch (req.httpMethod, url.path) {
        case ("GET", "/api/v1/items"):
            data = #"{"items":[{"id":7,"sourceId":"s","source":"Studio","title":"Test","url":"","published":"2026-12-23T09:00:00Z","read":false,"summary":""}]}"#
        case ("GET", "/api/v1/today"): data = #"{"picks":[]}"#
        case ("GET", "/api/v1/sources"): data = #"{"sources":[]}"#
        case ("GET", "/api/v1/memory"): data = #"{"kept":[]}"#
        case ("PATCH", "/api/v1/items/7"): data = ""
        default:
            Issue.record("Unexpected request to \(url.path)")
            throw ReadError.invalidResponse
        }
        return (Data(data.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let library = try ReadLibrary(client: client, fileURL: file)
    _ = try await library.refresh()
    try await library.change(.later(7, "someday"))
    #expect(try await library.flush().selection(.later).map(\.id) == [7])
    try await library.change(.read(7, true))
    #expect(try await library.flush().selection(.later).isEmpty)
    #expect(await library.pendingCount == 0)
}
