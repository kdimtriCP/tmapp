import AppKit
import TroublemakerReport

struct Target: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    let alpha: Double
    let frame: CGRect
    let title: String?

    static func onScreen() -> [Target] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            return Target(
                id: id, pid: pid, layer: info[kCGWindowLayer as String] as? Int ?? 0,
                alpha: info[kCGWindowAlpha as String] as? Double ?? 1, frame: frame, title: info[kCGWindowName as String] as? String)
        }
    }

    static func clicked(in windows: [Target], at point: CGPoint, pixelsWide: Int) -> Target? {
        let matches = windows.filter { window in
            window.alpha > 0 && window.frame.contains(point)
                && [1.0, 2.0].contains { abs(window.frame.width * $0 - CGFloat(pixelsWide)) <= 1 }
        }
        return matches.first { $0.layer == 0 } ?? matches.first
    }

    @MainActor func app() -> Report.App? {
        guard let running = NSRunningApplication(processIdentifier: pid) else { return nil }
        let bundle = running.bundleURL.flatMap(Bundle.init(url:))
        return Report.App(
            bundleID: running.bundleIdentifier, name: running.localizedName,
            version: bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            windowTitle: title, url: running.bundleIdentifier.flatMap(url(browser:)))
    }

    @MainActor private func url(browser: String) -> String? {
        let tab: String
        switch browser {
        case "com.apple.Safari": tab = "{name, URL} of current tab of front window"
        case "com.google.Chrome": tab = "{title, URL} of active tab of front window"
        default: return nil
        }
        let source = "with timeout of 5 seconds\ntell application id \"\(browser)\" to get \(tab)\nend timeout"
        var error: NSDictionary?
        guard let answer = NSAppleScript(source: source)?.executeAndReturnError(&error), error == nil,
            let name = answer.atIndex(1)?.stringValue, let title, Self.same(window: title, tab: name)
        else { return nil }
        return answer.atIndex(2)?.stringValue
    }

    static func same(window: String, tab: String) -> Bool {
        !tab.isEmpty && window.contains(tab)
    }
}
