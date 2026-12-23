import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ReadCore

@Test func annotationOffsetsAndMutationsUseTheCorrectRecord() async throws {
    let host = URL(string: "https://read.example.test")!
    let client = try ReadClient(baseURL: host, token: "fixture") { request in
        let url = try #require(request.url)
        let reply: String
        switch (request.httpMethod, url.path) {
        case ("POST", "/api/v1/memory/21/marks"):
            let data = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(fields["at"] as? Int == 8)
            #expect(fields["quote"] as? String == "Hügel")
            #expect(fields["note"] as? String == "Notiz")
            reply = #"{"mark":{"id":109,"at":9,"quote":"Hügel","note":"Notiz","keptId":21}}"#
        case ("PATCH", "/api/v1/marks/109"):
            let data = try #require(request.httpBody)
            #expect(try JSONDecoder().decode([String: String].self, from: data) == ["note": "Überarbeitet"])
            reply = ""
        case ("DELETE", "/api/v1/marks/109"):
            #expect(request.httpBody == nil)
            reply = ""
        default: throw ReadError.invalidResponse
        }
        let response = HTTPURLResponse(url: url, statusCode: reply.isEmpty ? 204 : 201, httpVersion: nil, headerFields: nil)!
        return (Data(reply.utf8), response)
    }
    let created = try await client.highlight(memoryID: 21, quote: "Hügel", note: "Notiz", at: 8)
    let mark = try #require(created)
    #expect(mark.at == 9)
    try await client.changeHighlight(id: mark.id, note: "Überarbeitet")
    try await client.removeHighlight(id: mark.id)
    await #expect(throws: ReadError.articleMissing) { try await client.removeHighlight(id: -109) }
    await #expect(throws: ReadError.articleMissing) { try await client.changeHighlight(id: 0, note: "") }
    await #expect(throws: ReadError.articleMissing) { try await client.highlight(memoryID: -21, quote: "Hügel", note: "") }
}
