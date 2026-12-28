import Foundation

public struct Sender: Sendable {
    public enum Failure: Error, Equatable {
        case tooLarge(size: Int, limit: Int)
        case rejected(code: Int, text: String)
        case unclear(String)
    }

    public enum Outcome: Equatable, Sendable {
        case created(URL)
        case failed(String)
        case unknown
    }

    struct State: Decodable {
        let state: String
        let issue_url: String?
        let error: String?
    }

    public static let bodyLimit = 20 << 20

    private static let ephemeral = URLSession(configuration: .ephemeral)

    let base: URL
    let token: String
    let session: URLSession

    public init(base: URL, token: String, session: URLSession? = nil) {
        self.base = base
        self.token = token
        self.session = session ?? Self.ephemeral
    }

    public func deliver(_ report: Report, recheck: Bool) async throws {
        if recheck, try await accepted(report.id) { return }
        let boundary = "tm-\(UUID().uuidString)"
        let body = try report.body(boundary: boundary)
        if body.count > Self.bodyLimit { throw Failure.tooLarge(size: body.count, limit: Self.bodyLimit) }
        var request = request(base.appending(path: "v1/reports"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (code, data) = try await load(request)
        if code == 202 { return }
        let text = Self.text(data)
        if (400..<500).contains(code) { throw Failure.rejected(code: code, text: text) }
        throw Failure.unclear("\(code) \(text)")
    }

    public func outcome(of id: UUID, every interval: Duration = .seconds(3), limit: Duration = .seconds(600)) async -> Outcome {
        let deadline = ContinuousClock.now + limit
        while ContinuousClock.now < deadline {
            if let (code, data) = try? await load(status(id)) {
                if code == 401 || code == 404 { return .failed("\(code) \(Self.text(data))") }
                if code == 200, let state = try? JSONDecoder().decode(State.self, from: data) {
                    if state.state == "failed" { return .failed(state.error ?? "") }
                    if state.state == "done" {
                        guard let url = state.issue_url.flatMap(URL.init(string:)) else { return .failed("issue_url: \(state.issue_url ?? "")") }
                        return .created(url)
                    }
                }
            }
            do { try await Task.sleep(for: interval) } catch { return .unknown }
        }
        return .unknown
    }

    func accepted(_ id: UUID) async throws -> Bool {
        let (code, data) = try await load(status(id))
        switch code {
        case 200: return true
        case 404: return false
        default: throw Failure.unclear("\(code) \(Self.text(data))")
        }
    }

    func status(_ id: UUID) -> URLRequest {
        request(base.appending(path: "v1/reports/\(id.uuidString)"))
    }

    func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func load(_ request: URLRequest) async throws -> (Int, Data) {
        do {
            let (data, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            throw Failure.unclear(error.localizedDescription)
        }
    }

    static func text(_ data: Data) -> String {
        String(decoding: data.prefix(500), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
