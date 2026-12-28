#if os(iOS)
import TroublemakerReport
import UIKit

@MainActor
public enum Troublemaker {
    public static var context: (() -> [String: String])?

    static var sender: Sender?
    static var sheet: UIViewController?

    public static func start(endpoint: URL, token: String, trigger: Trigger = .twoFingerTripleTap) {
        sender = Sender(base: endpoint, token: token)
        install(trigger)
    }

    public static func present() {
        present(in: nil)
    }

    static func present(in scene: UIWindowScene?) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let sender, sheet == nil, let scene = scene ?? scenes.first(where: { $0.activationState == .foregroundActive })
        else { return }
        let snapshot = Snapshot(scene)
        guard let top = snapshot.top else { return }
        let id = UUID()
        let info = Bundle.main.infoDictionary ?? [:]
        let app = Report.App(
            bundleID: Bundle.main.bundleIdentifier,
            name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String,
            version: "\(info["CFBundleShortVersionString"] ?? "") (\(info["CFBundleVersion"] ?? ""))",
            screen: String(describing: type(of: top)), context: context?())
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let device = Report.Device(os: "iOS \(UIDevice.current.systemVersion)", model: model)
        let capture = Report.Capture(scale: snapshot.image.scale)
        let sheet = UINavigationController(
            rootViewController: ReportSheet(
                image: snapshot.image,
                deliver: { image, text, recheck in
                    try await sender.deliver(
                        Report(id: id, source: "ios", text: text, app: app, device: device, capture: capture, image: image),
                        recheck: recheck)
                    Task { ResultBanner.show(await sender.outcome(of: id), in: scene) }
                },
                closed: {
                    self.sheet?.dismiss(animated: true)
                    self.sheet = nil
                }))
        sheet.modalPresentationStyle = .fullScreen
        top.present(sheet, animated: true)
        self.sheet = sheet
    }
}
#endif
