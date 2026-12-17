import CoreGraphics

enum Action: String, CaseIterable {
    case walk, run, sit, groom, sleep, stretch, pet, hop, held, fall, land, rise, settle, turn, chomp
    case climb                                   // 창 위로 올라가거나 내려오기(고르기용)
    case crouch, swat                            // 웅크리기, 앞발로 덮치기
    case stare                                   // 화면 가운데에서 빤히 쳐다보기
}

/// 그릴 그림 한 장: 시트 이름과 프레임 번호.
struct Pose: Equatable {
    var sheet: String
    var frame: Int
}

/// 고양이의 행동과 물리. 화면에 그리는 일은 모른다.
struct Cat {
    /// 서 있을 때의 키(pt). 속도·보폭이 모두 여기에 비례한다.
    var height: CGFloat
    var pos: CGPoint                 // 발 가운데
    var facing: CGFloat = 1          // 1 오른쪽, -1 왼쪽
    var followsCursor = false
    var habits = Habits.plain
    /// 레이저 점의 위치. 켜져 있을 때만 값이 있다.
    var laser: CGPoint?

    private(set) var action: Action = .sit
    private(set) var time: CGFloat = 0           // 현재 행동을 시작한 뒤 흐른 시간
    private(set) var velocity = CGPoint.zero
    private var duration: CGFloat = 2
    private var targetX: CGFloat = 0
    private var stride: CGFloat = 0              // 걸음 위상(한 바퀴 = 1)
    private var hopFrom = CGPoint.zero, hopTo = CGPoint.zero
    private var afterHop: Action = .walk
    private var fallHeight: CGFloat = 0
    private var afterTurn: Action = .walk        // 일어서거나 돌아선 뒤 할 일
    private var turned = false
    private var idle = IdleFace()
    /// 올라서 있는 창. 바닥이나 Dock이면 nil.
    private(set) var perch: Int?
    private var passing: Int?                    // 뛰어내릴 때 그냥 지나칠 창
    private var plan: Plan?
    private var hopDuration = Cat.hopTime, hopArc: CGFloat = 0, hopPerch: Int?
    private var zoomiesLeft = 0
    private var summonX: CGFloat?                // 쉬는 시간을 알리러 갈 자리
    private var laserSeen = CGPoint.zero, laserStill: CGFloat = 0

    private enum Plan: Equatable { case climb(Int), pounce }

    init(height: CGFloat, pos: CGPoint) {
        self.height = height
        self.pos = pos
        enter(.sit, for: 2)
    }

    static let walkSpeed: CGFloat = 0.62         // 초당 키의 몇 배
    static let runSpeed: CGFloat = 3.4
    static let hopTime: CGFloat = 0.5
    /// 프레임 한 바퀴 동안 나아가는 거리(키의 배수). 발이 미끄러져 보이지 않게 맞춘 값.
    static let walkStride: CGFloat = 0.58    // = 2 × REACH ÷ STANCE ÷ BASE_H
    static let runStride: CGFloat = 1.5
    static let walkFrames = 60                   // art/build.py 의 WALK_N
    static let breathFrames = 16                 // art/build.py 의 BREATH_N
    static let chompBeat: CGFloat = 0.42         // 쩝 한 번에 걸리는 시간
    static let halfLength: CGFloat = 0.8         // 몸길이의 절반(키의 배수)
    static let scruff: CGFloat = 1.23            // 들렸을 때 발에서 목덜미까지(키의 배수)

    var isGrounded: Bool { ![.hop, .held, .fall].contains(action) }
    var isMoving: Bool { laser != nil || ![.sit, .groom, .sleep, .pet, .chomp, .stare].contains(action) }
    var isSummoned: Bool { summonX != nil }

    // MARK: 바깥에서 주는 자극

    mutating func pet() {
        guard isGrounded else { return }
        action == .sleep ? enter(.stretch, for: defaultDuration(.stretch)) : enter(.pet, for: defaultDuration(.pet))
    }

    mutating func pickUp() { velocity = .zero; perch = nil; plan = nil; enter(.held, for: .infinity) }

