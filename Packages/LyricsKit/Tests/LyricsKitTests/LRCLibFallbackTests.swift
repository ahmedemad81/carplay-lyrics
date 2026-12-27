import Foundation
import Testing
@testable import LyricsKit

/// Serves canned LRCLIB answers keyed by whether the request carries an album.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct LRCLibFallbackTests {
    let track = SpotifyTrack(id: "t", name: "Amber on the Dashboard", artists: ["The Lyricar House Band"], album: "Demo Tape", artworkURL: nil, durationMs: 241_000)

    func client() -> LRCLibClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return LRCLibClient(session: URLSession(configuration: configuration))
    }

    @Test func albumLookup503FallsBackToLookupWithoutAlbum() async throws {
        StubProtocol.handler = { request in
            let query = request.url?.query ?? ""
            if query.contains("album_name") { return (503, Data()) }
            if request.url?.path == "/api/get" {
                return (200, Data(#"{"duration":241,"instrumental":false,"syncedLyrics":"[00:37.68] Headlights paint the overpass"}"#.utf8))
            }
            return (404, Data())
        }
        let document = try #require(try await client().lyrics(for: track))
        #expect(document.syncType == .lineSynced)
        #expect(document.lines.first?.text == "Headlights paint the overpass")
    }

    @Test func everyAttemptFailingThrowsSoTheMissIsNotCached() async {
        StubProtocol.handler = { _ in (503, Data()) }
        await #expect(throws: SpotifyError.self) { try await client().lyrics(for: track) }
    }

    @Test func definitiveMissReturnsNil() async throws {
        StubProtocol.handler = { request in request.url?.path == "/api/search" ? (200, Data("[]".utf8)) : (404, Data()) }
        #expect(try await client().lyrics(for: track) == nil)
    }

    // MARK: Arabic songs

    private let arabicLine = "[00:01.00] أنا في الطريق"
    private let romanizedLine = "[00:01.00] ana wenta ya habibi mesh 3aref leh 7abeit el tare2"

    private func json(_ records: [[String: Any]]) -> Data {
        (try? JSONSerialization.data(withJSONObject: records)) ?? Data()
    }

    private func query(_ request: URLRequest, _ name: String) -> String? {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == name }?.value
    }

    private func arabicTrack(name: String, artist: String) -> SpotifyTrack {
        SpotifyTrack(id: "a", name: name, artists: [artist], album: "", artworkURL: nil, durationMs: 200_000)
    }

    @Test func titleSearchAcceptsTheArtistInAnotherSpelling() async throws {
        StubProtocol.handler = { request in
            guard query(request, "q") == "Tamally Maak" else { return request.url?.path == "/api/get" ? (404, Data()) : (200, Data("[]".utf8)) }
            return (200, json([
                ["trackName": "Tamally Maak", "artistName": "Another Singer", "duration": 200, "syncedLyrics": "[00:01.00] wrong"],
                ["trackName": "Tamally Maak", "artistName": "عمرو دياب", "duration": 201, "syncedLyrics": arabicLine],
            ]))
        }
        let document = try #require(try await client().lyrics(for: arabicTrack(name: "Tamally Maak", artist: "Amr Diab")))
        #expect(document.lines.first?.text == "أنا في الطريق")
    }

    @Test func arabicScriptReplacesRomanizedLyrics() async throws {
        StubProtocol.handler = { request in
            if request.url?.path == "/api/get" {
                return (200, (try? JSONSerialization.data(withJSONObject: ["duration": 200, "syncedLyrics": romanizedLine])) ?? Data())
            }
            return (200, json([["trackName": "Song", "artistName": "Amr Diab", "duration": 202, "syncedLyrics": arabicLine]]))
        }
        let document = try #require(try await client().lyrics(for: arabicTrack(name: "Song", artist: "Amr Diab")))
        #expect(document.lines.first?.text == "أنا في الطريق")
    }

    @Test func romanizedLyricsAreKeptWhenNothingElseExists() async throws {
        StubProtocol.handler = { request in
            if request.url?.path == "/api/get" {
                return (200, (try? JSONSerialization.data(withJSONObject: ["duration": 200, "syncedLyrics": romanizedLine])) ?? Data())
            }
            return (200, Data("[]".utf8))
        }
        let document = try #require(try await client().lyrics(for: arabicTrack(name: "Song", artist: "Amr Diab")))
        #expect(document.syncType == .lineSynced)
    }

    @Test func timedLyricsFromSearchReplaceUntimedOnes() async throws {
        StubProtocol.handler = { request in
            if request.url?.path == "/api/get" { return (200, Data(#"{"duration":241,"plainLyrics":"plain"}"#.utf8)) }
            return (200, Data(#"[{"duration":242,"syncedLyrics":"[00:01.00] timed"}]"#.utf8))
        }
        let document = try #require(try await client().lyrics(for: track))
        #expect(document.lines.first?.text == "timed")
    }

    @Test func failedSearchIsNotAMiss() async {
        StubProtocol.handler = { request in request.url?.path == "/api/get" ? (404, Data()) : (503, Data()) }
        await #expect(throws: SpotifyError.self) { try await client().lyrics(for: track) }
    }

    @Test func instrumentalNeverHidesTimedLyrics() {
        let records = [
            LRCLibRecord(duration: 200, instrumental: true, plainLyrics: nil, syncedLyrics: nil),
            LRCLibRecord(duration: 202, instrumental: false, plainLyrics: nil, syncedLyrics: romanizedLine),
        ]
        #expect(LRCLibClient.bestMatch(records, durationMs: 200_000, isArabic: true)?.syncedLyrics == romanizedLine)
    }

    @Test func plainAlefIsTriedToo() {
        #expect(LRCLibClient.titleSpellings("أغلى") == ["أغلى", "اغلى"])
        #expect(LRCLibClient.titleSpellings("Song") == ["Song"])
    }
}
