import Foundation

enum NotificationPreview: Int {
    case full = 0        // sender + message
    case senderOnly = 1  // sender, "New message"
    case hidden = 2      // "Mesh", "New message"
}

enum AppearanceMode: Int {
    case system = 0, light = 1, dark = 2
}

struct AccountRecord: Codable, Equatable {
    var id: String   // "default" for the main account, otherwise a UUID string
    var name: String
}

/// All user preferences, stored in UserDefaults.
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "zoom": 0.9,
            "showMenuBarIcon": true,
            "showDockIcon": true,
            "globalHotKey": true,
            "startHidden": false,
            "alwaysOnTop": false,
            "hideSidebar": false,
            "privateMode": false,
            "notificationPreview": NotificationPreview.full.rawValue,
            "muteNotifications": false,
            "blockTelemetry": false,
            "throttleWhenHidden": true,
            "autoReloadHours": 0,
            "appearance": AppearanceMode.system.rawValue,
            "meshTheme": true,
        ])
    }

    private func bool(_ k: String) -> Bool { d.bool(forKey: k) }
    private func set(_ v: Any, _ k: String) { d.set(v, forKey: k) }

    var zoom: Double { get { d.double(forKey: "zoom") } set { set(newValue, "zoom") } }
    var showMenuBarIcon: Bool { get { bool("showMenuBarIcon") } set { set(newValue, "showMenuBarIcon") } }
    var showDockIcon: Bool { get { bool("showDockIcon") } set { set(newValue, "showDockIcon") } }
    var globalHotKey: Bool { get { bool("globalHotKey") } set { set(newValue, "globalHotKey") } }
    var startHidden: Bool { get { bool("startHidden") } set { set(newValue, "startHidden") } }
    var alwaysOnTop: Bool { get { bool("alwaysOnTop") } set { set(newValue, "alwaysOnTop") } }
    var hideSidebar: Bool { get { bool("hideSidebar") } set { set(newValue, "hideSidebar") } }
    var privateMode: Bool { get { bool("privateMode") } set { set(newValue, "privateMode") } }
    var muteNotifications: Bool { get { bool("muteNotifications") } set { set(newValue, "muteNotifications") } }
    var blockTelemetry: Bool { get { bool("blockTelemetry") } set { set(newValue, "blockTelemetry") } }
    var throttleWhenHidden: Bool { get { bool("throttleWhenHidden") } set { set(newValue, "throttleWhenHidden") } }
    var meshTheme: Bool { get { bool("meshTheme") } set { set(newValue, "meshTheme") } }
    var autoReloadHours: Int { get { d.integer(forKey: "autoReloadHours") } set { set(newValue, "autoReloadHours") } }

    var notificationPreview: NotificationPreview {
        get { NotificationPreview(rawValue: d.integer(forKey: "notificationPreview")) ?? .full }
        set { set(newValue.rawValue, "notificationPreview") }
    }

    var appearance: AppearanceMode {
        get { AppearanceMode(rawValue: d.integer(forKey: "appearance")) ?? .system }
        set { set(newValue.rawValue, "appearance") }
    }

    var accounts: [AccountRecord] {
        get {
            if let data = d.data(forKey: "accounts"),
               let list = try? JSONDecoder().decode([AccountRecord].self, from: data), !list.isEmpty {
                return list
            }
            return [AccountRecord(id: "default", name: "Main")]
        }
        set { set((try? JSONEncoder().encode(newValue)) ?? Data(), "accounts") }
    }

    var supportDirectory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Mesh", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var customCSSURL: URL { supportDirectory.appendingPathComponent("custom.css") }
}