    /// 하던 일을 멈추고 x 로 와서 빤히 쳐다본다.
    mutating func summon(to x: CGFloat) { summonX = x; plan = nil; zoomiesLeft = 0; interrupt() }
    mutating func dismiss() {
        guard summonX != nil else { return }
        summonX = nil
        if isGrounded { enter(.pet, for: defaultDuration(.pet)) }
    }
    /// 쉬고 있었다면 곧바로 다음 일을 고르게 한다.
    mutating func interrupt() {
        if [.sit, .groom, .sleep, .pet, .chomp, .stretch, .stare].contains(action) { enter(.sit, for: 0.1) }
        if [.walk, .run].contains(action) { targetX = pos.x }
    }

    /// 올라서 있는 창이 움직이면 함께 실려 간다.
    mutating func ride(from old: World, to new: World) {
        guard let id = perch ?? (action == .hop ? hopPerch : nil), let a = old.perches.first(where: { $0.id == id }),
              let b = new.perches.first(where: { $0.id == id }) else { return }
        let dx = b.originX - a.originX
        if action == .hop { hopTo.x += dx; hopTo.y = b.y } else { pos.x += dx; pos.y = b.y; targetX += dx }
    }

    /// 들려 있는 동안 발 위치를 커서에 맞춘다.
    mutating func carry(to p: CGPoint, dt: CGFloat) {
        guard action == .held, dt > 0 else { return }
        let v = CGPoint(x: (p.x - pos.x) / dt, y: (p.y - pos.y) / dt)
        velocity.x += (v.x - velocity.x) * 0.35
        velocity.y += (v.y - velocity.y) * 0.35
        if abs(velocity.x) > 60 { facing = velocity.x > 0 ? 1 : -1 }
        pos = p
    }

    mutating func drop() {
        guard action == .held else { return }
        let cap = height * 14
        velocity.x = min(max(velocity.x, -cap), cap)
        velocity.y = min(max(velocity.y, -cap), cap)
        fallHeight = pos.y
        enter(.fall, for: .infinity)
    }

    /// 특정 행동을 바로 시키기(메뉴·확인용).
    mutating func perform(_ a: Action, in world: World) {
        guard action != .held else { return }
        switch a {
        case .walk, .run: go(a, to: wanderTarget(in: world, far: a == .run)); zoomiesLeft = a == .run ? 2 : 0
        case .climb: climb(in: world)
        case .fall: perch = nil; pos.y = min(pos.y + height * 4, world.ceilingY); fallHeight = pos.y; velocity = .zero; enter(.fall, for: .infinity)
        case .hop, .held, .land, .crouch, .swat, .stare, .turn, .rise, .settle: break
        default: enter(a, for: defaultDuration(a))
        }
    }

    // MARK: 한 프레임 진행

