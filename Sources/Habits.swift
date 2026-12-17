import CoreGraphics

/// 무엇을 얼마나 자주 하는지. 숫자는 서로 견주는 비중이다.
struct Habits {
    var walk, run, climb, chomp, groom, sleep, sit: Int
    var nap: ClosedRange<CGFloat>            // 한 번 자는 시간(초)
    var zoomies: Int                         // 우다다를 연달아 몇 번까지

    static let plain = Habits(walk: 46, run: 9, climb: 12, chomp: 9, groom: 11, sleep: 8, sit: 5, nap: 20...60, zoomies: 0)

    /// 고양이는 해 뜰 무렵과 저녁에 활발하고, 한낮과 깊은 밤에는 많이 잔다.
    static func at(hour: Int) -> Habits {
        switch hour {
        case 6..<10: return Habits(walk: 34, run: 24, climb: 14, chomp: 8, groom: 10, sleep: 3, sit: 7, nap: 15...30, zoomies: 3)
        case 10..<17: return Habits(walk: 26, run: 5, climb: 14, chomp: 9, groom: 13, sleep: 23, sit: 10, nap: 40...120, zoomies: 0)
        case 17..<23: return Habits(walk: 32, run: 22, climb: 16, chomp: 9, groom: 10, sleep: 4, sit: 7, nap: 20...40, zoomies: 3)
        default: return Habits(walk: 14, run: 2, climb: 4, chomp: 6, groom: 10, sleep: 54, sit: 10, nap: 90...300, zoomies: 0)
        }
    }

    func pick() -> Action {
        let table: [(Action, Int)] = [(.walk, walk), (.run, run), (.climb, climb), (.chomp, chomp), (.groom, groom), (.sleep, sleep), (.sit, sit)]
        var n = Int.random(in: 0..<table.reduce(0) { $0 + $1.1 })
        for (a, w) in table { if n < w { return a }; n -= w }
        return .sit
    }
}
