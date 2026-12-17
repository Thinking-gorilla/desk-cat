// 화면 없이 행동만 검사한다.  ./tests/run.sh
import CoreGraphics
import Foundation

var bad = 0
func check(_ ok: Bool, _ m: @autoclosure () -> String) { if !ok { bad += 1; if bad < 15 { print("FAIL", m()) } } }
let dock = CGRect(x: 159, y: 0, width: 1601, height: 75)
let h: CGFloat = 120
func room(_ p: [Perch] = [], dock d: CGRect? = nil) -> World { World(minX: 0, maxX: 1920, floorY: 0, ceilingY: 1080, dock: d, perches: p) }
/// 조건이 맞을 때까지 진행하고 걸린 시간을 돌려준다.
@discardableResult func run(_ c: inout Cat, _ w: World, _ secs: Double, cursor: CGPoint = .zero, log: UnsafeMutablePointer<[String]>? = nil, until: (Cat) -> Bool = { _ in false }) -> Double? {
    for i in 0..<Int(secs * 60) {
        c.step(dt: 1/60, world: w, cursor: cursor)
        if let log, log.pointee.last != c.action.rawValue { log.pointee.append(c.action.rawValue) }
        if until(c) { return Double(i) / 60 }
    }
    return nil
}

// 1. 올라설 수 있는 구간 계산
let area = CGRect(x: 0, y: 0, width: 1920, height: 1055)
func frame(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ hh: CGFloat = 300) -> CGRect { CGRect(x: x, y: top - hh, width: w, height: hh) }
var p = World.perches(windows: [(1, frame(600, 800, 300)), (2, frame(300, 600, 1000))], in: area, cat: h)
check(p.map { [$0.id, Int($0.minX), Int($0.maxX)] } == [[1, 600, 900], [2, 300, 600], [2, 900, 1300]], "가려진 구간 \(p)")
check(World.perches(windows: [(1, CGRect(x: 0, y: 0, width: 1920, height: 1080))], in: area, cat: h).isEmpty, "전체 화면 창에는 못 올라간다")
check(World.perches(windows: [(1, frame(0, 50, 900, 50)), (2, frame(0, 500, 150))], in: area, cat: h).isEmpty, "낮거나 좁은 창")

// 2. 올라가기 → 창 이동을 따라가기 → 창이 닫히면 떨어지기 → 내려오기
let shelf = Perch(id: 7, minX: 700, maxX: 1300, y: 620, originX: 700)
for _ in 0..<200 {
    var c = Cat(height: h, pos: CGPoint(x: .random(in: 200...1700), y: 0)), log: [String] = []
    c.perform(.climb, in: room([shelf]))
    let t = run(&c, room([shelf]), 30, log: &log) { $0.perch == 7 }
    check(t != nil && c.pos.y == 620 && c.pos.x >= 700 && c.pos.x <= 1300, "올라가기 \(log) \(c.pos)")
    run(&c, room([shelf]), 0.5)
    guard c.perch == 7 else { continue }
    var m = shelf; m.minX += 90; m.maxX += 90; m.originX += 90; m.y -= 40
    let x = c.pos.x; c.ride(from: room([shelf]), to: room([m]))
    check(abs(c.pos.x - x - 90) < 0.01 && c.pos.y == 580, "창을 따라가기")
    if Bool.random() { run(&c, room([]), 0.05); check(c.action == .fall, "창이 닫히면 떨어진다 \(c.action)") } else { c.perform(.climb, in: room([m])) }
    check(run(&c, room([m]), 5) { $0.action == .sit && $0.pos.y == 0 && $0.perch == nil } != nil, "바닥에 착지 \(c.action) \(c.pos)")
}

// 3. 레이저: 쫓아가서 웅크리고 덮친다. 멈춘 점에는 흥미를 잃고, 끄면 평소로 돌아온다.
for s in 0..<200 {
    let start = CGPoint(x: .random(in: 100...1800), y: 0)
    var c = Cat(height: h, pos: start), log: [String] = []
    c.laser = CGPoint(x: .random(in: -300...2200), y: .random(in: 0...900))
    let t = run(&c, room(), 12, log: &log) { $0.action == .swat }
    check(t != nil && log.contains("crouch") && log.contains("hop"), "덮치기 \(s) \(start) \(c.laser!) \(log)")
    if let l = c.laser, l.x > 250, l.x < 1670 { check(abs(c.pos.x + c.facing * h * 0.5 - l.x) < h * 0.35, "앞발 위치 \(c.pos.x) \(c.facing) \(l.x)") }
    run(&c, room(), 14); log = []; run(&c, room(), 4, log: &log)
    check(log == ["sit"], "멈춘 점에는 심드렁 \(log)")
    c.laser = nil; c.interrupt()
    check(run(&c, room(), 60) { [.walk, .groom, .chomp, .sleep, .run].contains($0.action) } != nil, "평소로")
}

