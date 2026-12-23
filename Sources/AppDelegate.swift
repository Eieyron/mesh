import Cocoa
import WebKit
import UserNotifications
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation,
    UNUserNotificationCenterDelegate {

    static var shared: AppDelegate!

    let settings = Settings.shared
    let blocker = ContentBlocker()
    let hotKey = HotKey()
    private(set) var accounts: [Account] = []

    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let appMenu = NSMenu(title: "Mesh")
    private let accountsMenu = NSMenu(title: "Accounts")
    private let memoryItem = NSMenuItem(title: "Memory: –", action: nil, keyEquivalent: "")
    private var reloadTimer: Timer?
    private var customCSSModified: Date?

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppearance()
        applyDockIcon()
        buildMainMenu()
        setUpNotifications()

        accounts = settings.accounts.map { Account(record: $0) }
        blocker.prepare { [weak self] in self?.accounts.forEach { $0.applyBlocking() } }
        customCSSModified = modificationDate(settings.customCSSURL)

        applyDockAndMenuBar()
        applyHotKey()
        hotKey.onPress = { [weak self] in self?.toggleVisibility() }

        reloadTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.accounts.forEach { $0.reloadIfStale(hours: self.settings.autoReloadHours) }
        }

        if !settings.startHidden { accounts.first?.show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { currentAccount.show() }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Pick up edits to custom.css made in another app.
        let date = modificationDate(settings.customCSSURL)
        if date != customCSSModified {
            customCSSModified = date
            refreshStyles()
        }
    }

    /// The account whose window is in front, else the first one.
    var currentAccount: Account {
        if let key = NSApp.keyWindow, let match = accounts.first(where: { $0.window === key }) { return match }
        return accounts.first(where: { $0.window.isVisible }) ?? accounts[0]
    }

    @objc func toggleVisibility() {
        let account = currentAccount
        if NSApp.isActive && account.window.isVisible && account.window.isKeyWindow {
            NSApp.hide(nil)
        } else {
            account.show()
        }
    }

    // MARK: Badge (dock + menu bar)

    func refreshBadge() {
        let total = accounts.reduce(0) { $0 + $1.unread }
        NSApp.dockTile.badgeLabel = total > 0 ? String(total) : nil
        if let button = statusItem?.button {
            let symbol = total > 0 ? "bubble.left.fill" : "bubble.left"
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Mesh")
            button.image?.isTemplate = true
            button.title = total > 0 ? " \(total)" : ""
            button.imagePosition = .imageLeading
        }
    }

    // MARK: Notifications

    private func setUpNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [],
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "message", actions: [reply], intentIdentifiers: [], options: []),
        ])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func postNotification(account: Account, id: Int, title: String, body: String, silent: Bool) {
        if settings.muteNotifications { return }
        let content = UNMutableNotificationContent()
        switch settings.notificationPreview {
        case .full:
            content.title = title.isEmpty ? "Mesh" : title
            content.body = body
        case .senderOnly:
            content.title = title.isEmpty ? "Mesh" : title
            content.body = "New message"
        case .hidden:
            content.title = "Mesh"
            content.body = "New message"
        }
        if accounts.count > 1 { content.subtitle = account.name }
        if !silent { content.sound = .default }
        content.categoryIdentifier = "message"
        content.userInfo = ["account": account.id, "id": id, "title": title]
        // Focus / Do Not Disturb are respected automatically by macOS for native notifications.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "\(account.id)|\(id)", content: content, trigger: nil))
    }

    func removeNotification(account: Account, id: Int) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["\(account.id)|\(id)"])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let accountID = info["account"] as? String
        let nid = info["id"] as? Int ?? 0
        let title = info["title"] as? String ?? ""
        let replyText = (response as? UNTextInputNotificationResponse)?.userText
        let isDefault = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        DispatchQueue.main.async {
            guard let account = self.accounts.first(where: { $0.id == accountID }) ?? self.accounts.first else { return }
            if let text = replyText, !text.isEmpty {
                account.reply(notificationID: nid, title: title, text: text)
            } else if isDefault {
                account.show()
                account.clickNotification(nid)
            }
        }
        completionHandler()
    }

    // MARK: Styles

    func currentCSS() -> String {
        var parts: [String] = [Scripts.messagesOnlyCSS]
        if settings.meshTheme { parts.append(Scripts.themeCSS); parts.append(Scripts.accentCSS(settings.accent)) }
        if settings.hideSidebar { parts.append(Scripts.hideSidebarCSS) }
        if settings.privateMode { parts.append(Scripts.privateModeCSS) }
        if let custom = try? String(contentsOf: settings.customCSSURL, encoding: .utf8) { parts.append(custom) }
        return parts.joined(separator: "\n")
    }

    func refreshStyles() { accounts.forEach { $0.applyStyles() } }

    private func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    // MARK: Dock, menu bar, hotkey, appearance

    private func applyDockAndMenuBar() {
        if !settings.showDockIcon && !settings.showMenuBarIcon { settings.showMenuBarIcon = true }

        if settings.showMenuBarIcon {
            if statusItem == nil {
                statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                statusMenu.delegate = self
                statusItem?.menu = statusMenu
            }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }

        let policy: NSApplication.ActivationPolicy = settings.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if policy == .regular { NSApp.activate() }
        }
        refreshBadge()
    }

    private func applyHotKey() {
        settings.globalHotKey ? hotKey.register() : hotKey.unregister()
    }

    private func applyAppearance() {
        switch settings.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Menu actions — settings

    @objc func toggleMenuBarIcon() {
        settings.showMenuBarIcon.toggle()
        if !settings.showMenuBarIcon && !settings.showDockIcon { settings.showDockIcon = true }
        applyDockAndMenuBar()
    }

    @objc func toggleDockIcon() {
        settings.showDockIcon.toggle()
        applyDockAndMenuBar()
        currentAccount.show()
    }

    @objc func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            showAlert("Couldn't change Open at Login", error.localizedDescription)
        }
    }

    @objc func toggleStartHidden() { settings.startHidden.toggle() }
    @objc func toggleGlobalHotKey() { settings.globalHotKey.toggle(); applyHotKey() }
    @objc func toggleMute() { settings.muteNotifications.toggle() }

    @objc func setNotificationPreview(_ sender: NSMenuItem) {
        settings.notificationPreview = NotificationPreview(rawValue: sender.tag) ?? .full
    }

    @objc func toggleTelemetry() {
        settings.blockTelemetry.toggle()
        accounts.forEach { $0.applyBlocking() }
    }

    @objc func toggleThrottle() {
        settings.throttleWhenHidden.toggle()
        accounts.forEach { $0.setThrottle(settings.throttleWhenHidden) }
    }

    @objc func setAutoReload(_ sender: NSMenuItem) { settings.autoReloadHours = sender.tag }

    @objc func setAppearance(_ sender: NSMenuItem) {
        settings.appearance = AppearanceMode(rawValue: sender.tag) ?? .system
        applyAppearance()
    }

    @objc func setAccent(_ sender: NSMenuItem) {
        guard let accent = sender.representedObject as? String, let a = Accent(rawValue: accent) else { return }
        settings.accent = a
        refreshStyles()
        applyDockIcon()
        accounts.forEach { $0.refreshRailColors() }
    }

    /// Dock icon drawn in the current accent (the Finder icon stays the bundled one).
    private func applyDockIcon() {
        let rep = renderMeshIcon(pixels: 512, bubbleHex: settings.accent.dark.value)
        let image = NSImage(size: NSSize(width: 512, height: 512))
        image.addRepresentation(rep)
        NSApp.applicationIconImage = image
    }

    @objc func markAllRead() { currentAccount.markAllRead() }

    @objc func openSection(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String, let section = Section(rawValue: s) else { return }
        currentAccount.openSection(section)
    }

    @objc func toggleRail() {
        settings.showRail.toggle()
        accounts.forEach { $0.setRailVisible(settings.showRail) }
    }

    @objc func toggleMeshTheme() { settings.meshTheme.toggle(); refreshStyles() }

    /// `mesh://export-structure` writes the troubleshooting file; `mesh://section/<name>` opens a sidebar section.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "mesh" {
            switch url.host {
            case "export-structure": exportPageStructure(reveal: false)
            case "section":                       // mesh://section/requests
                if let section = Section(rawValue: url.lastPathComponent) { currentAccount.openSection(section) }
            default: break
            }
        }
    }

    @objc func exportPageStructureFromMenu() { exportPageStructure(reveal: true) }

    func exportPageStructure(reveal: Bool) {
        let account = currentAccount
        account.webView.callAsyncJavaScript("return window.__meshDump ? window.__meshDump() : null",
                                            arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            guard case .success(let value) = result, let json = value as? String else {
                showAlert("Couldn't read the page", "Make sure you're signed in and a chat is open, then try again.")
                return
            }
            let url = self.settings.supportDirectory.appendingPathComponent("page-structure.json")
            do {
                try json.write(to: url, atomically: true, encoding: .utf8)
                if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch {
                showAlert("Couldn't save the file", error.localizedDescription)
            }
        }
    }

    @objc func toggleSidebar() { settings.hideSidebar.toggle(); refreshStyles() }
    @objc func togglePrivateMode() { settings.privateMode.toggle(); refreshStyles() }

    @objc func toggleAlwaysOnTop() {
        settings.alwaysOnTop.toggle()
        accounts.forEach { $0.setAlwaysOnTop(settings.alwaysOnTop) }
    }

    @objc func editCustomCSS() {
        let url = settings.customCSSURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Scripts.customCSSTemplate.write(to: url, atomically: true, encoding: .utf8)
        }
        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @objc func reloadCustomCSS() {
        customCSSModified = modificationDate(settings.customCSSURL)
        refreshStyles()
    }

    // MARK: Menu actions — page

    @objc func reloadPage() { currentAccount.reload() }
    @objc func goToChats() { currentAccount.goHome() }
    @objc func zoomIn() { setZoom(settings.zoom + 0.1) }
    @objc func zoomOut() { setZoom(settings.zoom - 0.1) }
    @objc func zoomReset() { setZoom(1.0) }

    private func setZoom(_ z: Double) {
        settings.zoom = min(max((z * 10).rounded() / 10, 0.5), 2.0)
        accounts.forEach { $0.setZoom(settings.zoom) }
    }

    @objc func nextConversation() { currentAccount.evaluate("window.__meshCycle && window.__meshCycle(1)") }
    @objc func previousConversation() { currentAccount.evaluate("window.__meshCycle && window.__meshCycle(-1)") }
    @objc func jumpToConversation(_ sender: NSMenuItem) {
        currentAccount.evaluate("window.__meshJump && window.__meshJump(\(sender.tag))")
    }

    @objc func showMain() { currentAccount.show() }

    // MARK: Menu actions — accounts

    @objc func showAccount(_ sender: NSMenuItem) {
        guard sender.tag < accounts.count else { return }
        accounts[sender.tag].show()
    }

    @objc func addAccount() {
        let record = AccountRecord(id: UUID().uuidString, name: "Account \(accounts.count + 1)")
        settings.accounts = settings.accounts + [record]
        let account = Account(record: record)
        accounts.append(account)
        account.applyBlocking()
        account.show()
    }

    @objc func renameAccount() {
        let account = currentAccount
        let alert = NSAlert()
        alert.messageText = "Rename Account"
        let field = NSTextField(string: account.name)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        account.name = name
        settings.accounts = settings.accounts.map { $0.id == account.id ? AccountRecord(id: $0.id, name: name) : $0 }
        accounts.forEach { $0.refreshTitleBar() }
    }

    @objc func removeAccount() {
        let account = currentAccount
        guard account.id != "default" else { return }
        let alert = NSAlert()
        alert.messageText = "Remove “\(account.name)”?"
        alert.informativeText = "This signs the account out and deletes its data from this Mac."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        account.tearDown()
        accounts.removeAll { $0 === account }
        settings.accounts = settings.accounts.filter { $0.id != account.id }
        refreshBadge()
        accounts.forEach { $0.refreshTitleBar() }
        accounts.first?.show()

        if let uuid = UUID(uuidString: account.id) {
            // Give WebKit a moment to release the store before deleting it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                WKWebsiteDataStore.remove(forIdentifier: uuid) { error in
                    if let error { NSLog("Mesh: couldn't delete account data: \(error)") }
                }
            }
        }
    }

    // MARK: Menu building

    private func item(_ title: String, _ action: Selector?, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.tag = tag
        i.target = target
        return i
    }

    private func mine(_ title: String, _ action: Selector, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
        item(title, action, key, mods, tag: tag, target: self)
    }

    private func submenu(_ title: String, _ items: [NSMenuItem], menu: NSMenu? = nil) -> NSMenuItem {
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let m = menu ?? NSMenu(title: title)
        items.forEach(m.addItem)
        holder.submenu = m
        return holder
    }

    private func buildMainMenu() {
        let main = NSMenu()

        memoryItem.isEnabled = false
        appMenu.delegate = self
        let settingsMenu = submenu("Settings", [
            mine("Show in Menu Bar", #selector(toggleMenuBarIcon)),
            mine("Show in Dock", #selector(toggleDockIcon)),
            mine("Open at Login", #selector(toggleOpenAtLogin)),
            mine("Start Hidden", #selector(toggleStartHidden)),
            mine("Global Shortcut (⌥⌘M)", #selector(toggleGlobalHotKey)),
            .separator(),
            submenu("Notification Previews", [
                mine("Show Sender and Message", #selector(setNotificationPreview(_:)), tag: NotificationPreview.full.rawValue),
                mine("Show Sender Only", #selector(setNotificationPreview(_:)), tag: NotificationPreview.senderOnly.rawValue),
                mine("Hide Everything", #selector(setNotificationPreview(_:)), tag: NotificationPreview.hidden.rawValue),
            ]),
            mine("Mute Notifications", #selector(toggleMute), "m", [.command, .shift]),
            .separator(),
            mine("Block Facebook Telemetry", #selector(toggleTelemetry)),
            mine("Throttle When Hidden", #selector(toggleThrottle)),
            submenu("Auto-Reload When Hidden", [
                mine("Never", #selector(setAutoReload(_:)), tag: 0),
                mine("After 6 Hours", #selector(setAutoReload(_:)), tag: 6),
                mine("After 12 Hours", #selector(setAutoReload(_:)), tag: 12),
                mine("After 24 Hours", #selector(setAutoReload(_:)), tag: 24),
            ]),
        ])
        main.addItem(submenu("Mesh", [
            item("About Mesh", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            memoryItem,
            .separator(),
            settingsMenu,
            .separator(),
            item("Hide Mesh", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit Mesh", #selector(NSApplication.terminate(_:)), "q"),
        ], menu: appMenu))

        main.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            submenu("Spelling and Grammar", [
                item("Show Spelling and Grammar", #selector(NSText.showGuessPanel(_:)), ":"),
                item("Check Document Now", #selector(NSText.checkSpelling(_:)), ";"),
                item("Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:))),
            ]),
        ]))

        main.addItem(submenu("View", [
            mine("Reload", #selector(reloadPage), "r"),
            mine("Go to Chats", #selector(goToChats), "0", [.command, .shift]),
            .separator(),
            mine("Show Sidebar", #selector(toggleRail), "l", [.command, .shift]),
            mine("Mesh Theme", #selector(toggleMeshTheme)),
            submenu("Accent Color", Accent.allCases.map { a in
                let i = mine(a.title, #selector(setAccent(_:)))
                i.representedObject = a.rawValue
                return i
            }),
            mine("Hide Chat List", #selector(toggleSidebar), "s", [.command, .shift]),
            mine("Private Mode", #selector(togglePrivateMode), "p", [.command, .shift]),
            mine("Always on Top", #selector(toggleAlwaysOnTop), "t", [.command, .shift]),
            submenu("Appearance", [
                mine("System", #selector(setAppearance(_:)), tag: AppearanceMode.system.rawValue),
                mine("Light", #selector(setAppearance(_:)), tag: AppearanceMode.light.rawValue),
                mine("Dark", #selector(setAppearance(_:)), tag: AppearanceMode.dark.rawValue),
            ]),
            .separator(),
            mine("Edit Custom CSS…", #selector(editCustomCSS)),
            mine("Reload Custom CSS", #selector(reloadCustomCSS)),
            .separator(),
            mine("Actual Size", #selector(zoomReset), "0"),
            mine("Zoom In", #selector(zoomIn), "="),
            mine("Zoom Out", #selector(zoomOut), "-"),
        ]))

        var goItems = [
            mine("Mark All as Read", #selector(markAllRead), "r", [.command, .shift]),
            .separator(),
        ] + Section.allCases.enumerated().map { (i, section) -> NSMenuItem in
            let item = mine(section.title, #selector(openSection(_:)), "\(i + 1)", [.command, .option])
            item.representedObject = section.rawValue
            return item
        } + [
            .separator(),
            mine("Next Conversation", #selector(nextConversation), "\t", .control),
            mine("Previous Conversation", #selector(previousConversation), "\t", [.control, .shift]),
            .separator(),
        ]
        for n in 1...9 {
            goItems.append(mine("Conversation \(n)", #selector(jumpToConversation(_:)), "\(n)", .command, tag: n - 1))
        }
        main.addItem(submenu("Go", goItems))

        accountsMenu.delegate = self
        main.addItem(submenu("Accounts", [], menu: accountsMenu))

        let windowMenu = NSMenu(title: "Window")
        main.addItem(submenu("Window", [
            mine("Show Mesh", #selector(showMain)),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ], menu: windowMenu))
        NSApp.windowsMenu = windowMenu

        main.addItem(submenu("Help", [
            mine("Export Page Structure…", #selector(exportPageStructureFromMenu)),
        ]))

        NSApp.mainMenu = main
    }

    // MARK: NSMenuDelegate — menus that change their contents

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === appMenu {
            var total = memoryFootprint(pid: getpid()) ?? 0
            for account in accounts {
                if let pid = account.webProcessID, let f = memoryFootprint(pid: pid) { total += f }
            }
            memoryItem.title = "Memory: \(formatMegabytes(total)) (app + pages)"
        } else if menu === accountsMenu {
            menu.removeAllItems()
            for (i, account) in accounts.enumerated() {
                let title = account.unread > 0 ? "\(account.name) (\(account.unread))" : account.name
                menu.addItem(mine(title, #selector(showAccount(_:)), i < 9 ? "\(i + 1)" : "", [.command, .control], tag: i))
            }
            menu.addItem(.separator())
            menu.addItem(mine("Add Account", #selector(addAccount), "n", [.command, .shift]))
            menu.addItem(mine("Rename Current Account…", #selector(renameAccount)))
            menu.addItem(mine("Remove Current Account…", #selector(removeAccount)))
        } else if menu === statusMenu {
            menu.removeAllItems()
            if accounts.count == 1 {
                menu.addItem(mine("Show Mesh", #selector(showMain)))
            } else {
                for (i, account) in accounts.enumerated() {
                    let title = account.unread > 0 ? "\(account.name) (\(account.unread))" : account.name
                    menu.addItem(mine(title, #selector(showAccount(_:)), tag: i))
                }
            }
            menu.addItem(.separator())
            menu.addItem(mine("Mark All as Read", #selector(markAllRead)))
            menu.addItem(mine("Mute Notifications", #selector(toggleMute)))
            menu.addItem(mine("Private Mode", #selector(togglePrivateMode)))
            menu.addItem(.separator())
            menu.addItem(item("Quit Mesh", #selector(NSApplication.terminate(_:)), "q"))
        }
    }

    // MARK: Checkmarks

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        func check(_ on: Bool) { menuItem.state = on ? .on : .off }
        switch menuItem.action {
        case #selector(toggleMenuBarIcon): check(settings.showMenuBarIcon)
        case #selector(toggleDockIcon): check(settings.showDockIcon)
        case #selector(toggleOpenAtLogin): check(SMAppService.mainApp.status == .enabled)
        case #selector(toggleStartHidden): check(settings.startHidden)
        case #selector(toggleGlobalHotKey): check(settings.globalHotKey)
        case #selector(toggleMute): check(settings.muteNotifications)
        case #selector(setNotificationPreview(_:)): check(settings.notificationPreview.rawValue == menuItem.tag)
        case #selector(toggleTelemetry): check(settings.blockTelemetry)
        case #selector(toggleThrottle): check(settings.throttleWhenHidden)
        case #selector(setAutoReload(_:)): check(settings.autoReloadHours == menuItem.tag)
        case #selector(setAppearance(_:)): check(settings.appearance.rawValue == menuItem.tag)
        case #selector(toggleSidebar): check(settings.hideSidebar)
        case #selector(toggleMeshTheme): check(settings.meshTheme)
        case #selector(toggleRail): check(settings.showRail)
        case #selector(setAccent(_:)): check((menuItem.representedObject as? String) == settings.accent.rawValue)
        case #selector(togglePrivateMode): check(settings.privateMode)
        case #selector(toggleAlwaysOnTop): check(settings.alwaysOnTop)
        case #selector(showAccount(_:)): check(menuItem.tag < accounts.count && accounts[menuItem.tag] === currentAccount)
        case #selector(renameAccount): return !accounts.isEmpty
        case #selector(removeAccount): return currentAccount.id != "default"
        default: break
        }
        return true
    }
}
