import Cocoa
import Carbon
import WebKit
import Darwin

// MARK: - Global hotkey (Carbon; needs no Accessibility permission)

final class HotKey {
    static var current: HotKey?
    var onPress: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Registers ⌥⌘M.
    func register() {
        guard ref == nil else { return }
        HotKey.current = self
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
                DispatchQueue.main.async { HotKey.current?.onPress?() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4D455348), id: 1) // 'MESH'
        RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
}

// MARK: - Telemetry blocking (WebKit content rules)

final class ContentBlocker {
    private(set) var ruleList: WKContentRuleList?

    // Facebook logging / pixel endpoints. WebKit's rule regexes do not support "|", so one rule each.
    private static let rules = #"""
    [
      {"trigger": {"url-filter": "messenger\\.com/ajax/bz"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "facebook\\.com/ajax/bz"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "messenger\\.com/ajax/bnzai"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "facebook\\.com/ajax/bnzai"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "/common/scribe_endpoint\\.php"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://www\\.facebook\\.com/tr[/?]"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://pixel\\.facebook\\.com/"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https?://connect\\.facebook\\.net/"}, "action": {"type": "block"}}
    ]
    """#

    func prepare(_ done: @escaping () -> Void) {
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "mesh-telemetry", encodedContentRuleList: Self.rules
        ) { [weak self] list, error in
            if let error { NSLog("Mesh: content rules failed to compile: \(error)") }
            self?.ruleList = list
            DispatchQueue.main.async(execute: done)
        }
    }
}

// MARK: - Memory usage

func memoryFootprint(pid: pid_t) -> UInt64? {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    return result == 0 ? info.ri_phys_footprint : nil
}

func formatMegabytes(_ bytes: UInt64) -> String {
    String(format: "%.0f MB", Double(bytes) / 1_048_576)
}

// MARK: - URL helpers

// messenger.com was retired by Meta in April 2026; Messages now lives at facebook.com/messages.
let homeURL = URL(string: "https://www.facebook.com/messages/")!

/// Facebook pages Mesh shows itself: Messages, plus sign-in, security checks and calls.
/// Everything else on Facebook opens in the default browser.
func isMessagesURL(_ url: URL) -> Bool {
    let host = url.host?.lowercased() ?? ""
    if host == "messenger.com" || host.hasSuffix(".messenger.com") { return true } // redirects to Messages
    if !(host == "facebook.com" || host.hasSuffix(".facebook.com")) { return true }  // CDN etc.
    let parts = url.path.split(separator: "/").map(String.init)
    if parts.first == "marketplace", parts.count > 1, ["inbox", "t"].contains(parts[1]) { return true } // Marketplace chats
    let first = parts.first ?? ""
    let allowed: Set<String> = ["messages", "login", "login.php", "checkpoint", "two_step_verification",
                                "two_factor", "recover", "auth", "dialog", "privacy", "cookie", "logout.php",
                                "groupcall", "videocall", "rtc", "ajax", "confirmemail.php", "security"]
    return allowed.contains(first)
}
let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
let internalDomains = ["messenger.com", "facebook.com", "facebook.net", "fbcdn.net", "fbsbx.com"]

func hostIsInternal(_ host: String) -> Bool {
    let h = host.lowercased()
    return internalDomains.contains { h == $0 || h.hasSuffix("." + $0) }
}

/// l.messenger.com/l.php?u=<real url>  ->  <real url> (strips Facebook's link tracking redirect).
func unwrapRedirect(_ url: URL) -> URL {
    guard let host = url.host, host.hasPrefix("l."), url.path == "/l.php",
          let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
              .queryItems?.first(where: { $0.name == "u" })?.value,
          var real = URLComponents(string: target) else { return url }
    // Drop Facebook's click id from the destination.
    real.queryItems = real.queryItems?.filter { $0.name != "fbclid" }
    if real.queryItems?.isEmpty == true { real.queryItems = nil }
    return real.url ?? url
}

func isInternal(_ url: URL) -> Bool {
    let scheme = url.scheme?.lowercased() ?? "about"
    guard scheme == "http" || scheme == "https" else { return ["about", "blob", "data"].contains(scheme) }
    return hostIsInternal(url.host ?? "")
}

func showAlert(_ title: String, _ message: String = "") {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.runModal()
}
