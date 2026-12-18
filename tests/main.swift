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
    check(run(&c, room(), 300) { [.walk, .groom, .chomp, .sleep, .run].contains($0.action) } != nil, "평소로")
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
    for i in 0..<(60 * 3600 * 10) {
        if i % 3600 == 0 {
            let old = w; w = room(Int.random(in: 0..<4) == 0 ? [] : [Perch(id: .random(in: 1...3), minX: 300, maxX: 900, y: .random(in: 200...900), originX: 300), shelf], dock: Int.random(in: 0..<3) == 0 ? nil : dock)
            c.ride(from: old, to: w)
        }
        let x = c.pos.x; c.step(dt: 1/60, world: w, cursor: .zero); step = max(step, abs(c.pos.x - x)); secs[c.action.rawValue, default: 0] += 1/60
        check(c.pos.x >= 0 && c.pos.x <= 1920 && c.pos.y >= -0.01 && c.pos.y <= 1080 + h * 2, "화면 밖 \(c.pos) \(c.action)")
        if c.isGrounded, i % 3600 > 60 { check(abs(c.pos.y - (c.perch == nil ? w.ground(at: c.pos.x) : w.perch(c.perch!, at: c.pos.x)?.y ?? -1)) < 1.5, "공중에 뜸 \(c.action) \(c.pos)") }
    }
    let all = secs.values.reduce(0, +), asleep = (secs["sleep"] ?? 0) / all, roam = ["walk", "run", "hop", "turn"].reduce(0) { $0 + (secs[$1] ?? 0) } / all
    check(asleep > 0.5 && roam < 0.15, "\(hour)시에 너무 돌아다님: 잠 \(asleep) 이동 \(roam)")
    print("\(hour)시:", ["sleep", "walk", "run", "sit", "groom", "chomp"].map { "\($0) \(Int((secs[$0] ?? 0) / all * 100))%" }.joined(separator: ", "), "/ 한 프레임 최대 이동 \(Int(step))pt")
}

// Dock 가장자리에서 끝없이 오가지 않는다
for (hour, follow) in [(8, false), (13, false), (20, true), (3, true)] {
    let w = room(dock: dock); var hops = 0
    for trial in 0..<40 {
        var c = Cat(height: h, pos: CGPoint(x: 900, y: 75)), prev = c.action, burst = 0; c.habits = .at(hour: hour); c.followsCursor = follow
        let cursor = CGPoint(x: 60 + CGFloat(trial) * 5, y: 300); if trial % 4 == 3 { c.laser = cursor }
        for i in 0..<(60 * 1800) {
            c.step(dt: 1/60, world: w, cursor: cursor)
            if c.action == .hop, prev != .hop { hops += 1; burst += 1 }; prev = c.action
            if i % 600 == 0 { check(burst <= 4, "\(hour)시 10초에 점프 \(burst)번 \(c.pos)"); burst = 0 }
        }
    }
    check(hops < 40 * 15, "\(hour)시 30분에 점프 평균 \(hops / 40)번")
}

// 6. 던지기, 깨우기, 쓰다듬기
var c = Cat(height: h, pos: CGPoint(x: 900, y: 75)), log: [String] = []; c.pickUp()
for i in 0..<30 { c.carry(to: CGPoint(x: 900 + CGFloat(i) * 25, y: 75 + CGFloat(i) * 15), dt: 1/60) }
c.drop(); run(&c, room(dock: dock), 1.9, log: &log); check(log == ["fall", "land", "sit"], "던지기 \(log)")
var napping = Cat(height: h, pos: CGPoint(x: 900, y: 0))
napping.perform(.sleep, in: room())
check(napping.pose.sheet == "doze" && napping.isMoving && !napping.isAsleep, "앉은 자세에서 곧바로 몸을 낮춘다")
run(&napping, room(), 0.2)
check(napping.pose.sheet == "doze" && !napping.isAsleep, "몸을 낮춘 뒤 잠깐 머문다")
check(run(&napping, room(), 0.5) { $0.isAsleep } != nil && napping.pose == Pose(sheet: "sleep", frame: 0) && !napping.isMoving, "잠든 뒤 숨쉬기를 시작한다")
napping.perform(.sleep, in: room())
check(napping.isAsleep, "다시 낮잠을 시켜도 누운 자세를 유지한다")
napping.pet()
check(napping.action == .stretch && napping.pose.sheet == "doze", "깨우면 낮은 자세에서 고개를 든다")
check(run(&napping, room(), 1) { $0.pose == Pose(sheet: "stretch", frame: 2) } != nil, "누운 자세에서 앞발을 뻗는다")
napping.pet()
check(napping.action == .pet, "쓰다듬기")

