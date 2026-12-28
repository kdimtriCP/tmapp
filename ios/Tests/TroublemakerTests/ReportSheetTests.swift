#if os(iOS)
import PaperKit
import PencilKit
import Testing
import UIKit

@testable import Troublemaker

@MainActor
@Test func flattenKeepsPixelSizeAndPutsMarkWhereDrawn() async throws {
    let size = CGSize(width: 100, height: 200)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 2
    let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
        UIColor.white.setFill()
        context.fill(CGRect(origin: .zero, size: size))
    }
    let points = [CGPoint(x: 10, y: 20), CGPoint(x: 40, y: 20)].map {
        PKStrokePoint(location: $0, timeOffset: 0, size: CGSize(width: 10, height: 10), opacity: 1, force: 1, azimuth: 0, altitude: 0)
    }
    let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .now))
    var markup = PaperMarkup(bounds: CGRect(origin: .zero, size: size))
    markup.append(contentsOf: PKDrawing(strokes: [stroke]))

    let png = try #require(await ReportSheet.flatten(image, markup, UITraitCollection(userInterfaceStyle: .light)))
    let result = try #require(UIImage(data: png)?.cgImage)
    #expect(result.width == 200)
    #expect(result.height == 400)
    #expect(luminance(result, x: 50, y: 40) < 0.5)
    #expect(luminance(result, x: 50, y: 360) > 0.9)
    #expect(luminance(result, x: 150, y: 40) > 0.9)
}

private func luminance(_ image: CGImage, x: Int, y: Int) -> Double {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / 765
}
#endif
