import AppKit

struct Capture {
    let image: CGImage
    let size: CGSize
    let target: Target?

    @MainActor static func run() async -> Capture? {
        let board = NSPasteboard.general
        let saved = contents(of: board)
        let before = board.changeCount
        await screencapture(["-i", "-w", "-o", "-c"])
        guard board.changeCount != before else { return nil }
        defer { restore(saved, to: board) }
        guard let clicked = picture(on: board) else { return nil }
        guard let point = CGEvent(source: nil)?.location,
            let target = Target.clicked(in: Target.onScreen(), at: point, pixelsWide: clicked.image.width)
        else { return Capture(image: clicked.image, size: clicked.size, target: nil) }
        board.clearContents()
        await screencapture(["-x", "-o", "-c", "-l\(target.id)"])
        let full = picture(on: board) ?? clicked
        return Capture(image: full.image, size: full.size, target: target)
    }

    static func contents(of board: NSPasteboard) -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    static func restore(_ items: [NSPasteboardItem], to board: NSPasteboard) {
        board.clearContents()
        board.writeObjects(items)
    }

    private static func picture(on board: NSPasteboard) -> (image: CGImage, size: CGSize)? {
        guard let data = board.data(forType: .png), let bitmap = NSBitmapImageRep(data: data), let image = bitmap.cgImage else { return nil }
        return (image, bitmap.size)
    }

    private static func screencapture(_ arguments: [String]) async {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        process.arguments = arguments
        await withCheckedContinuation { done in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume()
            }
        }
    }
}
