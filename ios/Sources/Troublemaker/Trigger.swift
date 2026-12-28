#if os(iOS)
import UIKit

extension Troublemaker {
    public enum Trigger: Sendable {
        case twoFingerTripleTap
        case shake
        case touchShake
    }

    static var trigger: Trigger?

    static func install(_ trigger: Trigger) {
        self.trigger = trigger
        guard trigger != .shake else { return }
        NotificationCenter.default.addObserver(
            Tap.shared, selector: #selector(Tap.visible(_:)), name: UIWindow.didBecomeVisibleNotification, object: nil)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach(Tap.shared.attach)
        }
    }
}

@MainActor
final class Tap: NSObject, UIGestureRecognizerDelegate {
    static let shared = Tap()

    func attach(_ window: UIWindow) {
        guard window.gestureRecognizers?.contains(where: { $0.name == "troublemaker" }) != true else { return }
        let tap: UIGestureRecognizer
        if Troublemaker.trigger == .touchShake {
            let hold = UILongPressGestureRecognizer()
            hold.minimumPressDuration = 0
            tap = hold
        } else {
            let triple = UITapGestureRecognizer(target: self, action: #selector(fired(_:)))
            triple.numberOfTapsRequired = 3
            triple.numberOfTouchesRequired = 2
            tap = triple
        }
        tap.name = "troublemaker"
        tap.cancelsTouchesInView = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    @objc func visible(_ note: Notification) {
        if let window = note.object as? UIWindow { attach(window) }
    }

    @objc func fired(_ tap: UITapGestureRecognizer) {
        Troublemaker.present(in: (tap.view as? UIWindow)?.windowScene)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        let held = windowScene?.windows.contains { window in
            window.gestureRecognizers?.contains { $0.name == "troublemaker" && [.began, .changed].contains($0.state) } == true
        }
        if motion == .motionShake, Troublemaker.trigger == .shake || Troublemaker.trigger == .touchShake && held == true {
            Troublemaker.present(in: windowScene)
        }
        super.motionEnded(motion, with: event)
    }
}
#endif