for gait in [Action.walk, .run] {
    var napping = Cat(height: h, pos: CGPoint(x: 900, y: 0))
    napping.perform(.sleep, in: room())
    run(&napping, room(), 1)
    napping.perform(gait, in: room())
    check(napping.pose.sheet == "doze", "잠에서 깬 직후 낮은 자세를 거친다")
    check(run(&napping, room(), 0.4) { $0.pose.sheet == "rise" } != nil && napping.pos.x == 900, "일어설 때 발 위치를 유지한다")
    check(run(&napping, room(), 1) { $0.action == gait } != nil, "일어선 뒤 \(gait) 시작")
}

// 기립과 방향 전환을 거쳐 달리고, 도착 직전에 속도를 줄인다.
var turning = Cat(height: h, pos: CGPoint(x: 900, y: 0))
turning.summon(to: 300)
var frontFacings: Set<CGFloat> = []
var runSteps: [CGFloat] = []
for _ in 0..<300 {
    let before = turning
    turning.step(dt: 1/60, world: room(), cursor: .zero)
    if turning.action == .turn, turning.pose.frame == 1 { frontFacings.insert(turning.poseFacing) }
    if before.action == .run, turning.action == .run { runSteps.append(abs(turning.pos.x - before.pos.x)) }
    if turning.action == .stare { break }
}
check(frontFacings == [1] && turning.facing == -1, "돌아서는 동안 정면 자세는 한 방향으로 유지한다")
if let first = runSteps.first, let peak = runSteps.max(), let last = runSteps.last {
    check(first < peak * 0.5 && last < peak * 0.5, "달리기 출발과 도착에서 속도가 줄어든다")
} else { check(false, "정면을 돌아선 뒤 달린다") }
check(turning.action == .stare && turning.pos.x >= 300, "목적지를 지나치지 않는다")

// Dock으로 뛰어오른 뒤 곧바로 앉지 않고 발을 디딘다.
var hopping = Cat(height: h, pos: CGPoint(x: 900, y: 0)), hopLog: [String] = []
run(&hopping, room(dock: dock), 1, log: &hopLog)
check(hopLog == ["hop", "land", "sit"] && hopping.pos.y == dock.maxY, "Dock에 착지하고 앉기 \(hopLog)")

// 새 동작은 발 위치를 유지하고 앉은 자세로 돌아온다.
for (action, sheet) in [(Action.earFlick, "ear"), (.sniff, "sniff"), (.roll, "roll"), (.tailChase, "chase")] {
    let start = CGPoint(x: 900, y: 0)
    var playful = Cat(height: h, pos: start)
    playful.perform(action, in: room())
    var frames: Set<Int> = [], directions: Set<CGFloat> = []
    for _ in 0..<180 where playful.action == action {
        if playful.pose.sheet == sheet { frames.insert(playful.pose.frame) }
        directions.insert(playful.poseFacing)
        playful.step(dt: 1/60, world: room(), cursor: .zero)
    }
    check(frames.count >= 2 && playful.action == .sit && playful.pos == start, "\(action) 자세와 바닥 위치")
    if action == .tailChase { check(directions == [-1, 1], "꼬리를 쫓는 동안 양쪽을 향한다") }
}

var sniffing = Cat(height: h, pos: CGPoint(x: 900, y: 0))
let nose = CGPoint(x: 930, y: 85)
run(&sniffing, room(), 0.2, cursor: nose)
check(sniffing.action == .sit, "지나가는 커서에는 아직 반응하지 않는다")
check(run(&sniffing, room(), 0.6, cursor: nose) { $0.action == .sniff } != nil, "멈춘 커서를 킁킁 맡는다")
run(&sniffing, room(), 2, cursor: nose)
check(run(&sniffing, room(), 1, cursor: nose) { $0.action == .sniff } == nil, "같은 자리에서 반복하지 않는다")

var peeking = Cat(height: h, pos: CGPoint(x: 900, y: 0))
peeking.perform(.peek, in: room())
check(peeking.action == .sit, "바닥에는 내려다볼 창 가장자리가 없다")
peeking.perform(.climb, in: room([shelf]))
if run(&peeking, room([shelf]), 20, until: { $0.perch == shelf.id && $0.action == .sit }) != nil {
    peeking.pos.x = shelf.maxX - h * 0.7
    peeking.facing = -1
    peeking.perform(.peek, in: room([shelf]))
    check(run(&peeking, room([shelf]), 5) { $0.action == .peek } != nil, "가까운 창 끝으로 걸어가 아래를 본다")
    check(peeking.perch == shelf.id && peeking.pos.y == shelf.y && peeking.facing == 1 && peeking.pos.x < shelf.maxX,
          "창 끝에서 바깥을 보되 발은 창 위에 있다")
    peeking.step(dt: 1/60, world: room(), cursor: .zero)
    check(peeking.action == .fall, "빼꼼 보는 동안 창이 닫히면 떨어진다")
} else { check(false, "빼꼼 보기 전에 창 위로 올라간다") }

