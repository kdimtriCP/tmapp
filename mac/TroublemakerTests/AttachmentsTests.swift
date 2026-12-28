import AppKit
import Testing
import TroublemakerReport

final class AttachmentsTests {
    let board = NSPasteboard.withUniqueName()
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let png = Data("PNG".utf8)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        board.clearContents()
    }

    deinit {
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    func file(_ name: String, size: UInt64 = 3) throws -> URL {
        let url = folder.appending(path: name)
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: size)
        try handle.close()
        return url
    }

    @Test func filesWinOverEverything() throws {
        let url = try file("a.log")
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString("a.log", forType: .string)
        item.setData(png, forType: .png)
        board.writeObjects([item])
        guard case .files(let urls) = Attachments.paste(from: board) else { return #expect(Bool(false)) }
        #expect(urls.map(\.lastPathComponent) == ["a.log"])
    }

    @Test func textWinsOverImage() {
        let item = NSPasteboardItem()
        item.setString("ячейка", forType: .string)
        item.setData(png, forType: .png)
        board.writeObjects([item])
        #expect(Attachments.paste(from: board) == .text)
    }

    @Test func loneImageBecomesAttachment() {
        board.setData(png, forType: .png)
        #expect(Attachments.paste(from: board) == .image(png))
    }

    @Test func pastedNamesDoNotRepeat() {
        var attachments = Attachments()
        attachments.add(png: png)
        attachments.add(png: png)
        attachments.remove(at: 0)
        attachments.add(png: png)
        #expect(attachments.files.map(\.name) == ["pasted-2.png", "pasted-3.png"])
    }

    @Test func refusesWhatCannotBeSent() throws {
        var attachments = Attachments()
        #expect(throws: Attachments.Refusal.directory(folder.lastPathComponent)) { try attachments.add(self.folder) }
        let link = folder.appending(path: "ссылка")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        #expect(throws: Attachments.Refusal.directory("ссылка")) { try attachments.add(link) }
        #expect(throws: Attachments.Refusal.unreadable("нет.txt")) { try attachments.add(self.folder.appending(path: "нет.txt")) }
        let large = try file("large.bin", size: UInt64(Sender.bodyLimit) + 1)
        #expect(throws: Attachments.Refusal.tooLarge("large.bin")) { try attachments.add(large) }
        #expect(attachments.files.isEmpty)
        try attachments.add(file("ok.bin"))
        #expect(attachments.files == [.init(name: "ok.bin", data: Data(count: 3))])
    }
}