    mutating func step(dt: CGFloat, world: World, cursor: CGPoint) {
        time += dt
        let (lo, hi) = range(in: world)
        if let l = laser { laser = CGPoint(x: min(max(l.x, world.minX), world.maxX), y: l.y) }      // 다른 모니터의 점은 화면 끝에 있는 셈 친다
        watchLaser(dt)

        switch action {
        case .held:
            return
        case .fall:
            velocity.y -= height * 24 * dt
            pos.x += velocity.x * dt
            let before = pos.y
            pos.y += velocity.y * dt
            fallHeight = max(fallHeight, pos.y)
            if pos.x < lo { pos.x = lo; velocity.x = abs(velocity.x) * 0.5 }
            if pos.x > hi { pos.x = hi; velocity.x = -abs(velocity.x) * 0.5 }
            let shelf = world.perches.filter { $0.id != passing && pos.x >= $0.minX && pos.x <= $0.maxX && $0.y <= before + 1 && $0.y >= pos.y }.max { $0.y < $1.y }
            let g = shelf?.y ?? world.ground(at: pos.x)
            if velocity.y <= 0, pos.y <= g {
                perch = shelf?.id; passing = nil
                let hard = fallHeight - g > height * 1.5
                pos.y = g
                velocity = .zero
                enter(.land, for: hard ? 0.6 : 0.2)
            }
            return
        case .hop:
            let t = min(time / hopDuration, 1)
            pos.x = hopFrom.x + (hopTo.x - hopFrom.x) * t
            pos.y = hopFrom.y + (hopTo.y - hopFrom.y) * t + 4 * hopArc * t * (1 - t)
            if t >= 1 {
                // 뛰는 사이 바닥이 사라졌다면(Dock 숨김 등) 아래의 바닥 검사에서 떨어진다.
                pos = hopTo; perch = hopPerch; hopPerch = nil
                enter(afterHop, for: [.walk, .run].contains(afterHop) ? .infinity : defaultDuration(afterHop))
            }
            return
        default:
            break
        }

        // 화면 구성이 바뀌어 밖에 있거나 바닥 높이가 달라진 경우
        if let id = perch {
            // 창이 닫히거나 다른 창에 가려지면 발밑이 사라진다.
            guard let p = world.perch(id, at: pos.x) else { perch = nil; plan = nil; fallHeight = pos.y; velocity = .zero; enter(.fall, for: .infinity); return }
            pos.y = p.y
        }
        if perch == nil { pos.x = min(max(pos.x, lo), hi) }       // 창 가장자리에 내려앉았다면 다음에 걸을 때 안쪽으로 들어온다
        let g = perch == nil ? world.ground(at: pos.x) : pos.y
        if pos.y > g + 1 { fallHeight = pos.y; velocity = .zero; enter(.fall, for: .infinity); return }
        if pos.y < g - 1 { hop(to: CGPoint(x: pos.x, y: g), then: .sit); return }

        switch action {
        case .walk, .run:
            if let l = laser, summonX == nil {
                if time > 0.2, abs(l.x - pos.x) < height * 1.7 || pos.x <= lo || pos.x >= hi { hunt(l, world: world); return }
                targetX = min(max(l.x, lo), hi)
            } else if tracksCursor { targetX = min(max(cursor.x, lo), hi) }
            let left = targetX - pos.x
            let running = action == .run
            let speed = height * (running ? Cat.runSpeed : Cat.walkSpeed)
            if abs(left) <= max(speed * dt, tracksCursor ? height * 0.5 : 0) { decide(world: world, cursor: cursor, arrived: true); return }
            let way: CGFloat = left > 0 ? 1 : -1
            if way != facing { turn(then: action); return }

            // 앞에 턱(Dock 가장자리)이 있으면 뛰어넘는다.
            let reach = height * 0.55
            let aheadX = pos.x + facing * reach
            if perch == nil, aheadX > lo, aheadX < hi, abs(world.ground(at: aheadX) - g) > 1 {
                let landing = min(max(pos.x + facing * height * 1.15, lo), hi)
                let y = world.ground(at: landing)
                if abs(y - g) > 1 { hop(to: CGPoint(x: landing, y: y), then: action); return }
            }
            // 출발과 도착은 서서히
            let braking = tracksCursor ? 1 : 0.3 + abs(left) / (height * 0.5)
            let move = speed * min(1, 0.25 + time / 0.5, braking) * dt
            pos.x += facing * move
            stride += move / (height * (running ? Cat.runStride : Cat.walkStride))
            if tracksCursor {
                let d = abs(cursor.x - pos.x)
                if !running, d > height * 5 { action = .run } else if running, d < height * 2 { action = .walk }
            }
        case .sit:
            idle.step(dt: dt)
            if let l = laser, summonX == nil {
                if laserStill < 5, time >= min(duration, 0.5) { hunt(l, world: world) }       // 점이 멈춰 있으면 심드렁하게 앉아 있는다
                return
            }
            if tracksCursor, time > 0.5, abs(cursor.x - pos.x) > height * 1.6 { decide(world: world, cursor: cursor); return }
            if time >= duration { decide(world: world, cursor: cursor) }
        case .crouch:
            if let l = laser, plan == .pounce, abs(l.x - pos.x) > height * 2.6 { plan = nil; go(.run, to: l.x); return }
            if time >= duration { spring(world: world) }
        case .swat:
            if time >= duration { enter(.sit, for: .random(in: 0.3...1)) }
        case .stare:
            idle.step(dt: dt)
        case .sleep:
            if laser != nil, time > 0.6 { enter(.sit, for: 0.3); return }
            if time >= duration { enter(.stretch, for: defaultDuration(.stretch)) }
        case .rise:
            if time >= duration { enter(afterTurn, for: .infinity) }
        case .climb:
            enter(.sit, for: 1)
        case .turn:
            if time >= duration * 0.5, !turned { facing = -facing; turned = true }
            if time >= duration { enter(afterTurn, for: [.walk, .run].contains(afterTurn) ? .infinity : defaultDuration(afterTurn)) }
        case .settle:
            if time >= duration { enter(.sit, for: .random(in: 2...6)) }
        case .groom, .stretch:
            if laser != nil, time > 0.6 { enter(.sit, for: 0.3); return }
            // 그루밍이나 낮잠 뒤에는 입맛을 다실 때가 많다.
            if time >= duration { Int.random(in: 0..<10) < 5 ? enter(.chomp, for: defaultDuration(.chomp)) : enter(.sit, for: .random(in: 2...5)) }
        case .land, .pet, .chomp:
            if time >= duration { enter(.sit, for: .random(in: 2...5)) }
        case .hop, .held, .fall:
            break
        }
    }

