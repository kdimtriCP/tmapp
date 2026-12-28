import AppKit
import KeyboardShortcuts
import Security
import ServiceManagement
import SwiftUI
import TroublemakerReport
import UserNotifications

extension KeyboardShortcuts.Name {
    @MainActor static let capture = Self("capture", default: .init(.b, modifiers: [.control, .option, .command]))
}

@MainActor enum Settings {
    static let defaultServer = ""

    static var server: String {
        get { UserDefaults.standard.string(forKey: "server") ?? defaultServer }
        set { UserDefaults.standard.set(newValue, forKey: "server") }
    }

    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "works.kdimtri.troublemaker", kSecAttrAccount: "token",
    ]

    static var token: String {
        var found: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(token: String) -> OSStatus {
        guard !token.isEmpty else {
            let status = SecItemDelete(item as CFDictionary)
            return status == errSecItemNotFound ? errSecSuccess : status
        }
        let data = Data(token.utf8)
        let update = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard update == errSecItemNotFound else { return update }
        return SecItemAdd(item.merging([kSecValueData: data]) { $1 } as CFDictionary, nil)
    }

    static var sender: Sender? {
        guard let base = URL(string: server), base.scheme == "https", !token.isEmpty else { return nil }
        return Sender(base: base, token: token)
    }
}

struct SettingsView: View {
    @State private var server = Settings.server
    @State private var token = Settings.token
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var problem: String?
    @State private var denied = false

    var body: some View {
        Form {
            TextField("Сервер", text: $server).onChange(of: server) { Settings.server = server }
            SecureField("Токен", text: $token).onChange(of: token) {
                let status = Settings.save(token: token)
                problem = status == errSecSuccess ? nil : "Токен не сохранен: " + (SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")
            }
            KeyboardShortcuts.Recorder("Снять окно", name: .capture)
            Toggle("Запускать при входе", isOn: Binding(get: { atLogin }, set: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    problem = nil
                } catch {
                    problem = error.localizedDescription
                }
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                atLogin = SMAppService.mainApp.status == .enabled
            }))
            if let problem { Text(problem).foregroundStyle(.red) }
            if denied { Text("Уведомления выключены в Системных настройках, итог репорта не будет виден").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in Task { await refresh() } }
    }

    private func refresh() async {
        atLogin = SMAppService.mainApp.status == .enabled
        denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}
