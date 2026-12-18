import AppKit

enum CatStyle: String, CaseIterable {
    case realistic, animated, scout
    case tangerine, ink, moss, cobalt, peach

    var title: String {
        switch self {
        case .realistic: return "실사풍"
        case .animated: return "애니메이션풍"
        case .scout: return "꼬마 탐험가"
        case .tangerine: return "귤떡"
        case .ink: return "먹물"
        case .moss: return "이끼"
        case .cobalt: return "파랑 네모"
        case .peach: return "복숭아"
        }
    }
}

/// 선택한 외형의 그림을 읽어 화면 배율에 맞는 크기로 만들어 둔다.
final class Sprites {
    /// 그림 한 칸의 한 변 = 서 있는 키 × cellRatio. art/build.py 의 값과 같아야 한다.
    static let cellRatio: CGFloat = 1.9

    private static let frameCounts = [
        "walk": Cat.walkFrames, "sleep": Cat.breathFrames, "doze": 1, "sit": 11, "run": 4, "groom": 4,
        "stretch": 5, "rise": 1, "turn": 2, "stalk": 8, "swat": 1, "held": 12, "fall": 1, "land": 1,
        "ear": 3, "sniff": 4, "roll": 3, "chase": 2, "peek": 2,
    ]

    let style: CatStyle
    private var source: [String: CGImage] = [:]
    private var scaled: [String: CGImage] = [:]
    private var masks: [String: [UInt8]] = [:]
    private var pixels = 0

    init?(style: CatStyle) {
        self.style = style
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("cat-styles", isDirectory: true)
            .appendingPathComponent(style.rawValue, isDirectory: true) else { return nil }
        for (sheet, count) in Self.frameCounts {
            for frame in 0..<count {
                let key = "\(sheet)_\(frame)"
                let file = dir.appendingPathComponent("\(key).png")
                guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
                source[key] = img
            }
        }
    }

    func prepare(pixels n: Int) {
        guard n != pixels, n > 0 else { return }
        pixels = n
        for (key, img) in source {
            guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            scaled[key] = ctx.makeImage()
            if let p = ctx.data?.assumingMemoryBound(to: UInt8.self) {
                masks[key] = (0..<n * n).map { p[$0 * 4 + 3] }
            }
        }
    }

    func image(_ p: Pose) -> CGImage? { scaled["\(p.sheet)_\(p.frame)"] }

    /// u, v: 칸 안의 위치(0~1, 왼쪽 아래 원점). 고양이 몸 위인지 알려준다.
    func isOpaque(_ p: Pose, u: CGFloat, v: CGFloat) -> Bool {
        guard (0..<1).contains(u), (0..<1).contains(v), let m = masks["\(p.sheet)_\(p.frame)"] else { return false }
        let x = Int(u * CGFloat(pixels)), y = Int((1 - v) * CGFloat(pixels))
        return y < pixels && m[y * pixels + x] > 40
    }
}

@MainActor protocol CatViewDelegate: AnyObject {
    func catPressed(at p: CGPoint)
    func catDragged(to p: CGPoint)
    func catReleased()
    func catMenu() -> NSMenu
}

final class CatView: NSView {
    weak var delegate: CatViewDelegate?
    private let body = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.addSublayer(body)
        body.magnificationFilter = .linear
        layoutBody()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); layoutBody() }

    private func layoutBody() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        body.bounds = CGRect(origin: .zero, size: bounds.size)
        body.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    /// 연속 자세 사이를 지정한 시간만큼 짧게 겹쳐 넘긴다.
    func show(_ image: CGImage?, facing: CGFloat, fade: CFTimeInterval, refresh: Bool = false) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if refresh || (fade == 0 && facing != body.transform.m11) {
            body.removeAnimation(forKey: "fade")
        } else if fade > 0 {
            let t = CATransition(); t.type = .fade; t.duration = fade
            body.add(t, forKey: "fade")
        }
        body.contents = image
        body.transform = CATransform3DMakeScale(facing, 1, 1)
        CATransaction.commit()
    }

    /// 머리 위로 떠오르는 작은 글자(♥, z).
    func float(_ text: String, color: NSColor, size: CGFloat, from p: CGPoint, duration: CFTimeInterval) {
        let t = CATextLayer()
        t.string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .heavy),
            .foregroundColor: color,
            .strokeColor: NSColor.white, .strokeWidth: -6,
        ])
        t.contentsScale = window?.backingScaleFactor ?? 2
        t.alignmentMode = .center
        t.frame = CGRect(x: p.x - size, y: p.y, width: size * 2, height: size * 1.4)
        t.opacity = 0
        layer?.addSublayer(t)

        let dx = CGFloat.random(in: -0.6...0.6) * size
        let move = CABasicAnimation(keyPath: "position")
        move.toValue = CGPoint(x: t.position.x + dx, y: min(t.position.y + size * 1.8, bounds.maxY - size * 0.7))
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.2, 0.6, 1]
        let g = CAAnimationGroup()
        g.animations = [move, fade]; g.duration = duration
        CATransaction.begin()
        CATransaction.setCompletionBlock { t.removeFromSuperlayer() }
        t.add(g, forKey: "float")
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { delegate?.catPressed(at: NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { delegate?.catDragged(to: NSEvent.mouseLocation) }
    override func mouseUp(with event: NSEvent) { delegate?.catReleased() }
    override func menu(for event: NSEvent) -> NSMenu? { delegate?.catMenu() }
}
