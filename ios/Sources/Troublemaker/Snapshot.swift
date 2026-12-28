#if os(iOS)
import UIKit

@MainActor
struct Snapshot {
    let image: UIImage
    let top: UIViewController?

    init(_ scene: UIWindowScene) {
        let windows = scene.windows.filter { !$0.isHidden }.sorted { $0.windowLevel.rawValue < $1.windowLevel.rawValue }
        let format = UIGraphicsImageRendererFormat(for: scene.traitCollection)
        image = UIGraphicsImageRenderer(bounds: scene.effectiveGeometry.coordinateSpace.bounds, format: format).image { _ in
            for window in windows {
                window.drawHierarchy(in: window.frame, afterScreenUpdates: false)
            }
        }
        var top = (scene.keyWindow ?? windows.last)?.rootViewController
        while let next = top?.presentedViewController ?? (top as? UINavigationController)?.topViewController
            ?? (top as? UITabBarController)?.selectedViewController ?? top?.children.last
        {
            top = next
        }
        self.top = top
    }
}
#endif
