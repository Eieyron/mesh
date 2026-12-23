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
    private let markReadButton = NSButton()
    var onMarkAllRead: (() -> Void)?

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

        let symbol = NSImage(systemSymbolName: "checkmark.bubble", accessibilityDescription: "Mark All as Read")
            ?? NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "Mark All as Read")
        markReadButton.image = symbol?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        markReadButton.isBordered = false
        markReadButton.bezelStyle = .regularSquare
        markReadButton.imagePosition = .imageOnly
        markReadButton.toolTip = "Mark All as Read (⇧⌘R)"
        markReadButton.target = self
        markReadButton.action = #selector(markAllRead)
        markReadButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(markReadButton)

        // Centred, and truncated if the window is narrow.
        let centred = stack.centerXAnchor.constraint(equalTo: centerXAnchor)
        centred.priority = .defaultHigh
        NSLayoutConstraint.activate([
            centred,
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 84), // clear of traffic lights
            stack.trailingAnchor.constraint(lessThanOrEqualTo: markReadButton.leadingAnchor, constant: -12),
            markReadButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            markReadButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            markReadButton.widthAnchor.constraint(equalToConstant: 26),
            markReadButton.heightAnchor.constraint(equalToConstant: 22),
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func markAllRead() { onMarkAllRead?() }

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
        markReadButton.contentTintColor = Palette.secondaryText
        needsDisplay = true
    }

    func set(title: String, subtitle: String) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
    }
}

/// Window content: title bar on top, web view filling the rest.
final class MeshContentView: NSView {
    let titleBar = TitleBarView()

    init(webView: NSView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 1100, height: 800))
        for v in [webView, titleBar] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleBar.heightAnchor.constraint(equalToConstant: TitleBarView.height),
            webView.topAnchor.constraint(equalTo: titleBar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}
