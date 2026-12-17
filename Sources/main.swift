import AppKit
import ServiceManagement

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, CatViewDelegate {
    private let sizes: [(name: String, height: CGFloat)] = [("작게", 80), ("보통", 120), ("크게", 170)]
    private let defaults = UserDefaults.standard

    private var sprites: Sprites!
    private var panel: NSPanel!
    private var view: CatView!
    private var status: NSStatusItem!
    private var link: CADisplayLink?
    private var cat: Cat!
    private var world = World(minX: 0, maxX: 1, floorY: 0, ceilingY: 1, dock: nil)
    private var lastTick: CFTimeInterval = 0
    private var worldAge: CFTimeInterval = .infinity
    private var floatTimer: CFTimeInterval = 0
    private var press: CGPoint?
    private var lastPose: Pose?
    private var lastFacing: CGFloat = 0
    private var slow: Bool?
    private var carried: CFTimeInterval = 0      // 창을 따라 움직이는 중이면 0보다 크다

    private let breakChoices: [(name: String, minutes: Double)] = [("끄기", 0), ("30분마다", 30), ("1시간마다", 60), ("1시간 30분마다", 90), ("2시간마다", 120)]
    private var rest: BreakTimer!
    private var restAge: CFTimeInterval = 0
    private let bubble = Bubble()
    private let dot = LaserDot()
    private var laserOn = false

    private var cell: CGFloat { cat.height * Sprites.cellRatio }

    func applicationDidFinishLaunching(_ n: Notification) {
        guard let s = Sprites() else {
            let a = NSAlert(); a.messageText = "고양이 그림을 찾을 수 없습니다."; a.informativeText = "build.sh로 앱을 다시 만들어 주세요."
            a.runModal(); NSApp.terminate(nil); return
        }
        sprites = s
        defaults.register(defaults: ["height": 120.0, "follow": false, "climb": true, "rhythm": true, "breakMinutes": 60.0])

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let h = CGFloat(defaults.double(forKey: "height"))
        world = readWorld(screen, cat: h)
        let x = CGFloat.random(in: screen.frame.minX + h * 2 ... screen.frame.maxX - h * 2)
        cat = Cat(height: h, pos: CGPoint(x: x, y: world.ground(at: x)))
        cat.followsCursor = defaults.bool(forKey: "follow")

        panel = overlayPanel(CGSize(width: cell, height: cell), level: .statusBar)      // Dock보다 위
        panel.ignoresMouseEvents = true
        view = CatView(frame: CGRect(x: 0, y: 0, width: cell, height: cell))
        view.delegate = self
        panel.contentView = view
        applyHeight(h)
        panel.orderFrontRegardless()

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "바닥 고양이")
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "바닥 고양이")
        let m = NSMenu(); m.delegate = self
        status.menu = m

        updateHabits()
        rest = BreakTimer(limit: defaults.double(forKey: "breakMinutes") * 60)
        bubble.onLater = { [weak self] in self?.rest.snooze(600); self?.endBreakNotice() }
        bubble.onRest = { [weak self] in self?.rest.reset(); self?.endBreakNotice() }

        // 확인용: --do sleep 처럼 첫 행동을 지정. 알림 간격은 -breakMinutes 0.1 처럼 줄 수 있다.
        let args = CommandLine.arguments
        if args.contains("--laser") { toggleLaser() }
        if let i = args.firstIndex(of: "--do"), i + 1 < args.count, let a = Action(rawValue: args[i + 1]) { cat.perform(a, in: world) }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        startLink()
    }

    // MARK: 프레임

    private func startLink() {
        link?.invalidate()
        lastTick = 0; slow = nil
        link = view.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)                      // 메뉴가 열려 있어도 움직인다
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = lastTick == 0 ? 0 : min(now - lastTick, 0.1)
        lastTick = now

        let mouse = NSEvent.mouseLocation
        worldAge += dt
        carried = max(0, carried - dt)
        if worldAge > 0.5 || cat.action == .held || cat.perch != nil { refreshWorld(screenForCat(mouse)) }
        checkBreak(dt)
        cat.laser = laserOn ? mouse : nil
        if laserOn { dot.move(to: mouse) }

        if cat.action == .held {
            cat.carry(to: CGPoint(x: mouse.x, y: mouse.y - cat.height * Cat.scruff), dt: dt)
        }
        cat.step(dt: dt, world: world, cursor: mouse)
        render()
        updateHitTest(mouse)
        emitFloats(dt)
        updateBubble()

        // 가만히 있을 때는 느리게 돌려 전력을 아낀다.
        let idle = !cat.isMoving && carried == 0
        if idle != slow {
            slow = idle
            l.preferredFrameRateRange = idle ? CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
                                             : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
    }

    private func render() {
        let k = panel.screen?.backingScaleFactor ?? 1, at = cat.drawPos
        panel.setFrameOrigin(CGPoint(x: ((at.x - cell / 2) * k).rounded() / k, y: ((at.y - cell * Self.footMargin) * k).rounded() / k))
        let p = cat.pose
        if p != lastPose || cat.facing != lastFacing {
            let still: Set = ["sit", "groom", "sleep", "stretch", "walk", "land", "rise", "turn", "stalk", "swat"]
            let fade = p.sheet != lastPose?.sheet ? still.contains(p.sheet) && still.contains(lastPose?.sheet ?? "") : ["groom", "stretch", "turn"].contains(p.sheet)
            view.show(sprites.image(p), facing: cat.facing, fade: fade && (cat.facing == lastFacing || p.sheet == "turn"))
            lastPose = p; lastFacing = cat.facing
        }
    }
    /// 그림 칸 아래에서 발바닥까지의 여백 비율(art/build.py 와 같은 값).
    private static let footMargin: CGFloat = 0.03

    /// 고양이 몸 위에서만 클릭을 받고, 빈 곳은 아래 앱으로 통과시킨다.
    private func updateHitTest(_ mouse: CGPoint) {
        guard press == nil else { return }
        let f = panel.frame
        var u = (mouse.x - f.minX) / f.width
        if cat.facing < 0 { u = 1 - u }
        let hit = sprites.isOpaque(cat.pose, u: u, v: (mouse.y - f.minY) / f.height)
        if panel.ignoresMouseEvents == hit { panel.ignoresMouseEvents = !hit }
    }

    private func emitFloats(_ dt: CFTimeInterval) {
        floatTimer -= dt
        guard floatTimer <= 0 else { return }
        let h = cat.height
        switch cat.action {
        case .pet:
            floatTimer = 0.35
            view.float("♥", color: .systemPink, size: h * 0.16,
                       from: CGPoint(x: cell / 2 + (cat.facing * 0.3 + .random(in: -0.25...0.25)) * h, y: h * 0.98), duration: 1)
        case .chomp where cat.pose.frame == 8:
            floatTimer = Cat.chompBeat * 0.9
            view.float("쩝", color: .systemOrange, size: h * 0.13,
                       from: CGPoint(x: cell / 2 + cat.facing * h * 0.72, y: h * .random(in: 0.5...0.66)), duration: 0.7)
        case .sleep:
            floatTimer = 1.6
            view.float("z", color: .systemIndigo, size: h * 0.15,
                       from: CGPoint(x: cell / 2 + cat.facing * h * 0.32, y: h * 0.5), duration: 1.8)
        default:
            floatTimer = 0
        }
    }

    // MARK: 화면

    private func screenForCat(_ mouse: CGPoint) -> NSScreen {
        let p = cat.action == .held ? mouse : CGPoint(x: cat.pos.x, y: cat.pos.y + 1)
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }
            ?? NSScreen.screens.first { $0.frame.minX <= world.minX && $0.frame.maxX >= world.maxX && $0.frame.minY == world.floorY }
            ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func readWorld(_ s: NSScreen, cat h: CGFloat) -> World {
        let list = Desktop.windowList()
        return World(minX: s.frame.minX, maxX: s.frame.maxX, floorY: s.frame.minY, ceilingY: s.frame.maxY, dock: Desktop.dock(on: s, list),
                     perches: defaults.bool(forKey: "climb") ? Desktop.perches(on: s, list, cat: h) : [])
    }

    private func refreshWorld(_ s: NSScreen) {
        worldAge = 0
        let new = readWorld(s, cat: cat.height), before = cat.pos
        cat.ride(from: world, to: new)
        if cat.pos != before { carried = 1 }
        world = new
    }

    // MARK: 하루 리듬, 쉬는 시간, 레이저

    private func updateHabits() {
        cat.habits = defaults.bool(forKey: "rhythm") ? .at(hour: Calendar.current.component(.hour, from: Date())) : .plain
    }

    private func checkBreak(_ dt: CFTimeInterval) {
        restAge += dt
        guard restAge > 2 else { return }
        restAge = 0
        updateHabits()
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        switch rest.tick(idle: idle) {
        case .due: cat.summon(to: (world.minX + world.maxX) / 2)
        case .rested: endBreakNotice()
        case nil: break
        }
    }

    private func endBreakNotice() { bubble.hide(); cat.dismiss() }

    /// 고양이가 자리를 잡고 쳐다보는 동안에만 말풍선을 띄운다.
    private func updateBubble() {
        let want = cat.action == .stare && cat.isSummoned
        guard want != bubble.isVisible else { return }
        guard want else { bubble.hide(); return }
        let minutes = Int(rest.worked / 60), h = cat.height
        let time = minutes >= 60 ? "\(minutes / 60)시간" + (minutes % 60 > 0 ? " \(minutes % 60)분" : "") : "\(max(1, minutes))분"
        bubble.show("\(time)째 일하고 있어.\n잠깐 쉬었다 하자!", at: CGPoint(x: cat.pos.x + cat.facing * h * 0.3, y: cat.pos.y + h * 1.06))
    }

    @objc private func toggleLaser() {
        laserOn.toggle()
        cat.interrupt()
        if laserOn { dot.move(to: NSEvent.mouseLocation); dot.show() } else { dot.hide() }
    }
    @objc private func toggleClimb() { defaults.set(!defaults.bool(forKey: "climb"), forKey: "climb"); worldAge = .infinity }
    @objc private func toggleRhythm() { defaults.set(!defaults.bool(forKey: "rhythm"), forKey: "rhythm"); updateHabits() }
    @objc private func setBreak(_ i: NSMenuItem) {
        guard let m = i.representedObject as? Double else { return }
        defaults.set(m, forKey: "breakMinutes")
        rest.limit = m * 60
        rest.reset()
        endBreakNotice()
    }

    @objc private func screensChanged() {
        guard let s = panel.screen ?? NSScreen.main else { return }
        refreshWorld(s)
        applyHeight(cat.height)
        startLink()
    }

    private func applyHeight(_ h: CGFloat) {
        cat.height = h
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        sprites.prepare(pixels: Int((cell * scale).rounded()))
        panel.setContentSize(CGSize(width: cell, height: cell))
        lastPose = nil
        render()
    }

    // MARK: 마우스

    func catPressed(at p: CGPoint) { press = p }

    func catDragged(to p: CGPoint) {
        guard let s = press, cat.action != .held, hypot(p.x - s.x, p.y - s.y) > 5 else { return }
        cat.pickUp()
    }

    func catReleased() {
        if cat.action == .held { cat.drop() } else if press != nil { floatTimer = 0; cat.pet() }
        press = nil
    }

    // MARK: 메뉴

    func catMenu() -> NSMenu { let m = NSMenu(); menuNeedsUpdate(m); return m }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ title: String, _ sel: Selector, on: Bool = false, key: String = "", obj: Any? = nil, to menu: NSMenu) {
            let i = menu.addItem(withTitle: title, action: sel, keyEquivalent: key)
            i.target = self; i.state = on ? .on : .off; i.representedObject = obj
        }
        add(panel.isVisible ? "고양이 숨기기" : "고양이 보이기", #selector(toggleVisible), to: m)
        add("커서 따라오기", #selector(toggleFollow), on: cat.followsCursor, to: m)
        add("레이저 놀이", #selector(toggleLaser), on: laserOn, to: m)
        add("창 위로 올라가기", #selector(toggleClimb), on: defaults.bool(forKey: "climb"), to: m)
        add("하루 리듬 따르기", #selector(toggleRhythm), on: defaults.bool(forKey: "rhythm"), to: m)
        let breaks = NSMenu()
        for b in breakChoices { add(b.name, #selector(setBreak(_:)), on: b.minutes == defaults.double(forKey: "breakMinutes"), obj: b.minutes, to: breaks) }
        m.addItem(withTitle: "쉬는 시간 알림", action: nil, keyEquivalent: "").submenu = breaks
        m.addItem(.separator())

        let actions = NSMenu()
        for (t, a) in [("산책", Action.walk), ("우다다", .run), (cat.perch == nil ? "창에 올라가기" : "창에서 내려오기", .climb), ("쩝쩝", .chomp), ("그루밍", .groom), ("기지개", .stretch), ("낮잠", .sleep)] {
            add(t, #selector(doAction(_:)), obj: a.rawValue, to: actions)
        }
        m.addItem(withTitle: "시키기", action: nil, keyEquivalent: "").submenu = actions
        let size = NSMenu()
        for s in sizes { add(s.name, #selector(setSize(_:)), on: s.height == cat.height, obj: s.height, to: size) }
        m.addItem(withTitle: "크기", action: nil, keyEquivalent: "").submenu = size

        m.addItem(.separator())
        add("로그인할 때 실행", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled, to: m)
        add("종료", #selector(quit), key: "q", to: m)
    }

    @objc private func toggleVisible() {
        if panel.isVisible { if laserOn { toggleLaser() }; endBreakNotice(); link?.invalidate(); link = nil; panel.orderOut(nil) } else { panel.orderFrontRegardless(); startLink() }
    }
    @objc private func toggleFollow() {
        cat.followsCursor.toggle()
        defaults.set(cat.followsCursor, forKey: "follow")
    }
    @objc private func doAction(_ i: NSMenuItem) {
        guard let r = i.representedObject as? String, let a = Action(rawValue: r) else { return }
        cat.perform(a, in: world)
    }
    @objc private func setSize(_ i: NSMenuItem) {
        guard let h = i.representedObject as? CGFloat else { return }
        defaults.set(Double(h), forKey: "height")
        applyHeight(h)
    }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "로그인 항목을 바꾸지 못했습니다."; a.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true); a.runModal()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
