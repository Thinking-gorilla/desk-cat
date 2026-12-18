import AppKit

/// 클릭을 방해하지 않고 떠 있는 투명 창.
func overlayPanel(_ size: CGSize, level: NSWindow.Level) -> NSPanel {
    let p = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.hidesOnDeactivate = false
    p.becomesKeyOnlyIfNeeded = true
    p.level = level
    p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    return p
}

/// 커서를 따라다니는 레이저 점.
final class LaserDot {
    private let size: CGFloat = 34
    private let panel: NSPanel

    init() {
        panel = overlayPanel(CGSize(width: size, height: size), level: .screenSaver)
        panel.ignoresMouseEvents = true
        let v = NSView(frame: CGRect(x: 0, y: 0, width: size, height: size)); v.wantsLayer = true
        let g = CAGradientLayer()
        g.type = .radial
        g.frame = v.bounds
        g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
        g.colors = [NSColor.white, NSColor(red: 1, green: 0.16, blue: 0.16, alpha: 1), NSColor(red: 1, green: 0, blue: 0, alpha: 0.35), NSColor(red: 1, green: 0, blue: 0, alpha: 0)].map(\.cgColor)
        g.locations = [0, 0.2, 0.36, 1]
        v.layer?.addSublayer(g)
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1; pulse.toValue = 0.75; pulse.duration = 0.12; pulse.autoreverses = true; pulse.repeatCount = .infinity
        g.add(pulse, forKey: "pulse")
        panel.contentView = v
    }

    func move(to p: CGPoint) { panel.setFrameOrigin(CGPoint(x: p.x - size / 2, y: p.y - size / 2)) }
    func show() { panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }
}

/// 다른 앱을 쓰는 중에도 첫 클릭에 바로 눌리는 버튼.
private final class BubbleButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 고양이 머리 위 말풍선. 제목과 설명, 버튼 두 개.
final class Bubble: NSView {
    private let panel: NSPanel
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let left = BubbleButton(), right = BubbleButton()
    private let tail: CGFloat = 12
    var onLeft: () -> Void = {}
    var onRight: () -> Void = {}
    var isVisible: Bool { panel.isVisible }

    init() {
        let size = CGSize(width: 290, height: 122)
        panel = overlayPanel(size, level: .statusBar)
        super.init(frame: CGRect(origin: .zero, size: size))
        panel.hasShadow = true
        panel.contentView = self

        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.frame = CGRect(x: 14, y: tail + 82, width: size.width - 28, height: 19)
        detail.font = .systemFont(ofSize: 12.5)
        detail.maximumNumberOfLines = 2
        detail.lineBreakMode = .byWordWrapping
        detail.cell?.truncatesLastVisibleLine = true
        detail.frame = CGRect(x: 14, y: tail + 45, width: size.width - 28, height: 34)
        for l in [title, detail] { l.alignment = .center; addSubview(l) }
        title.lineBreakMode = .byTruncatingTail
        for (i, b) in [left, right].enumerated() {
            b.bezelStyle = .push
            b.target = self
            b.action = i == 0 ? #selector(leftPressed) : #selector(rightPressed)
            b.frame = CGRect(x: 16 + CGFloat(i) * 133, y: tail + 8, width: 125, height: 30)
            addSubview(b)
        }
        right.bezelColor = .controlAccentColor
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ r: NSRect) {
        let box = CGRect(x: 0.5, y: tail, width: bounds.width - 1, height: bounds.height - tail - 0.5)
        let p = NSBezierPath(roundedRect: box, xRadius: 16, yRadius: 16)
        let t = NSBezierPath()
        t.move(to: CGPoint(x: bounds.midX - 11, y: tail + 1)); t.line(to: CGPoint(x: bounds.midX, y: 0)); t.line(to: CGPoint(x: bounds.midX + 11, y: tail + 1)); t.close()
        NSColor.windowBackgroundColor.setFill()
        p.fill(); t.fill()
    }

    /// p: 말풍선 꼬리 끝이 가리킬 자리
    func show(_ text: String, _ more: String, buttons: (String, String), at p: CGPoint) {
        title.stringValue = text; detail.stringValue = more
        left.title = buttons.0; right.title = buttons.1
        panel.setFrameOrigin(CGPoint(x: (p.x - bounds.width / 2).rounded(), y: p.y.rounded()))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
    }
    func hide() { panel.orderOut(nil) }

    @objc private func leftPressed() { onLeft() }
    @objc private func rightPressed() { onRight() }
}
