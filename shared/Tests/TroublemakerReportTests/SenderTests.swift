import Foundation
import Testing
@testable import TroublemakerReport

final class StubServer: URLProtocol, @unchecked Sendable {
    enum Reply {
        case http(Int, String)
        case offline
    }

    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var seen: [String] = []

    static func sender(_ replies: [Reply]) -> Sender {
        self.replies = replies
        seen = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return Sender(base: URL(string: "https://stub.example:8472")!, token: "t", session: URLSession(configuration: configuration))
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.seen.append("\(request.httpMethod!) \(request.url!.path()) \(request.value(forHTTPHeaderField: "Authorization") ?? "")")
        let reply = Self.replies.count > 1 ? Self.replies.removeFirst() : Self.replies[0]
        switch reply {
        case .offline:
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .http(let code, let body):
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@Suite(.serialized) struct SenderTests {
    static let id = UUID(uuidString: "6F1B0C1E-6B0B-4B53-9C55-0B7E0C3C2F11")!
    let post = "POST /v1/reports Bearer t"
    let get = "GET /v1/reports/6F1B0C1E-6B0B-4B53-9C55-0B7E0C3C2F11 Bearer t"

    func report(image: Data = Data("PNG".utf8)) -> Report {
        Report(id: Self.id, source: "mac", text: "", device: .init(os: "macOS"), image: image)
    }

    @Test func firstAttemptOnlyPosts() async throws {
        let sender = StubServer.sender([.http(202, "{}")])
        try await sender.deliver(report(), recheck: false)
        #expect(StubServer.seen == [post])
    }

    @Test func recheckStopsWhenServerHasReport() async throws {
        let sender = StubServer.sender([.http(200, #"{"state":"running"}"#)])
        try await sender.deliver(report(), recheck: true)
        #expect(StubServer.seen == [get])
    }

    @Test func recheckPostsWhenServerHasNoReport() async throws {
        let sender = StubServer.sender([.http(404, "not found"), .http(202, "{}")])
        try await sender.deliver(report(), recheck: true)
        #expect(StubServer.seen == [get, post])
    }

    @Test func recheckRefusalStaysUnclear() async {
        let sender = StubServer.sender([.http(401, "unauthorized")])
        await #expect(throws: Sender.Failure.unclear("401 unauthorized")) { try await sender.deliver(report(), recheck: true) }
        #expect(StubServer.seen == [get])
    }

    @Test func clientErrorIsRejection() async {
        let sender = StubServer.sender([.http(413, "too large\n")])
        await #expect(throws: Sender.Failure.rejected(code: 413, text: "too large")) { try await sender.deliver(report(), recheck: false) }
    }

    @Test func serverErrorIsUnclear() async {
        let sender = StubServer.sender([.http(502, "bad gateway")])
        await #expect(throws: Sender.Failure.unclear("502 bad gateway")) { try await sender.deliver(report(), recheck: false) }
    }

    @Test func lostConnectionIsUnclear() async {
        let sender = StubServer.sender([.offline])
        await #expect { try await sender.deliver(report(), recheck: false) } throws: { error in
            guard case Sender.Failure.unclear = error else { return false }
            return true
        }
    }

    @Test func largeBodyIsNotSent() async {
        let sender = StubServer.sender([.http(202, "{}")])
        await #expect { try await sender.deliver(report(image: Data(count: Sender.bodyLimit)), recheck: false) } throws: { error in
            guard case Sender.Failure.tooLarge(let size, _) = error else { return false }
            return size > Sender.bodyLimit
        }
        #expect(StubServer.seen.isEmpty)
    }

    @Test func pollingEndsOnDone() async {
        let sender = StubServer.sender([.http(200, #"{"state":"received"}"#), .offline, .http(502, ""), .http(200, #"{"state":"done","issue_url":"https://t.example/1"}"#)])
        let outcome = await sender.outcome(of: Self.id, every: .milliseconds(1))
        #expect(outcome == .created(URL(string: "https://t.example/1")!))
        #expect(StubServer.seen.count == 4)
    }

    @Test(arguments: [(200, #"{"state":"failed","error":"нет проекта"}"#, "нет проекта"), (401, "unauthorized", "401 unauthorized"), (404, "not found", "404 not found")])
    func pollingEndsOnFailure(code: Int, body: String, text: String) async {
        let sender = StubServer.sender([.http(code, body)])
        #expect(await sender.outcome(of: Self.id, every: .milliseconds(1)) == .failed(text))
        #expect(StubServer.seen.count == 1)
    }

    @Test func defaultSessionKeepsNothingOnDisk() {
        let first = Sender(base: URL(string: "https://stub.example:8472")!, token: "t")
        let second = Sender(base: URL(string: "https://stub.example:8472")!, token: "t")
        #expect((first.session.configuration.urlCache?.diskCapacity ?? 0) == 0)
        #expect(first.session === second.session)
    }

    @Test func pollingEndsAtLimit() async {
        let sender = StubServer.sender([.http(200, #"{"state":"running"}"#)])
        #expect(await sender.outcome(of: Self.id, every: .milliseconds(5), limit: .milliseconds(50)) == .unknown)
    }
}
