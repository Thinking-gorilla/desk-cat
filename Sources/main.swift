import AppKit
import ServiceManagement

@MainActor final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, CatViewDelegate {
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
    private enum Notice { case rest, work }
    private var notice: Notice?
    private let work = WorkWatcher()
    private let workSettings = WorkSettingsWindow()
    private var workDue: Date?                   // 새 업무를 알릴 시각
    private let bubble = Bubble()
    private let dot = LaserDot()
    private var laserOn = false

    private var cell: CGFloat { cat.height * Sprites.cellRatio }

    func applicationDidFinishLaunching(_ n: Notification) {
        defaults.register(defaults: ["height": 120.0, "follow": false, "climb": true, "rhythm": true, "breakMinutes": 60.0,
                                     "catStyle": CatStyle.realistic.rawValue])
        let preferred = CatStyle(rawValue: defaults.string(forKey: "catStyle") ?? "") ?? .realistic
        guard let s = Sprites(style: preferred) ?? CatStyle.allCases.lazy.filter({ $0 != preferred }).compactMap({ Sprites(style: $0) }).first else {
            let a = NSAlert(); a.messageText = "고양이 그림을 찾을 수 없습니다."; a.informativeText = "build.sh로 앱을 다시 만들어 주세요."
            a.runModal(); NSApp.terminate(nil); return
        }
        sprites = s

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

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "바닥 고양이")
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "바닥 고양이")
        let m = NSMenu(); m.delegate = self
        status.button?.imagePosition = .imageLeading
        status.menu = m

        updateHabits()
        rest = BreakTimer(limit: defaults.double(forKey: "breakMinutes") * 60)
        bubble.onLeft = { [weak self] in self?.bubbleLeft() }
        bubble.onRight = { [weak self] in self?.bubbleRight() }
        work.onChange = { [weak self] in self?.workChanged(arrived: $0) }
        work.start()
        NSApp.mainMenu = editMenu()

        // 확인용: --do sleep 처럼 첫 행동을 지정. 알림 간격은 -breakMinutes 0.1 처럼 줄 수 있다.
        let args = CommandLine.arguments
        if args.contains("--laser") { toggleLaser() }
        if args.contains("--work-settings") { showWorkSettings() }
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
        checkNotices(dt)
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
        let p = cat.pose, facing = cat.poseFacing
        if p != lastPose || facing != lastFacing {
            view.show(sprites.image(p), facing: facing, fade: poseFade(from: lastPose, to: p), refresh: lastPose == nil)
            lastPose = p; lastFacing = facing
        }
    }

    private func poseFade(from old: Pose?, to new: Pose) -> CFTimeInterval {
        guard let old else { return 0 }
        if old.sheet != new.sheet {
            // 드래그와 공중 자세는 입력과 이동에 바로 맞춰 준다.
            if [.held, .fall, .hop].contains(cat.action) { return 0 }
            if old.sheet == "walk" && new.sheet == "run" || old.sheet == "run" && new.sheet == "walk" { return 0 }
            if old.sheet == "doze" || new.sheet == "doze" { return 0.16 }
            return cat.isMoving ? 0.085 : 0.14
        }
        switch new.sheet {
        case "sleep": return 0.16
        case "groom", "stretch", "roll": return 0.11
        case "turn", "chase", "peek": return 0.07
        case "sit" where [0, 3, 5, 6, 7].contains(old.frame) && [0, 3, 5, 6, 7].contains(new.frame): return 0.12
        default: return 0
        }
    }
    /// 그림 칸 아래에서 발바닥까지의 여백 비율(art/build.py 와 같은 값).
    private static let footMargin: CGFloat = 0.03

    /// 고양이 몸 위에서만 클릭을 받고, 빈 곳은 아래 앱으로 통과시킨다.
    private func updateHitTest(_ mouse: CGPoint) {
        guard press == nil else { return }
        let f = panel.frame
        var u = (mouse.x - f.minX) / f.width
        if cat.poseFacing < 0 { u = 1 - u }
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
        case .sleep where cat.isAsleep:
            floatTimer = 1.6
            view.float("z", color: .systemIndigo, size: h * 0.15,
                       from: CGPoint(x: cell / 2 + cat.facing * h * 0.38, y: h * 0.71), duration: 1.8)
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

    /// 2초마다: 일한 시간을 재고, 알릴 것이 있으면 고양이를 부른다.
    private func checkNotices(_ dt: CFTimeInterval) {
        restAge += dt
        guard restAge > 2 else { return }
        restAge = 0
        updateHabits()
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if rest.tick(idle: idle) == .rested, notice == .rest { endNotice() }
        if notice == .work, work.inbox.unread.isEmpty { endNotice() }
        guard notice == nil else { return }
        if rest.isDue { notice = .rest } else if let t = workDue, t <= Date(), !work.inbox.unread.isEmpty { notice = .work }
        if notice != nil { cat.summon(to: (world.minX + world.maxX) / 2) }
    }

    private func endNotice() { notice = nil; bubble.hide(); cat.dismiss() }

    /// 고양이가 자리를 잡고 쳐다보는 동안에만 말풍선을 띄운다.
    private func updateBubble() {
        let want = cat.action == .stare && notice != nil
        guard want != bubble.isVisible else { return }
        guard want else { bubble.hide(); return }
        let h = cat.height, at = CGPoint(x: cat.pos.x + cat.facing * h * 0.3, y: cat.pos.y + h * 1.06)
        if notice == .rest {
            let minutes = Int(rest.worked / 60)
            let time = minutes >= 60 ? "\(minutes / 60)시간" + (minutes % 60 > 0 ? " \(minutes % 60)분" : "") : "\(max(1, minutes))분"
            bubble.show("\(time)째 일하고 있어.", "잠깐 쉬었다 하자!", buttons: ("10분 뒤에", "쉬러 갈게"), at: at)
        } else if let first = work.inbox.unread.last {
            let n = work.inbox.unread.count, name = defaults.bool(forKey: "hideTitles") ? "\(first.source.rawValue)에서 확인해 줘" : "[\(first.note)] \(first.key) \(first.title)"
            bubble.show(n == 1 ? "새 업무가 왔어!" : "새 업무가 \(n)건 왔어!", name, buttons: ("30분 뒤에", n == 1 ? "열어보기" : "골라서 열기"), at: at)
        }
    }

    private func bubbleLeft() {
        if notice == .rest { rest.snooze(600) } else { workDue = Date().addingTimeInterval(1800) }
        endNotice()
    }

    private func bubbleRight() {
        if notice == .rest { rest.reset(); endNotice(); return }
        let items = work.inbox.unread
        if items.count == 1 { open(items[0]) } else {
            let m = NSMenu(); fillWork(m)
            m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        workDue = nil
        endNotice()
    }

    private func workChanged(arrived: Bool) {
        if arrived { workDue = Date() }
        if notice == .work { bubble.hide() }                        // 다음 프레임에 새 내용으로 다시 뜬다
        let n = work.inbox.unread.count
        status.button?.title = n > 0 ? " \(n)" : ""
    }

    private func open(_ i: WorkItem) { NSWorkspace.shared.open(i.url); work.read(i) }
    @objc private func openWork(_ i: NSMenuItem) { if let b = i.representedObject as? WorkItem { open(b) } }
    @objc private func readAllWork() { work.readAll() }
    @objc private func checkWork() { work.check() }
    @objc private func showWorkSettings() { workSettings.show(work) }

    private func fillWork(_ m: NSMenu) {
        func add(_ t: String, _ sel: Selector?, _ obj: Any? = nil) {
            let i = m.addItem(withTitle: t, action: sel, keyEquivalent: ""); i.target = self; i.representedObject = obj
        }
        for i in work.inbox.unread.reversed() {
            let t = "[\(i.note)] \(i.key) \(i.title)"
            add(t.count > 60 ? t.prefix(60) + "…" : t, #selector(openWork(_:)), i)
        }
        if work.inbox.unread.isEmpty { add("새 업무 없음", nil) } else { m.addItem(.separator()); add("모두 확인함", #selector(readAllWork)) }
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
        if notice == .rest { endNotice() }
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

    /// 메뉴 막대 앱에는 편집 메뉴가 없어 설정 창에서 ⌘V가 듣지 않는다. 보이지 않는 편집 메뉴를 달아 둔다.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: "편집")
        for (t, s, k) in [("오려두기", #selector(NSText.cut(_:)), "x"), ("복사하기", #selector(NSText.copy(_:)), "c"), ("붙여넣기", #selector(NSText.paste(_:)), "v"), ("모두 선택", #selector(NSText.selectAll(_:)), "a"), ("닫기", #selector(NSWindow.performClose(_:)), "w")] {
            edit.addItem(withTitle: t, action: s, keyEquivalent: k)
        }
        let m = NSMenu(); m.addItem(NSMenuItem()); m.addItem(withTitle: "편집", action: nil, keyEquivalent: "").submenu = edit
        return m
    }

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

        let tasks = NSMenu(), n = work.inbox.unread.count
        fillWork(tasks)
        tasks.addItem(.separator())
        for s in WorkSource.allCases {
            let state: String
            switch work.states[s] ?? .off {
            case .off: state = "연결 안 함"
            case .waiting: state = "확인하는 중"
            case .ok(let d): state = d.timeIntervalSinceNow > -60 ? "방금 확인함" : "\(Int(-d.timeIntervalSinceNow / 60))분 전에 확인함"
            case .failed(let e): state = "⚠️ " + e
            }
            tasks.addItem(withTitle: "\(s.rawValue): \(state)", action: nil, keyEquivalent: "")
        }
        add("지금 확인하기", #selector(checkWork), to: tasks)
        add("업무 알림 설정…", #selector(showWorkSettings), to: tasks)
        m.addItem(withTitle: n > 0 ? "새 업무 \(n)건" : "새 업무", action: nil, keyEquivalent: "").submenu = tasks
        m.addItem(.separator())

        let actions = NSMenu()
        let moves: [(String, Action)] = [
            ("산책", .walk), ("우다다", .run), (cat.perch == nil ? "창에 올라가기" : "창에서 내려오기", .climb),
            ("쩝쩝", .chomp), ("그루밍", .groom), ("기지개", .stretch), ("낮잠", .sleep),
            ("귀 쫑긋", .earFlick), ("코 킁킁", .sniff),
        ]
        for (t, a) in moves {
            add(t, #selector(doAction(_:)), obj: a.rawValue, to: actions)
        }
        if cat.perch == nil {
            add("배 보이고 구르기", #selector(doAction(_:)), obj: Action.roll.rawValue, to: actions)
            add("꼬리 쫓기", #selector(doAction(_:)), obj: Action.tailChase.rawValue, to: actions)
        } else {
            add("가장자리에서 빼꼼", #selector(doAction(_:)), obj: Action.peek.rawValue, to: actions)
        }
        m.addItem(withTitle: "시키기", action: nil, keyEquivalent: "").submenu = actions
        let styles = NSMenu()
        for style in CatStyle.allCases {
            add(style.title, #selector(setCatStyle(_:)), on: style == sprites.style, obj: style.rawValue, to: styles)
        }
        m.addItem(withTitle: "고양이 외형", action: nil, keyEquivalent: "").submenu = styles
        let size = NSMenu()
        for s in sizes { add(s.name, #selector(setSize(_:)), on: s.height == cat.height, obj: s.height, to: size) }
        m.addItem(withTitle: "크기", action: nil, keyEquivalent: "").submenu = size

        m.addItem(.separator())
        add("로그인할 때 실행", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled, to: m)
        add("종료", #selector(quit), key: "q", to: m)
    }

    @objc private func toggleVisible() {
        if panel.isVisible { if laserOn { toggleLaser() }; endNotice(); link?.invalidate(); link = nil; panel.orderOut(nil) } else { panel.orderFrontRegardless(); startLink() }
    }
    @objc private func toggleFollow() {
        cat.followsCursor.toggle()
        defaults.set(cat.followsCursor, forKey: "follow")
    }
    @objc private func doAction(_ i: NSMenuItem) {
        guard let r = i.representedObject as? String, let a = Action(rawValue: r) else { return }
        cat.perform(a, in: world)
    }
    @objc private func setCatStyle(_ i: NSMenuItem) {
        guard let raw = i.representedObject as? String, let style = CatStyle(rawValue: raw), style != sprites.style else { return }
        guard let updated = Sprites(style: style) else {
            let a = NSAlert(); a.messageText = "\(style.title) 그림을 불러올 수 없습니다."
            a.informativeText = "build.sh로 앱을 다시 만들어 주세요."
            a.runModal(); return
        }
        sprites = updated
        defaults.set(style.rawValue, forKey: "catStyle")
        applyHeight(cat.height)
        updateHitTest(NSEvent.mouseLocation)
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
let delegate = MainActor.assumeIsolated { App() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
