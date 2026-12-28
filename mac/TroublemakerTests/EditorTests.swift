import AppKit
import PaperKit
import Testing

@MainActor struct EditorTests {
    @Test(arguments: [1, 2]) func markLandsOnItsPixels(scale: Int) async throws {
        let size = CGSize(width: 200, height: 100)
        let context = CGContext(
            data: nil, width: 200 * scale, height: 100 * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 200 * scale, height: 100 * scale))
        var markup = PaperMarkup(bounds: CGRect(origin: .zero, size: size))
        let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        markup.insertNewShape(
            configuration: ShapeConfiguration(type: .rectangle, fillColor: red, strokeColor: red, lineWidth: 1),
            frame: CGRect(x: 20, y: 10, width: 40, height: 20))

        let png = try #require(await Editor.flatten(context.makeImage()!, size: size, markup: markup))
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(bitmap.pixelsWide == 200 * scale)
        #expect(bitmap.pixelsHigh == 100 * scale)
        func isRed(_ x: Int, _ y: Int) -> Bool {
            let color = bitmap.colorAt(x: x * scale, y: y * scale)!
            return color.redComponent > 0.8 && color.greenComponent < 0.3
        }
        #expect(isRed(40, 20))
        #expect(!isRed(40, 80))
        #expect(!isRed(100, 20))
    }
}