    /// 그릴 위치. 걷는 동안은 다리 그림이 바뀌는 순간에만 몸도 함께 나아가, 디딘 발이 바닥에서 미끄러지지 않는다.
    var drawPos: CGPoint {
        guard action == .walk else { return pos }
        let steps = stride * CGFloat(Cat.walkFrames)
        let part = (steps - steps.rounded(.down)) / CGFloat(Cat.walkFrames) * Cat.walkStride * height
        return CGPoint(x: pos.x - facing * part, y: pos.y)
    }

    // MARK: 지금 보여 줄 그림

    var pose: Pose {
        func loop(_ sheet: String, _ n: Int, fps: CGFloat) -> Pose { Pose(sheet: sheet, frame: Int(time * fps) % n) }
        switch action {
        case .walk: return Pose(sheet: "walk", frame: Int(stride * CGFloat(Cat.walkFrames)) % Cat.walkFrames)
        case .run: return Pose(sheet: "run", frame: Int(stride * 4) % 4)
        case .sit: return Pose(sheet: "sit", frame: idle.frame)
        case .pet: return Pose(sheet: "sit", frame: 7)
        case .chomp:
            // 쩝, 쩝, 쩝… 하다가 입가를 핥고 마무리
            let i = Int(time / Cat.chompBeat * 2)
            let end = time > duration - 0.75
            return Pose(sheet: "sit", frame: end ? (time > duration - 0.15 ? 0 : 10) : i % 2 == 0 ? 8 : 9)
        case .groom:
            // 핥기 몇 번 → 얼굴 문지르기 몇 번
            let order = [0, 1, 0, 1, 0, 1, 2, 3, 2, 3, 2, 0]
            return Pose(sheet: "groom", frame: order[Int(time * 3) % order.count])
        case .sleep: return loop("sleep", Cat.breathFrames, fps: 5)
        case .stretch:
            let t = time / max(duration, 0.1)
            return Pose(sheet: "stretch", frame: t < 0.2 ? 0 : t < 0.32 ? 1 : t < 0.44 ? 2 : t < 0.78 ? 3 : t < 0.9 ? 4 : 1)
        case .hop:
            let t = time / hopDuration
            return Pose(sheet: "run", frame: t < 0.2 ? 3 : t < 0.8 ? 0 : 1)
        case .rise, .settle: return Pose(sheet: "rise", frame: 0)
        case .turn:
            let t = time / max(duration, 0.1)
            return Pose(sheet: "turn", frame: t < 0.3 || t > 0.7 ? 0 : 1)
        case .climb: return Pose(sheet: "sit", frame: 0)
        case .crouch: return loop("stalk", 8, fps: 18)
        case .swat: return Pose(sheet: "swat", frame: 0)
        case .stare: return time < 0.8 ? Pose(sheet: "turn", frame: 1) : Pose(sheet: "sit", frame: [1, 2].contains(idle.frame) ? idle.frame : 0)
        case .held: return loop("held", 12, fps: 10)
        case .fall: return Pose(sheet: "fall", frame: 0)
        case .land: return Pose(sheet: "land", frame: 0)
        }
    }

    // MARK: 행동 고르기

    private mutating func enter(_ a: Action, for d: CGFloat) {
        action = a
        time = 0
        duration = d
        if a == .sit || a == .stare { idle = IdleFace() }
        if a == .turn { turned = false }
    }

