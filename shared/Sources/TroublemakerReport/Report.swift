import Foundation

public struct Report: Sendable {
    public struct App: Encodable, Equatable, Sendable {
        public var bundleID: String?
        public var name: String?
        public var version: String?
        public var windowTitle: String?
        public var url: String?
        public var screen: String?
        public var context: [String: String]?

        public init(
            bundleID: String? = nil, name: String? = nil, version: String? = nil, windowTitle: String? = nil,
            url: String? = nil, screen: String? = nil, context: [String: String]? = nil
        ) {
            self.bundleID = bundleID
            self.name = name
            self.version = version
            self.windowTitle = windowTitle
            self.url = url
            self.screen = screen
            self.context = context
        }

        enum CodingKeys: String, CodingKey {
            case bundleID = "bundle_id", name, version, windowTitle = "window_title", url, screen, context
        }
    }

    public struct Device: Encodable, Equatable, Sendable {
        public var os: String
        public var host: String?
        public var model: String?

        public init(os: String, host: String? = nil, model: String? = nil) {
            self.os = os
            self.host = host
            self.model = model
        }
    }

    public struct Capture: Encodable, Equatable, Sendable {
        public var scale: Double

        public init(scale: Double) {
            self.scale = scale
        }
    }

    public struct File: Equatable, Sendable {
        public var name: String
        public var data: Data

        public init(name: String, data: Data) {
            self.name = name
            self.data = data
        }
    }

    public var id: UUID
    public var source: String
    public var sentAt: Date
    public var text: String
    public var app: App?
    public var device: Device
    public var capture: Capture?
    public var image: Data
    public var files: [File]

    public init(
        id: UUID, source: String, sentAt: Date = .now, text: String, app: App? = nil, device: Device,
        capture: Capture? = nil, image: Data, files: [File] = []
    ) {
        self.id = id
        self.source = source
        self.sentAt = sentAt
        self.text = text
        self.app = app
        self.device = device
        self.capture = capture
        self.image = image
        self.files = files
    }

    func meta() throws -> Data {
        struct Meta: Encodable {
            let v = 1
            let id: String
            let source: String
            let sent_at: Date
            let text: String
            let app: App?
            let device: Device
            let capture: Capture?
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(
            Meta(id: id.uuidString, source: source, sent_at: sentAt, text: text, app: app, device: device, capture: capture))
    }

    func body(boundary: String) throws -> Data {
        var body = Data()
        func part(_ disposition: String, _ type: String, _ data: Data) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; \(disposition)\r\nContent-Type: \(type)\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        part("name=\"meta\"", "application/json", try meta())
        part("name=\"image\"; filename=\"image.png\"", "image/png", image)
        for file in files {
            part("name=\"file\"; filename=\"\(Self.escaped(file.name))\"", "application/octet-stream", file.data)
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }

    static func escaped(_ name: String) -> String {
        name.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .components(separatedBy: .newlines).joined(separator: " ")
    }
}
