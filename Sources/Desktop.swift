import AppKit

/// 화면에 실제로 보이는 Dock과 창의 위치를 읽는다. 창 제목이나 내용은 읽지 않으므로 별도 권한이 필요 없다.
enum Desktop {
    private typealias GetRect = @convention(c) (UnsafeMutablePointer<CGRect>) -> Void
    /// 공개 API가 없어 시스템 함수를 이름으로 찾는다. 없으면 고양이는 화면 맨 아래로만 다닌다.
    private static let getDockRect: GetRect? = {
        guard let lib = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW),
              let sym = dlsym(lib, "CoreDockGetRect") else { return nil }
        return unsafeBitCast(sym, to: GetRect.self)
    }()

    typealias List = [[String: Any]]
    /// 앞쪽 창부터 순서대로.
    static func windowList() -> List {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? List ?? []
    }

    /// 화면 아래쪽에 보이는 Dock만 돌려준다(좌우 배치·자동 숨김 제외).
    /// 전체 화면 공간에서는 Dock 창이 목록에서 빠진다. getDockRect 는 그때도 예전 자리를 알려 주므로 따로 확인한다.
    static func dock(on screen: NSScreen, _ list: List) -> CGRect? {
        guard let getDockRect, let primary = NSScreen.screens.first, screen.visibleFrame.minY > screen.frame.minY + 8,
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier,
              list.contains(where: { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.dockWindow)) })
        else { return nil }
        var r = CGRect.zero
        getDockRect(&r)
        r.origin.y = primary.frame.maxY - r.maxY
        r.size.height -= 2                                          // 눈에 보이는 Dock 윗변은 조금 아래에 있다
        guard r.width > r.height, r.height > 8, screen.frame.contains(CGPoint(x: r.midX, y: r.midY)) else { return nil }
        return r
    }

    static func perches(on screen: NSScreen, _ list: List, cat: CGFloat) -> [Perch] {
        guard let primary = NSScreen.screens.first else { return [] }
        let windows: [(id: Int, frame: CGRect)] = list.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowAlpha as String] as? Double ?? 0) > 0.05,
                  let id = w[kCGWindowNumber as String] as? Int, let b = w[kCGWindowBounds as String] as? NSDictionary,
                  var r = CGRect(dictionaryRepresentation: b), r.width > 120, r.height > 60 else { return nil }
            r.origin.y = primary.frame.maxY - r.maxY
            return (id, r)
        }
        let f = screen.frame
        return World.perches(windows: windows, in: CGRect(x: f.minX, y: f.minY, width: f.width, height: screen.visibleFrame.maxY - f.minY), cat: cat)
    }
}
