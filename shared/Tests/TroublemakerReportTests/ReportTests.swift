import Foundation
import Testing
@testable import TroublemakerReport

struct ReportTests {
    let id = UUID(uuidString: "6F1B0C1E-6B0B-4B53-9C55-0B7E0C3C2F11")!

    func report(app: Report.App? = nil, files: [Report.File] = []) -> Report {
        Report(
            id: id, source: "mac", sentAt: Date(timeIntervalSince1970: 0), text: "кнопка", app: app,
            device: .init(os: "macOS 27.3.1", host: "mbp"), image: Data("PNG".utf8), files: files)
    }

    @Test func metaOmitsMissingFields() throws {
        let json = String(decoding: try report().meta(), as: UTF8.self)
        #expect(json == #"{"device":{"host":"mbp","os":"macOS 27.3.1"},"id":"6F1B0C1E-6B0B-4B53-9C55-0B7E0C3C2F11","sent_at":"1970-01-01T00:00:00Z","source":"mac","text":"кнопка","v":1}"#)
    }

    @Test func metaUsesContractNames() throws {
        let app = Report.App(bundleID: "com.apple.Safari", name: "Safari", version: "27.0", windowTitle: "Заказы", url: "https://stand.example/orders")
        let json = String(decoding: try report(app: app).meta(), as: UTF8.self)
        #expect(json.contains(#""app":{"bundle_id":"com.apple.Safari","name":"Safari","url":"https://stand.example/orders","version":"27.0","window_title":"Заказы"}"#))
    }

    @Test func bodyKeepsPartOrder() throws {
        let report = report(files: [.init(name: "a \"b\".log", data: Data("one".utf8)), .init(name: "a.log", data: Data("two".utf8))])
        let meta = String(decoding: try report.meta(), as: UTF8.self)
        let expected = [
            "--B", "Content-Disposition: form-data; name=\"meta\"", "Content-Type: application/json", "", meta,
            "--B", "Content-Disposition: form-data; name=\"image\"; filename=\"image.png\"", "Content-Type: image/png", "", "PNG",
            "--B", "Content-Disposition: form-data; name=\"file\"; filename=\"a \\\"b\\\".log\"", "Content-Type: application/octet-stream", "", "one",
            "--B", "Content-Disposition: form-data; name=\"file\"; filename=\"a.log\"", "Content-Type: application/octet-stream", "", "two",
            "--B--", "",
        ].joined(separator: "\r\n")
        #expect(String(decoding: try report.body(boundary: "B"), as: UTF8.self) == expected)
    }
}