// 4. 쉬는 시간: 어떤 상태에서든 가운데로 와서 쳐다본다.
for a in Action.allCases where a != .held {
    var c = Cat(height: h, pos: CGPoint(x: 300, y: 0)); c.habits = .at(hour: 3)
    let w = room([shelf], dock: dock); run(&c, w, 1); c.perform(a, in: w); run(&c, w, .random(in: 0...3)); c.summon(to: 960)
    let t = run(&c, w, 20) { $0.action == .stare }
    check(t != nil && abs(c.pos.x - 960) < h * 0.4 && c.pos.y == 75, "부르기 \(a) \(c.action) \(c.pos)")
    run(&c, w, 30); check(c.action == .stare, "계속 쳐다보기"); c.dismiss(); check(c.action == .pet && !c.isSummoned, "보내기")
}
var b = BreakTimer(limit: 3600, now: Date(timeIntervalSince1970: 0)), now = 0.0, due = 0
func tick(_ secs: Double, idle: Double) -> [BreakTimer.Event] { var e: [BreakTimer.Event] = []; for _ in 0..<Int(secs / 2) { now += 2; if let v = b.tick(idle: idle, now: Date(timeIntervalSince1970: now)) { e.append(v) } }; return e }
check(tick(3590, idle: 1) == [], "아직 1시간 전"); check(tick(60, idle: 1) == [.due], "1시간")
b.snooze(600, now: Date(timeIntervalSince1970: now)); check(tick(590, idle: 1) == [], "미루는 동안"); check(tick(20, idle: 1) == [.due], "10분 뒤 다시")
check(tick(10, idle: 400) == [.rested] && b.worked == 0, "자리를 비우면 쉰 것"); now += 4000; check(tick(2, idle: 1) == [], "잠자기에서 깨면 처음부터")

// 5. 하루 리듬과 오래 돌리기
for hour in [3, 8, 13, 20] {
    var c = Cat(height: h, pos: CGPoint(x: 900, y: 75)); c.habits = .at(hour: hour)
    var secs: [String: Double] = [:], step: CGFloat = 0, w = room([], dock: dock)
    for i in 0..<(60 * 3600 * 3) {
        if i % 3600 == 0 {
            let old = w; w = room(Int.random(in: 0..<4) == 0 ? [] : [Perch(id: .random(in: 1...3), minX: 300, maxX: 900, y: .random(in: 200...900), originX: 300), shelf], dock: Int.random(in: 0..<3) == 0 ? nil : dock)
            c.ride(from: old, to: w)
        }
        let x = c.pos.x; c.step(dt: 1/60, world: w, cursor: .zero); step = max(step, abs(c.pos.x - x)); secs[c.action.rawValue, default: 0] += 1/60
        check(c.pos.x >= 0 && c.pos.x <= 1920 && c.pos.y >= -0.01 && c.pos.y <= 1080 + h * 2, "화면 밖 \(c.pos) \(c.action)")
        if c.isGrounded, i % 3600 > 60 { check(abs(c.pos.y - (c.perch == nil ? w.ground(at: c.pos.x) : w.perch(c.perch!, at: c.pos.x)?.y ?? -1)) < 1.5, "공중에 뜸 \(c.action) \(c.pos)") }
    }
    let all = secs.values.reduce(0, +)
    print("\(hour)시:", ["sleep", "walk", "run", "sit", "groom", "chomp"].map { "\($0) \(Int((secs[$0] ?? 0) / all * 100))%" }.joined(separator: ", "), "/ 한 프레임 최대 이동 \(Int(step))pt")
}

// 6. 던지기, 깨우기, 쓰다듬기
var c = Cat(height: h, pos: CGPoint(x: 900, y: 75)), log: [String] = []; c.pickUp()
for i in 0..<30 { c.carry(to: CGPoint(x: 900 + CGFloat(i) * 25, y: 75 + CGFloat(i) * 15), dt: 1/60) }
c.drop(); run(&c, room(dock: dock), 1.9, log: &log); check(log == ["fall", "land", "sit"], "던지기 \(log)")
c.perform(.sleep, in: room()); c.pet(); check(c.action == .stretch, "깨우기"); c.pet(); check(c.action == .pet, "쓰다듬기")
print(bad == 0 ? "모두 통과" : "실패 \(bad)건"); exit(bad == 0 ? 0 : 1)