    private func defaultDuration(_ a: Action) -> CGFloat {
        switch a {
        case .groom: return .random(in: 4...8)
        case .sleep: return .random(in: habits.nap)
        case .crouch: return .random(in: 0.5...1.1)
        case .swat: return .random(in: 0.35...0.6)
        case .stare: return .infinity
        case .stretch: return 2.6
        case .pet: return 1.8
        case .chomp: return Cat.chompBeat * CGFloat(Int.random(in: 4...7)) + 0.75
        default: return .random(in: 3...8)
        }
    }

    private mutating func go(_ a: Action, to x: CGFloat) {
        targetX = x
        // 앉거나 누워 있었다면 먼저 일어선다.
        if [.sit, .groom, .sleep, .pet, .chomp].contains(action) { afterTurn = a; enter(.rise, for: 0.28) } else { enter(a, for: .infinity) }
    }

    private mutating func turn(then next: Action) {
        afterTurn = next
        enter(.turn, for: next == .walk ? 0.45 : 0.26)
    }

    /// - Parameters:
    ///   - arc: 두 점을 잇는 선보다 얼마나 더 높이 뜨는지
    ///   - onto: 내려앉을 창. 바닥이면 nil
    private mutating func hop(to p: CGPoint, then next: Action, arc: CGFloat? = nil, time t: CGFloat = Cat.hopTime, onto: Int? = nil) {
        hopFrom = pos
        hopTo = p
        hopArc = arc ?? height * 0.35 + max(0, p.y - pos.y) * 0.5
        hopDuration = t
        hopPerch = onto
        afterHop = next
        enter(.hop, for: t)
    }

    /// 지금 서 있는 곳에서 다닐 수 있는 좌우 범위.
    private func range(in world: World) -> (CGFloat, CGFloat) {
        var a = world.minX + height * Cat.halfLength, b = world.maxX - height * Cat.halfLength
        if let id = perch, let p = world.perch(id, at: pos.x) { a = p.minX + height * 0.45; b = p.maxX - height * 0.45 }
        return (a, max(a, b))
    }

    private func wanderTarget(in world: World, far: Bool) -> CGFloat {
        let (lo, hi) = range(in: world)
        let step = height * (far ? .random(in: 5...12) : .random(in: 1.5...7))
        var x = pos.x + (Bool.random() ? step : -step)
        if x < lo || x > hi { x = pos.x - (x - pos.x) }
        return min(max(x, lo), hi)
    }

    // MARK: 창 위 산책

    /// 바닥에 있으면 창을 하나 골라 밑으로 걸어가고, 창 위에 있으면 뛰어내린다.
    private mutating func climb(in world: World) {
        if perch != nil { jumpDown(); return }
        guard let p = world.perches.randomElement() else { go(.walk, to: wanderTarget(in: world, far: false)); return }
        let a = p.minX + height * 0.8, b = p.maxX - height * 0.8, (lo, hi) = range(in: world)
        let x = min(max(min(max(pos.x + .random(in: -3...3) * height, min(a, b)), max(a, b)), lo), hi)
        plan = .climb(p.id)
        go(abs(x - pos.x) > height * 5 ? .run : .walk, to: x)
    }

    private mutating func jumpDown() {
        passing = perch; perch = nil; plan = nil
        fallHeight = pos.y
        velocity = CGPoint(x: facing * height * 1.5, y: height * 5)
        enter(.fall, for: .infinity)
    }

    /// 웅크렸다가 뛰어오른다.
    private mutating func spring(world: World) {
        defer { plan = nil }
        switch plan {
        case .climb(let id):
            let x = pos.x + facing * height * 0.4
            guard let p = world.perch(id, at: x) ?? world.perch(id, at: pos.x) else { enter(.sit, for: 1); return }
            let up = p.y - pos.y
            hop(to: CGPoint(x: min(max(x, p.minX + height * 0.45), p.maxX - height * 0.45), y: p.y), then: .sit,
                arc: height * 0.25 + max(0, up) * 0.25, time: 0.42 + min(0.4, up / height * 0.05), onto: id)
        case .pounce:
            guard let l = laser else { enter(.sit, for: 1); return }
            let (lo, hi) = range(in: world)
            let x = min(max(l.x - facing * height * 0.5, lo), hi)
            let y = perch == nil ? world.ground(at: x) : pos.y
            let reach = min(max(0, l.y - max(y, pos.y) - height * 0.4), height * 3)      // 공중의 점은 뛰어올라 잡으려 한다
            hop(to: CGPoint(x: x, y: y), then: .swat, arc: max(height * 0.4, reach), time: 0.34 + reach / height * 0.1, onto: perch)
        case nil:
            enter(.sit, for: 1)
        }
    }

