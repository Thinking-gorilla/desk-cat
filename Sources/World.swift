import CoreGraphics

/// 열려 있는 창의 윗변 중 다른 창에 가려지지 않은 구간. 고양이가 올라설 수 있다.
struct Perch: Equatable {
    var id: Int
    var minX: CGFloat
    var maxX: CGFloat
    var y: CGFloat
    /// 창의 왼쪽 끝. 창을 끌면 이 값이 움직인 만큼 고양이도 실려 간다.
    var originX: CGFloat
}

/// 고양이가 돌아다니는 공간. 좌표는 AppKit 전역 좌표(왼쪽 아래 원점, pt).
struct World: Equatable {
    var minX: CGFloat
    var maxX: CGFloat
    var floorY: CGFloat
    var ceilingY: CGFloat
    /// 화면 아래쪽에 떠 있는 Dock. 없거나 숨겨져 있으면 nil.
    var dock: CGRect?
    var perches: [Perch] = []

    func ground(at x: CGFloat) -> CGFloat {
        if let d = dock, x >= d.minX, x <= d.maxX { return max(d.maxY, floorY) }
        return floorY
    }

    func perch(_ id: Int, at x: CGFloat) -> Perch? {
        perches.first { $0.id == id && x >= $0.minX && x <= $0.maxX }
    }

    /// 앞쪽 창부터 순서대로 받은 창 목록에서 올라설 수 있는 구간을 구한다.
    /// - Parameters:
    ///   - cat: 고양이 키. 좁거나, 머리 위 공간이 없거나, 바닥에 붙은 자리는 뺀다.
    static func perches(windows: [(id: Int, frame: CGRect)], in area: CGRect, cat: CGFloat) -> [Perch] {
        var out: [Perch] = []
        for (i, w) in windows.enumerated() {
            let y = w.frame.maxY
            guard y <= area.maxY - cat, y >= area.minY + cat * 0.6 else { continue }
            var spans = [(max(w.frame.minX, area.minX), min(w.frame.maxX, area.maxX))]
            for front in windows[..<i] where front.frame.minY < y && front.frame.maxY > y {
                spans = spans.flatMap { s -> [(CGFloat, CGFloat)] in
                    [(s.0, min(s.1, front.frame.minX)), (max(s.0, front.frame.maxX), s.1)].filter { $0.1 > $0.0 }
                }
            }
            for s in spans where s.1 - s.0 >= cat * 1.7 {
                out.append(Perch(id: w.id, minX: s.0, maxX: s.1, y: y, originX: w.frame.minX))
            }
        }
        return out
    }
}
