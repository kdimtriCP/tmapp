import AppKit
import TroublemakerReport

struct Attachments {
    enum Refusal: Error, Equatable {
        case directory(String)
        case unreadable(String)
        case tooLarge(String)

        var text: String {
            switch self {
            case .directory(let name): "«\(name)» это папка, приложить можно только файл"
            case .unreadable(let name): "«\(name)» не читается"
            case .tooLarge(let name): "«\(name)» больше лимита \(Sender.bodyLimit >> 20) МБ"
            }
        }
    }

    enum Paste: Equatable {
        case files([URL])
        case text
        case image(Data)
        case nothing
    }

    private(set) var files: [Report.File] = []
    private var pasted = 0

    static func paste(from board: NSPasteboard) -> Paste {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return .files(urls)
        }
        if board.string(forType: .string) != nil { return .text }
        if let png = board.data(forType: .png) { return .image(png) }
        if let tiff = board.data(forType: .tiff), let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            return .image(png)
        }
        return .nothing
    }

    mutating func add(_ url: URL) throws(Refusal) {
        let name = url.lastPathComponent
        let file = url.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]) else { throw .unreadable(name) }
        if values.isDirectory == true { throw .directory(name) }
        if let size = values.fileSize, size > Sender.bodyLimit { throw .tooLarge(name) }
        guard let data = try? Data(contentsOf: file) else { throw .unreadable(name) }
        files.append(.init(name: name, data: data))
    }

    mutating func add(png: Data) {
        pasted += 1
        files.append(.init(name: "pasted-\(pasted).png", data: png))
    }

    mutating func remove(at index: Int) {
        files.remove(at: index)
    }
}
