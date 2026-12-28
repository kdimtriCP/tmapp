import CoreGraphics
import Testing

struct TargetTests {
    func window(_ id: CGWindowID, _ frame: CGRect, layer: Int = 0, alpha: Double = 1) -> Target {
        Target(id: id, pid: 1, layer: layer, alpha: alpha, frame: frame, title: nil)
    }

    let big = CGRect(x: 0, y: 0, width: 1922, height: 2160)
    let point = CGPoint(x: 900, y: 500)

    @Test func takesFrontWindowUnderCursor() {
        let windows = [window(1, CGRect(x: 1934, y: 0, width: 1906, height: 2160)), window(2, big), window(3, big)]
        #expect(Target.clicked(in: windows, at: point, pixelsWide: 1922)?.id == 2)
    }

    @Test func takesFloatingWindowByWidth() {
        let windows = [window(1, CGRect(x: 400, y: 200, width: 1100, height: 700), layer: 101), window(2, big)]
        #expect(Target.clicked(in: windows, at: point, pixelsWide: 1100)?.id == 1)
    }

    @Test func prefersNormalWindowOverOverlayOfSameWidth() {
        #expect(Target.clicked(in: [window(1, big, layer: 101), window(2, big)], at: point, pixelsWide: 1922)?.id == 2)
    }

    @Test func acceptsRetinaPixels() {
        #expect(Target.clicked(in: [window(1, big)], at: point, pixelsWide: 3844)?.id == 1)
    }

    @Test func returnsNothingWhenWidthDiffers() {
        #expect(Target.clicked(in: [window(1, big), window(2, big, alpha: 0)], at: point, pixelsWide: 1100) == nil)
    }

    @Test(arguments: [("Заказы", "Заказы", true), ("Личный — Заказы", "Заказы", true), ("Почта", "Заказы", false), ("Почта", "", false)])
    func comparesTitles(window: String, tab: String, same: Bool) {
        #expect(Target.same(window: window, tab: tab) == same)
    }
}
