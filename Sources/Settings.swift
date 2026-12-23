import Foundation

enum NotificationPreview: Int {
    case full = 0        // sender + message
    case senderOnly = 1  // sender, "New message"
    case hidden = 2      // "Mesh", "New message"
}

enum AppearanceMode: Int {
    case system = 0, light = 1, dark = 2
}

/// A colour as a hex value, usable from CSS and AppKit.
struct Hex {
    let value: UInt32
    init(_ value: UInt32) { self.value = value }
    var r: Int { Int((value >> 16) & 0xFF) }
    var g: Int { Int((value >> 8) & 0xFF) }
    var b: Int { Int(value & 0xFF) }
    var css: String { String(format: "#%06X", value) }
    func css(alpha: Double) -> String { "rgba(\(r), \(g), \(b), \(alpha))" }
}

/// Highlight colour. Each has a light-mode and dark-mode shade, text colour on top of it,
/// and a deeper shade for your own message bubbles in the default chat theme.
enum Accent: String, CaseIterable {
    case mist, terracotta, monochrome, plum, sage, honey

    var title: String {
        switch self {
        case .mist: return "Mist Blue"
        case .terracotta: return "Terracotta"
        case .monochrome: return "Monochrome"
        case .plum: return "Plum"
        case .sage: return "Sage"
        case .honey: return "Honey"
        }
    }

    private var values: (light: UInt32, dark: UInt32, onLight: UInt32, onDark: UInt32, bubbleLight: UInt32, bubbleDark: UInt32) {
        switch self {
        case .mist:       return (0x4F7DAA, 0x7FA6CC, 0xFFFFFF, 0x16202A, 0x4F7DAA, 0x4A73A0)
        case .terracotta: return (0xC96442, 0xD97757, 0xFFFFFF, 0x1F1410, 0xC96442, 0xB95A3B)
        case .monochrome: return (0x1F1E1C, 0xF4F3EE, 0xFAF9F5, 0x1F1E1C, 0x2B2A27, 0x4A4945)
        case .plum:       return (0x7C5CB8, 0xA98BD6, 0xFFFFFF, 0x1C1527, 0x7C5CB8, 0x7356AD)
        case .sage:       return (0x5E8A65, 0x8FB08A, 0xFFFFFF, 0x141C15, 0x557D5C, 0x4F7556)
        case .honey:      return (0xB97D1E, 0xE2A84F, 0xFFFFFF, 0x241A08, 0xA86F14, 0x9C6812)
        }
    }

    var light: Hex { Hex(values.light) }
    var dark: Hex { Hex(values.dark) }
    var onLight: Hex { Hex(values.onLight) }
    var onDark: Hex { Hex(values.onDark) }
    var bubbleLight: Hex { Hex(values.bubbleLight) }
    var bubbleDark: Hex { Hex(values.bubbleDark) }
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
            "showRail": true,
            "accent": Accent.mist.rawValue,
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
    var showRail: Bool { get { bool("showRail") } set { set(newValue, "showRail") } }
    var meshTheme: Bool { get { bool("meshTheme") } set { set(newValue, "meshTheme") } }
    var autoReloadHours: Int { get { d.integer(forKey: "autoReloadHours") } set { set(newValue, "autoReloadHours") } }

    var accent: Accent {
        get { Accent(rawValue: d.string(forKey: "accent") ?? "") ?? .mist }
        set { set(newValue.rawValue, "accent") }
    }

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
