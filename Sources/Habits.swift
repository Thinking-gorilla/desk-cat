import CoreGraphics

/// 무엇을 얼마나 자주 하는지. 숫자는 서로 견주는 비중이다.
struct Habits {
    var walk, run, climb, chomp, groom, sleep, sit: Int
    var nap: ClosedRange<CGFloat>            // 한 번 자는 시간(초)
    var zoomies: Int                         // 우다다를 연달아 몇 번까지

    // 비중 × 한 번에 걸리는 시간이 실제 비율이 된다. 낮잠은 길어서 비중이 작아도 하루의 대부분을 차지한다.
    static let plain = Habits(walk: 18, run: 4, climb: 6, chomp: 9, groom: 16, sleep: 20, sit: 27, nap: 90...300, zoomies: 0)

    /// 고양이는 하루의 3분의 2를 잔다. 해 뜰 무렵과 저녁에만 조금 활발하다.
    static func at(hour: Int) -> Habits {
        switch hour {
        case 6..<10, 17..<23: return Habits(walk: 16, run: 5, climb: 6, chomp: 8, groom: 15, sleep: 24, sit: 26, nap: 120...300, zoomies: 2)
        case 10..<17: return Habits(walk: 14, run: 2, climb: 6, chomp: 9, groom: 16, sleep: 25, sit: 28, nap: 180...480, zoomies: 0)
        default: return Habits(walk: 7, run: 1, climb: 2, chomp: 8, groom: 14, sleep: 45, sit: 23, nap: 300...900, zoomies: 0)
        }
    }

    func pick() -> Action {
        let table: [(Action, Int)] = [(.walk, walk), (.run, run), (.climb, climb), (.chomp, chomp), (.groom, groom), (.sleep, sleep), (.sit, sit)]
        var n = Int.random(in: 0..<table.reduce(0) { $0 + $1.1 })
        for (a, w) in table { if n < w { return a }; n -= w }
        return .sit
    }
}
