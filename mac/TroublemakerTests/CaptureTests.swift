import AppKit
import Testing

struct CaptureTests {
    @Test func boardContentsComeBack() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("было", forType: .string)
        item.setData(Data([1, 2]), forType: .init("works.kdimtri.test"))
        board.clearContents()
        board.writeObjects([item])
        let saved = Capture.contents(of: board)
        board.clearContents()
        board.setString("снимок", forType: .string)
        Capture.restore(saved, to: board)
        #expect(board.pasteboardItems?.count == 1)
        #expect(board.string(forType: .string) == "было")
        #expect(board.data(forType: .init("works.kdimtri.test")) == Data([1, 2]))
    }
}
