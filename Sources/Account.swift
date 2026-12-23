import Cocoa
import WebKit

/// Forwards script messages without retaining the target (avoids a WKUserContentController retain cycle).
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

/// One Messenger login: its own window, web view and cookie store.
final class Account: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler, WKDownloadDelegate, NSToolbarDelegate {

    private static let markAllReadItem = NSToolbarItem.Identifier("MeshMarkAllRead")

    let id: String
    var name: String
    let window: NSWindow
    let webView: WKWebView
    let contentController: WKUserContentController
    private let content: MeshContentView
    private var pageTitle = ""
    private(set) var unread = 0
    private var popups: [NSWindow] = []
    private var lastFullLoad = Date()
    private var titleObservation: NSKeyValueObservation?
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]

    private var app: AppDelegate { AppDelegate.shared }
    private var settings: Settings { Settings.shared }

    init(record: AccountRecord) {
        id = record.id
        name = record.name

        let config = WKWebViewConfiguration()
        if record.id == "default" {
            config.websiteDataStore = .default()
        } else if let uuid = UUID(uuidString: record.id) {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier: uuid)
        }
        config.preferences.inactiveSchedulingPolicy = Settings.shared.throttleWhenHidden ? .throttle : .none
        contentController = config.userContentController

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 800), configuration: config)
        webView.customUserAgent = safariUserAgent
        webView.allowsBackForwardNavigationGestures = false
        webView.pageZoom = CGFloat(Settings.shared.zoom)

        webView.underPageBackgroundColor = Palette.background
        webView.isInspectable = true // Safari → Develop menu, for troubleshooting
        content = MeshContentView(webView: webView)

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()

        let handler = WeakScriptHandler(self)
        contentController.add(handler, name: "notify")
        contentController.add(handler, name: "mesh")
        webView.navigationDelegate = self
        webView.uiDelegate = self

        // Modern chrome: no system title, our own slim bar with the traffic lights inside it.
        window.title = "Mesh"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let toolbar = NSToolbar(identifier: "MeshToolbar")
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.delegate = self
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        window.backgroundColor = Palette.background
        window.minSize = NSSize(width: 420, height: 320)
        window.contentView = content
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.center()
        window.setFrameAutosaveName("MeshWindow-\(id)")
        window.level = settings.alwaysOnTop ? .floating : .normal

        content.setRailVisible(Settings.shared.showRail)
        content.rail.onSection = { [weak self] section in self?.openSection(section) }
        content.rail.onProfile = { [weak self] in self?.evaluate("window.__meshOpenSettingsMenu && window.__meshOpenSettingsMenu()") }
        content.rail.onToggleChatList = { AppDelegate.shared.toggleSidebar() }

        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
            self?.titleChanged(wv.title ?? "")
        }

        applyStyles()
        applyBlocking()
        webView.load(URLRequest(url: homeURL))
    }

    // MARK: Public controls

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func evaluate(_ js: String) { webView.evaluateJavaScript(js, completionHandler: nil) }

    func reload() { webView.reload() }
    func goHome() { webView.load(URLRequest(url: homeURL)) }

    func setZoom(_ z: Double) { webView.pageZoom = CGFloat(z) }

    func setAlwaysOnTop(_ on: Bool) {
        window.level = on ? .floating : .normal
        popups.forEach { $0.level = window.level }
    }

    func setThrottle(_ on: Bool) {
        webView.configuration.preferences.inactiveSchedulingPolicy = on ? .throttle : .none
    }

    var webProcessID: pid_t? {
        let key = "_webProcessIdentifier"
        guard webView.responds(to: NSSelectorFromString(key)) else { return nil }
        return (webView.value(forKey: key) as? NSNumber)?.int32Value
    }

    /// Re-installs the page scripts with the current CSS, and applies it to the live page.
    func applyStyles() {
        let css = app.currentCSS()
        contentController.removeAllUserScripts()
        contentController.addUserScript(WKUserScript(source: Scripts.bootstrap, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        contentController.addUserScript(WKUserScript(source: "window.__meshSetStyle(\(jsString(css)));",
                                                     injectionTime: .atDocumentStart, forMainFrameOnly: true))
        evaluate("window.__meshSetStyle && window.__meshSetStyle(\(jsString(css)))")
    }

    func applyBlocking() {
        guard let list = app.blocker.ruleList else { return }
        contentController.remove(list)
        if settings.blockTelemetry { contentController.add(list) }
    }

    /// Reloads to free leaked memory, only when nobody is looking and no call is open.
    func reloadIfStale(hours: Int) {
        guard hours > 0, popups.isEmpty else { return }
        let inUse = window.isVisible && !window.isMiniaturized && !NSApp.isHidden
        guard !inUse, Date().timeIntervalSince(lastFullLoad) > Double(hours) * 3600 else { return }
        webView.reload()
    }

    // MARK: Toolbar (Mark All as Read, right-aligned)

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.markAllReadItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.markAllReadItem]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == Self.markAllReadItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = "Mark All as Read"
        item.toolTip = "Mark All as Read (⇧⌘R)"
        item.image = NSImage(systemSymbolName: "checkmark.message", accessibilityDescription: "Mark All as Read")
            ?? NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "Mark All as Read")
        item.isBordered = true
        item.target = self
        item.action = #selector(markAllReadFromToolbar)
        return item
    }

    @objc private func markAllReadFromToolbar() { markAllRead() }

    func openSection(_ section: Section) {
        content.rail.select(section)
        webView.callAsyncJavaScript("return window.__meshSection ? await window.__meshSection(name) : 'missing';",
                                    arguments: ["name": section.rawValue], in: nil, in: .page) { result in
            if case .success(let how) = result { NSLog("Mesh: section \(section.rawValue) via \(how ?? "?")") }
        }
    }

    func setRailVisible(_ visible: Bool) { content.setRailVisible(visible) }

    func refreshRailColors() { content.rail.updateColors() }

    func markAllRead() {
        webView.callAsyncJavaScript("return window.__meshMarkAllRead ? await window.__meshMarkAllRead() : -1;",
                                    arguments: [:], in: nil, in: .page) { result in
            if case .success(let n) = result { NSLog("Mesh: marked \(n ?? "?") chats as read") }
        }
    }

    func clickNotification(_ id: Int) {
        evaluate("window.__meshNotificationClick && window.__meshNotificationClick(\(id))")
    }

    func reply(notificationID: Int, title: String, text: String) {
        webView.callAsyncJavaScript(
            "return window.__meshReply ? await window.__meshReply(id, title, text) : 'failed';",
            arguments: ["id": notificationID, "title": title, "text": text],
            in: nil, in: .page
        ) { [weak self] result in
            if case .success(let value) = result, (value as? String) == "sent" { return }
            // Couldn't confirm the right chat (or send failed): show the window so the user can finish.
            DispatchQueue.main.async { self?.show() }
        }
    }

    func tearDown() {
        contentController.removeScriptMessageHandler(forName: "notify")
        titleObservation = nil
        popups.forEach { $0.close() }
        window.orderOut(nil)
        window.contentView = nil
    }

    // MARK: Title -> unread count

    private func titleChanged(_ raw: String) {
        var count = 0
        var title = raw
        if title.hasPrefix("("), let close = title.firstIndex(of: ")") {
            count = Int(title[title.index(after: title.startIndex)..<close]) ?? 0
            title = String(title[title.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        // "Jane Doe | Facebook", "Messenger | Facebook", "Facebook" -> clean names.
        for suffix in [" | Facebook", " | Messenger", " – Facebook", " - Facebook"] where title.hasSuffix(suffix) {
            title = String(title.dropLast(suffix.count))
        }
        if ["Facebook", "Messenger", "Messages", "Chats", ""].contains(title) { title = "Mesh" }
        pageTitle = title
        window.title = title
        if count != unread {
            unread = count
            app.refreshBadge()
        }
        refreshTitleBar()
    }

    func refreshTitleBar() {
        content.titleBar.set(title: pageTitle.isEmpty ? "Mesh" : pageTitle,
                             subtitle: app.accounts.count > 1 ? name : "")
    }

    // MARK: NSWindowDelegate — closing the main window hides it, so notifications keep arriving.

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window { window.orderOut(nil); return false }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if let w = notification.object as? NSWindow { popups.removeAll { $0 === w } }
    }

    // MARK: Script messages (notifications)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if message.name == "mesh" {
            if let s = body["open"] as? String, let url = URL(string: s) { NSWorkspace.shared.open(url) }
            if let s = body["section"] as? String, let section = Section(rawValue: s) { content.rail.select(section) }
            return
        }
        if let closeID = body["close"] as? Int {
            app.removeNotification(account: self, id: closeID)
            return
        }
        guard let nid = body["id"] as? Int else { return }
        app.postNotification(account: self, id: nid,
                             title: body["title"] as? String ?? "",
                             body: body["body"] as? String ?? "",
                             silent: body["silent"] as? Bool ?? false)
    }

    // MARK: Navigation — external links open in the default browser

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { decisionHandler(.download); return }
        guard let raw = action.request.url else { decisionHandler(.allow); return }
        let url = unwrapRedirect(raw)
        let scheme = url.scheme?.lowercased() ?? ""
        let isWeb = scheme == "http" || scheme == "https"
        let isMainFrame = action.targetFrame?.isMainFrame ?? true

        if !isWeb && !isInternal(url) {             // mailto:, tel:, facetime:, …
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if isMainFrame && isWeb, let host = url.host, hostIsInternal(host), url == raw {
            let path = url.path
            if path == "/" || path == "/home.php" {          // Facebook's feed (e.g. right after login) -> Messages
                decisionHandler(.cancel)
                webView.load(URLRequest(url: homeURL))
                return
            }
            if !isMessagesURL(url) {                       // any other Facebook page -> browser
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
        }
        if isMainFrame && isWeb && (!isInternal(url) || url != raw) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            // A blank popup that only existed to open an external link: close it.
            if let w = webView.window, w !== window,
               webView.url == nil || webView.url?.absoluteString == "about:blank" {
                w.close()
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === self.webView { lastFullLoad = Date() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Offline at launch or after sleep: retry until the network is back.
        let code = (error as NSError).code
        let retryable = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                         NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                         NSURLErrorDNSLookupFailed]
        guard webView === self.webView, retryable.contains(code) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.goHome() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // MARK: Popups (calls) and target=_blank

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let raw = action.request.url, raw.scheme?.hasPrefix("http") == true {
            let url = unwrapRedirect(raw)
            if !isInternal(url) || url != raw {
                NSWorkspace.shared.open(url)
                return nil
            }
        }
        let popupView = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 680), configuration: configuration)
        popupView.customUserAgent = safariUserAgent
        popupView.navigationDelegate = self
        popupView.uiDelegate = self

        let w = NSWindow(contentRect: popupView.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Mesh"
        w.contentView = popupView
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.level = window.level
        w.center()
        w.makeKeyAndOrderFront(nil)
        popups.append(w)
        return popupView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let w = webView.window, w !== window { w.close() }
    }

    // MARK: Camera / microphone for calls

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(hostIsInternal(origin.host) ? .grant : .deny)
    }

    // MARK: File uploads and JS dialogs

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.beginSheetModal(for: webView.window ?? window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        showAlert(message)
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    // MARK: Downloads -> ~/Downloads

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let fm = FileManager.default
        let dir = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let name = suggestedFilename.isEmpty ? "download" : suggestedFilename
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var dest = dir.appendingPathComponent(name)
        var i = 1
        while fm.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(i)" : "\(base) \(i).\(ext)")
            i += 1
        }
        downloadDestinations[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let dest = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) {
            // Makes the Downloads stack in the Dock bounce, like Safari.
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"),
                                                         object: dest.path)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
    }
}
