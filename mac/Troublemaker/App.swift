import AppKit
import KeyboardShortcuts
import SwiftUI
import TroublemakerReport

@main @MainActor final class App: NSObject, NSApplicationDelegate {
    private static let delegate = App()

    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let outcome = Outcome()
    private var editor: Editor?
    private var capturing = false
    private lazy var settings: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        window.title = "Troublemaker"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status.button?.image = NSImage(systemSymbolName: "ladybug", accessibilityDescription: "Troublemaker")
        let menu = NSMenu()
        let capture = menu.addItem(withTitle: "Снять окно", action: #selector(capture), keyEquivalent: "")
        capture.setShortcut(for: .capture)
        menu.addItem(withTitle: "Настройки…", action: #selector(openSettings), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Выйти", action: #selector(NSApplication.terminate), keyEquivalent: "")
        status.menu = menu
        NSApp.mainMenu = Self.mainMenu()
        KeyboardShortcuts.onKeyUp(for: .capture) { [unowned self] in self.capture() }
        outcome.start()
        if Settings.sender == nil { openSettings() }
    }

    private static func mainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        let main = NSMenu()
        main.addItem(NSMenuItem())
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return main
    }

    @objc private func openSettings() {
        NSApp.activate()
        settings.makeKeyAndOrderFront(nil)
    }

    @objc private func capture() {
        if let editor { return editor.show() }
        guard !capturing else { return }
        guard Settings.sender != nil else { return openSettings() }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            return
        }
        capturing = true
        Task {
            defer { capturing = false }
            guard let capture = await Capture.run() else { return }
            edit(capture)
        }
    }

    private func edit(_ capture: Capture) {
        let id = UUID()
        let app = capture.target?.app()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let device = Report.Device(
            os: "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)", host: ProcessInfo.processInfo.hostName)
        let editor = Editor(
            capture: capture,
            deliver: { [outcome] draft, recheck in
                guard let sender = Settings.sender else { throw Unconfigured() }
                try await sender.deliver(
                    Report(id: id, source: "mac", text: draft.text, app: app, device: device, image: draft.image, files: draft.files),
                    recheck: recheck)
                Task { await outcome.show(sender.outcome(of: id), id: id) }
            },
            closed: { [unowned self] in self.editor = nil })
        self.editor = editor
        editor.show()
    }
}

private struct Unconfigured: LocalizedError {
    var errorDescription: String? { "Не задан сервер или токен, проверь настройки" }
}