    // MARK: 레이저 놀이

    private mutating func watchLaser(_ dt: CGFloat) {
        guard let l = laser else { laserStill = 0; return }
        if abs(l.x - laserSeen.x) + abs(l.y - laserSeen.y) > 24 { laserSeen = l; laserStill = 0 } else { laserStill += dt }
    }

    private mutating func hunt(_ l: CGPoint, world: World) {
        let d = l.x - pos.x, (lo, hi) = range(in: world)
        if perch != nil, l.y < pos.y - height || l.x < lo - height || l.x > hi + height { jumpDown(); return }
        let reachable = min(max(l.x, lo), hi)
        if abs(reachable - pos.x) > height * 1.7 { go(.run, to: reachable); return }
        plan = .pounce
        if abs(d) > height * 0.3, (d > 0) != (facing > 0) { turn(then: .crouch) } else { enter(.crouch, for: defaultDuration(.crouch)) }
    }

    // MARK: 다음 일 고르기

    private var tracksCursor: Bool { followsCursor && laser == nil && summonX == nil && plan == nil }

    private mutating func decide(world: World, cursor: CGPoint, arrived: Bool = false) {
        if let x = summonX {
            if perch != nil { jumpDown() } else if abs(x - pos.x) > height * 0.3 { go(.run, to: x) } else { enter(.stare, for: .infinity) }
            return
        }
        if arrived, case .climb(let id) = plan {
            if world.perch(id, at: pos.x) != nil { enter(.crouch, for: 0.5) } else { plan = nil; enter(.settle, for: 0.28) }
            return
        }
        plan = nil
        if tracksCursor {
            let (lo, hi) = range(in: world)
            if perch != nil, cursor.x < lo - height || cursor.x > hi + height { jumpDown(); return }
            let d = abs(min(max(cursor.x, lo), hi) - pos.x)
            if d > height * 1.6 { go(d > height * 5 ? .run : .walk, to: cursor.x); return }
        }
        // 우다다는 한 번으로 끝나지 않는다.
        if arrived, action == .run, zoomiesLeft > 0 { zoomiesLeft -= 1; go(.run, to: wanderTarget(in: world, far: true)); return }
        // 막 도착했으면 잠깐 앉고, 앉아 있었다면 다음 일을 고른다.
        if arrived { enter(.settle, for: 0.28); return }
        let next = habits.pick()
        switch next {
        case .walk, .run, .climb:
            if followsCursor { enter(.sit, for: defaultDuration(.sit)); return }
            if next == .climb { climb(in: world); return }
            zoomiesLeft = next == .run && habits.zoomies > 0 ? .random(in: 1...habits.zoomies) : 0
            go(next, to: wanderTarget(in: world, far: next == .run))
        default: enter(next, for: defaultDuration(next))
        }
    }
}

/// 앉아 있을 때의 깜빡임·꼬리 살랑·고개 갸웃.
struct IdleFace {
    private var queue: [(frame: Int, hold: CGFloat)] = []
    private var left: CGFloat = .random(in: 0.8...2)
    private(set) var frame = 0

    mutating func step(dt: CGFloat) {
        left -= dt
        guard left <= 0 else { return }
        if queue.isEmpty {
            switch Int.random(in: 0..<10) {
            case ..<5: queue = [(1, 0.06), (2, 0.1), (1, 0.06)]
            case ..<8: queue = [(3, 0.35), (0, 0.4), (3, 0.35)]
            case 8: queue = [(5, 1.2)]
            default: queue = [(6, 0.7)]
            }
            queue.append((0, .random(in: 1.2...3.5)))
        }
        let next = queue.removeFirst()
        frame = next.frame
        left = next.hold
    }
}
