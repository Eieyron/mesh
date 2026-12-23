import Cocoa

/// Native colours matching the page theme in Scripts.themeCSS.
enum Palette {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        }
    }

    static let background = dynamic(0xFAF9F5, 0x262624)
    static let sidebar = dynamic(0xF3F1EB, 0x1E1E1C)
    static let hover = NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 0, alpha: 0.05)
    }
    static let border = dynamic(0xE7E4DA, 0x3A3935)
    static let text = dynamic(0x1F1E1C, 0xF4F3EE)
    static let secondaryText = dynamic(0x6F6D66, 0xA8A59C)
    static var accent: NSColor {
        let a = Settings.shared.accent
        return dynamic(a.light.value, a.dark.value)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The slim bar across the top of the window: traffic lights on the left,
/// the open chat's name in the middle.
final class TitleBarView: NSView {
    static let height: CGFloat = 38

    private let titleLabel = NSTextField(labelWithString: "Mesh")
    private let subtitleLabel = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [titleLabel, subtitleLabel])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .firstBaseline
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        // Centred, and truncated if the window is narrow.
        let centred = stack.centerXAnchor.constraint(equalTo: centerXAnchor)
        centred.priority = .defaultHigh
        NSLayoutConstraint.activate([
            centred,
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 84), // clear of traffic lights
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -56), // room for the toolbar button
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func draw(_ dirtyRect: NSRect) {
        // Hairline under the bar.
        Palette.border.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Palette.background.cgColor
        }
        titleLabel.textColor = Palette.text
        subtitleLabel.textColor = Palette.secondaryText
        needsDisplay = true
    }

    func set(title: String, subtitle: String) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
    }
}

enum Section: String, CaseIterable {
    case chats, marketplace, requests, archived

    var title: String {
        switch self {
        case .chats: return "Chats"
        case .marketplace: return "Marketplace"
        case .requests: return "Message Requests"
        case .archived: return "Archived Chats"
        }
    }

    var symbols: [String] {
        switch self {
        case .chats: return ["message.fill", "bubble.left.fill"]
        case .marketplace: return ["storefront.fill", "storefront", "bag.fill"]
        case .requests: return ["bubble.left.and.bubble.right.fill", "tray.fill"]
        case .archived: return ["archivebox.fill", "archivebox"]
        }
    }
}

/// A square icon button for the rail, with a soft highlight when selected.
final class RailButton: NSButton {
    var isSelectedItem = false { didSet { updateColors() } }
    private var hovering = false { didSet { updateColors() } }

    init(symbols: [String], tooltip: String, size: CGFloat = 17) {
        super.init(frame: .zero)
        let image = symbols.lazy.compactMap { NSImage(systemSymbolName: $0, accessibilityDescription: tooltip) }.first
        self.image = image?.withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .regularSquare
        toolTip = tooltip
        setAccessibilityLabel(tooltip)
        wantsLayer = true
        layer?.cornerRadius = 9
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 38), heightAnchor.constraint(equalToConstant: 38)])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelectedItem {
                layer?.backgroundColor = Palette.accent.withAlphaComponent(0.18).cgColor
            } else if hovering {
                layer?.backgroundColor = Palette.hover.cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
        contentTintColor = isSelectedItem ? Palette.accent : Palette.secondaryText
    }
}

/// The slim column on the far left, like Caprine's: sections on top, profile and sidebar toggle at the bottom.
final class RailView: NSView {
    static let width: CGFloat = 58

    var onSection: ((Section) -> Void)?
    var onProfile: (() -> Void)?
    var onToggleChatList: (() -> Void)?
    private var buttons: [Section: RailButton] = [:]
    private let divider = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        let top = NSStackView()
        top.orientation = .vertical
        top.spacing = 6
        for section in Section.allCases {
            let b = RailButton(symbols: section.symbols, tooltip: section.title)
            b.target = self
            b.action = #selector(sectionClicked(_:))
            b.tag = Section.allCases.firstIndex(of: section)!
            buttons[section] = b
            top.addArrangedSubview(b)
        }
        divider.wantsLayer = true
        divider.translatesAutoresizingMaskIntoConstraints = false
        top.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalToConstant: 26).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        top.setCustomSpacing(10, after: buttons[.archived]!)

        let profile = RailButton(symbols: ["person.crop.circle.fill", "person.circle"], tooltip: "Settings, Help and More", size: 20)
        profile.target = self
        profile.action = #selector(profileClicked)
        let toggle = RailButton(symbols: ["sidebar.left"], tooltip: "Show/Hide Chat List (⇧⌘S)")
        toggle.target = self
        toggle.action = #selector(toggleClicked)

        let bottom = NSStackView(views: [profile, toggle])
        bottom.orientation = .vertical
        bottom.spacing = 6

        for v in [top, bottom] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            top.centerXAnchor.constraint(equalTo: centerXAnchor),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            bottom.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
        select(.chats)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func select(_ section: Section) {
        for (s, b) in buttons { b.isSelectedItem = s == section }
    }

    @objc private func sectionClicked(_ sender: NSButton) {
        let section = Section.allCases[sender.tag]
        select(section)
        onSection?(section)
    }

    @objc private func profileClicked() { onProfile?() }
    @objc private func toggleClicked() { onToggleChatList?() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func draw(_ dirtyRect: NSRect) {
        Palette.border.setFill()
        NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill()
    }

    func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Palette.sidebar.cgColor
            divider.layer?.backgroundColor = Palette.border.cgColor
        }
        buttons.values.forEach { $0.updateColors() }
        needsDisplay = true
    }
}

/// Window content: title bar on top, rail on the left, web view filling the rest.
final class MeshContentView: NSView {
    let titleBar = TitleBarView()
    let rail = RailView()
    private var railWidth: NSLayoutConstraint!

    init(webView: NSView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 1100, height: 800))
        for v in [webView, rail, titleBar] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        railWidth = rail.widthAnchor.constraint(equalToConstant: RailView.width)
        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleBar.heightAnchor.constraint(equalToConstant: TitleBarView.height),
            rail.topAnchor.constraint(equalTo: titleBar.bottomAnchor),
            rail.leadingAnchor.constraint(equalTo: leadingAnchor),
            rail.bottomAnchor.constraint(equalTo: bottomAnchor),
            railWidth,
            webView.topAnchor.constraint(equalTo: titleBar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: rail.trailingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setRailVisible(_ visible: Bool) {
        rail.isHidden = !visible
        railWidth.constant = visible ? RailView.width : 0
    }
}