// 7. 업무 알림: 처음 쌓인 것은 조용히, 새것만, 한 번만
var officeCalendar = Calendar(identifier: .gregorian)
officeCalendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
func officeTime(_ hour: Int, _ minute: Int = 0, day: Int = 18) -> Date {
    officeCalendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}
func nextWorkCheck(_ now: Date, last: Date? = nil) -> Date {
    WorkPolling.nextCheck(onOrAfter: now, lastCheck: last, calendar: officeCalendar)
}
check(nextWorkCheck(officeTime(8, 59)) == officeTime(9), "업무 확인은 오전 9시부터")
check(nextWorkCheck(officeTime(9)) == officeTime(9), "오전 9시에는 조회할 수 있다")
check(nextWorkCheck(officeTime(9, 5), last: officeTime(9, 2)) == officeTime(9, 12), "마지막 조회 후 최소 10분")
check(nextWorkCheck(officeTime(17, 59)) == officeTime(17, 59), "오후 6시 전에는 조회할 수 있다")
check(nextWorkCheck(officeTime(18)) == officeTime(9, day: 19), "오후 6시부터 다음 날 오전 9시까지 대기")
check(nextWorkCheck(officeTime(17, 54), last: officeTime(17, 50)) == officeTime(9, day: 19), "다음 조회 가능 시각이 퇴근 시간이면 다음 날 확인")

func item(_ n: Int, _ s: WorkSource = .jira) -> WorkItem { WorkItem(source: s, id: "\(n)", key: "A-\(n)", title: "", note: "배정", url: URL(string: "https://x/\(n)")!) }
func at(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
var inbox = Inbox()
check(inbox.update(.jira, [item(1), item(2)], now: at(0)).isEmpty && inbox.unread.isEmpty, "처음 연결은 조용히")
check(inbox.update(.jira, [item(1), item(2), item(3)], now: at(120)).map(\.key) == ["A-3"], "새 업무")
check(inbox.update(.jira, [item(1), item(2), item(3)], now: at(240)).isEmpty && inbox.unread.count == 1, "한 번만")
check(inbox.saved(.jira)!.keys.sorted() == ["1", "2"], "확인 전에 껐다 켜면 다시 알리도록 저장")
inbox.read(item(3)); check(inbox.unread.isEmpty && inbox.saved(.jira)!.count == 3, "확인함")
_ = inbox.update(.jira, [item(1)], now: at(360)); check(inbox.update(.jira, [item(1), item(2)], now: at(480)).isEmpty, "잠깐 빠졌다 돌아온 것")
_ = inbox.update(.jira, [item(1)], now: at(600)); _ = inbox.update(.jira, [item(1)], now: at(1300)); check(inbox.update(.jira, [item(1), item(2)], now: at(1400)).count == 1, "리뷰 재요청처럼 한참 뒤 다시 온 것")
_ = inbox.update(.jira, [item(1)], now: at(1500)); check(inbox.unread.isEmpty, "끝난 업무는 목록에서 빠짐")
check(inbox.update(.jira, [item(1), item(4)], now: at(90000)).map(\.key) == ["A-4"], "밤새 꺼져 있어도 예전 업무는 다시 알리지 않음")
check(inbox.update(.github, [item(9, .github)], now: at(90000)).isEmpty && inbox.unread.count == 1, "서비스마다 따로")
let gh = #"{"total_count":1,"incomplete_results":false,"items":[{"number":45,"title":"버그","html_url":"https://github.com/o/repo/pull/45"}]}"#
check((try? WorkParser.github(Data(gh.utf8), note: "리뷰 요청"))?.first?.key == "repo#45", "GitHub 응답")
check((try? WorkParser.github(Data(gh.replacingOccurrences(of: "false", with: "true").utf8), note: "")) == nil, "일부만 온 결과는 버린다")
let jr = try? WorkParser.jira(Data(#"{"issues":[{"key":"CL-1","fields":{"summary":"제목"}}],"isLast":true}"#.utf8), host: "a.atlassian.net")
check(jr?.first?.url.absoluteString == "https://a.atlassian.net/browse/CL-1" && jr?.first?.title == "제목", "Jira 응답")
for (a, b) in [("https://Acme.atlassian.net/jira/x?y", "acme.atlassian.net"), ("acme", "acme.atlassian.net"), (" acme.atlassian.net/ ", "acme.atlassian.net"), ("", "")] { check(WorkParser.host(a) == b, "주소 정리 \(a)") }
print(bad == 0 ? "모두 통과" : "실패 \(bad)건"); exit(bad == 0 ? 0 : 1)
