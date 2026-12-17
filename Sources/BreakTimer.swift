import Foundation

/// 쉬지 않고 일한 시간을 잰다. 키보드·마우스 입력이 5분 넘게 없으면 쉰 것으로 본다.
struct BreakTimer {
    enum Event { case due, rested }

    var limit: TimeInterval                      // 0 이면 알리지 않는다
    private(set) var worked: TimeInterval = 0
    private(set) var isDue = false
    private var last: Date
    private var quietUntil = Date.distantPast
    static let rest: TimeInterval = 300

    init(limit: TimeInterval, now: Date = Date()) { self.limit = limit; last = now }

    /// - Parameter idle: 마지막 입력 뒤 흐른 시간(초)
    mutating func tick(idle: TimeInterval, now: Date = Date()) -> Event? {
        let gap = now.timeIntervalSince(last)
        last = now
        if gap >= Self.rest || idle >= Self.rest {           // gap 이 크면 잠자기에서 깨어난 것
            let was = isDue
            worked = 0; isDue = false; quietUntil = .distantPast
            return was ? .rested : nil
        }
        worked += max(0, gap)
        if limit > 0, !isDue, worked >= limit, now >= quietUntil { isDue = true; return .due }
        return nil
    }

    mutating func snooze(_ t: TimeInterval, now: Date = Date()) { isDue = false; quietUntil = now.addingTimeInterval(t) }
    mutating func reset() { isDue = false; worked = 0; quietUntil = .distantPast }
}
