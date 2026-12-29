import Foundation
import Testing
@testable import BoardGameApp

/// The roster link (`saved_player_id`) has to survive server -> app -> server,
/// otherwise editing a record duplicates a renamed roster player.
@Suite("Saved player link")
@MainActor
struct SavedPlayerLinkTests {
    private let linkID = UUID(uuidString: "0B6E1E0C-6A0B-4C39-9F5E-2F6A3C1D7E11")!

    private func client() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecordStubProtocol.self]
        return APIClient(session: URLSession(configuration: config), tokenProvider: { nil })
    }

    private func editModel(_ record: GameRecord) throws -> CreateRecordViewModel {
        let catan = try #require(GameCatalog.find(slug: "catan"))
        return CreateRecordViewModel(game: catan, editing: record)
    }

    @Test("APIClient decodes saved_player_id, and tolerates its absence")
    func decodesLink() async throws {
        let record = try await client().getRecord(id: UUID())
        #expect(record.players[0].savedPlayerID == linkID)
        #expect(record.players[1].savedPlayerID == nil)
        #expect(record.players[0].endState["dev_card_vp"] == .integer(1))
    }

    @Test("Saving an edit sends the link back as saved_player_id")
    func editSendsLink() async throws {
        let api = client()
        let record = try await api.getRecord(id: UUID())
        let draft = try editModel(record).buildDraft()
        // The stub fails the PUT unless the body has the literal wire key.
        let updated = try await api.updateRecord(id: record.id, body: draft)
        #expect(updated.id == record.id)
    }

    @Test("Link round-trips through the disk snapshot's plain coders")
    func snapshotRoundTrip() async throws {
        let record = try await client().getRecord(id: UUID())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(GameRecord.self, from: encoder.encode(record))
        #expect(restored == record)
        #expect(restored.players[0].savedPlayerID == linkID)
    }

    @Test("Players in snapshots from older app versions still load")
    func oldSnapshotLoads() throws {
        let json = """
        [{"name":"Alex","endState":{"settlements":3},"savedPlayerID":"\(linkID.uuidString)"},
         {"name":"Bea","endState":{}}]
        """
        let players = try JSONDecoder().decode([RecordPlayer].self, from: Data(json.utf8))
        #expect(players.map(\.name) == ["Alex", "Bea"])
        #expect(players[0].endState["settlements"] == .integer(3))
    }

    @Test("Editing marks linked players as already picked")
    func editingMarksPicked() async throws {
        let model = try editModel(await client().getRecord(id: UUID()))
        #expect(model.pickedSavedPlayerIDs == [linkID])
    }

    @Test("Typing a different name drops the link; restoring it brings it back")
    func retypedNameDropsLink() async throws {
        let model = try editModel(await client().getRecord(id: UUID()))
        model.players[0].name = "Someone Else"
        #expect(model.buildDraft().players[0].savedPlayerID == nil)
        #expect(model.pickedSavedPlayerIDs.isEmpty)
        model.players[0].name = "alex "
        #expect(model.buildDraft().players[0].savedPlayerID == linkID)
    }
}

/// Stateless stand-in for the records API: every request answers with the same
/// record, except a PUT whose first player lacks `saved_player_id` gets a 400.
private final class RecordStubProtocol: URLProtocol, @unchecked Sendable {
    private static let linkID = "0B6E1E0C-6A0B-4C39-9F5E-2F6A3C1D7E11"

    private static let recordJSON = """
    {"id":"5C7F0E57-6A53-4B7F-8E53-0E1B0A1C2D3E","game":"catan","year_published":1995,
     "variants":[],"date":"2026-04-19","player_count":2,"winners":[0],"notes":null,
     "created_at":"2026-04-19T12:00:00Z",
     "players":[
       {"name":"Alex","email":null,"identity":"red","team":null,"eliminated":null,
        "end_state":{"settlements":3,"dev_card_vp":1},"saved_player_id":"\(linkID)"},
       {"name":"Bea","email":null,"identity":"blue","team":null,"eliminated":null,
        "end_state":{"settlements":2},"saved_player_id":null}
     ]}
    """

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let ok = request.httpMethod != "PUT" || Self.sentLink(in: request) == Self.linkID
        let response = HTTPURLResponse(
            url: request.url!, statusCode: ok ? 200 : 400, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"],
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((ok ? Self.recordJSON : "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func sentLink(in request: URLRequest) -> String? {
        guard let body = try? JSONSerialization.jsonObject(with: bodyData(of: request)) as? [String: Any],
              let players = body["players"] as? [[String: Any]]
        else { return nil }
        return players.first?["saved_player_id"] as? String
    }

    /// URLSession hands request bodies to URLProtocol as a stream.
    private static func bodyData(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[0..<count])
        }
    }
}
