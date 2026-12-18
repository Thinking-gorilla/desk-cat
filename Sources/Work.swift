import Foundation

enum WorkSource: String, CaseIterable { case github = "GitHub", jira = "Jira" }

enum WorkPolling {
    static let interval: TimeInterval = 10 * 60

    /// 마지막 조회 이후 10분이 지나고 현지 시각이 09:00 이상 18:00 미만인 첫 시각.
    static func nextCheck(onOrAfter now: Date, lastCheck: Date?, calendar: Calendar = .autoupdatingCurrent) -> Date {
        let earliest = max(now, lastCheck?.addingTimeInterval(interval) ?? now)
        if (9..<18).contains(calendar.component(.hour, from: earliest)) { return earliest }
        return calendar.nextDate(after: earliest, matching: DateComponents(hour: 9, minute: 0, second: 0), matchingPolicy: .nextTime)
            ?? earliest.addingTimeInterval(interval)
    }
}

/// 나에게 온 업무 하나.
struct WorkItem: Equatable {
    var source: WorkSource
    var id: String
    var key: String                              // CL-123, repo#45
    var title: String
    var note: String                             // 배정, 리뷰 요청
    var url: URL
}

/// 무엇을 이미 알렸는지 기억하고 새로 온 것만 골라낸다.
struct Inbox {
    /// 한 번에 받아 오는 최대 개수. 이만큼 꽉 차면 뒤에 더 있을 수 있어 "사라졌다"고 판단하지 않는다.
    static let page = 100
    /// 목록에서 잠깐 빠졌다 돌아온 것은 새 업무로 치지 않는다. 이보다 오래 빠졌다 오면(리뷰 재요청 등) 다시 알린다.
    static let grace: TimeInterval = 600

    private var seen: [WorkSource: [String: Date]] = [:]
    private(set) var unread: [WorkItem] = []

    /// - Returns: 새로 온 업무. 처음 연결했을 때 이미 쌓여 있던 업무는 알리지 않는다.
    mutating func update(_ source: WorkSource, _ items: [WorkItem], now: Date = Date()) -> [WorkItem] {
        guard var known = seen[source] else {
            seen[source] = Dictionary(items.map { ($0.id, now) }, uniquingKeysWith: { a, _ in a })
            return []
        }
        var fresh: [WorkItem] = []
        for i in items {
            if known[i.id] == nil, !(unread + fresh).contains(where: { $0.url == i.url }) { fresh.append(i) }
            known[i.id] = now
        }
        if items.count < Self.page {
            known = known.filter { now.timeIntervalSince($0.value) < Self.grace }
            unread.removeAll { u in u.source == source && !items.contains { $0.url == u.url } }      // 끝났거나 담당이 바뀐 것
        }
        seen[source] = known
        unread += fresh
        return fresh
    }

    mutating func read(_ item: WorkItem) { unread.removeAll { $0.url == item.url } }
    mutating func readAll() { unread = [] }
    mutating func forget(_ source: WorkSource) { seen[source] = nil; unread.removeAll { $0.source == source } }

    /// 저장할 때 아직 확인하지 않은 업무는 뺀다. 그래야 앱을 껐다 켜도 다시 알린다.
    func saved(_ source: WorkSource) -> [String: Double]? {
        seen[source]?.filter { id, _ in !unread.contains { $0.id == id } }.mapValues(\.timeIntervalSince1970)
    }
    mutating func restore(_ source: WorkSource, _ d: [String: Double]) { seen[source] = d.mapValues(Date.init(timeIntervalSince1970:)) }
}

enum WorkError: LocalizedError, Equatable {
    case login, format, message(String)
    var errorDescription: String? {
        switch self {
        case .login: return "로그인 정보를 확인해 주세요"
        case .format: return "응답을 읽지 못했습니다"
        case .message(let m): return m
        }
    }
}

/// 서버 응답을 업무 목록으로 바꾼다.
enum WorkParser {
    static func github(_ data: Data, note: String) throws -> [WorkItem] {
        struct Page: Decodable { var incomplete_results: Bool; var items: [Item] }
        struct Item: Decodable { var number: Int; var title: String; var html_url: URL }
        guard let p = try? JSONDecoder().decode(Page.self, from: data) else { throw WorkError.format }
        if p.incomplete_results { throw WorkError.message("GitHub이 일부 결과만 보내 건너뜁니다") }
        return p.items.compactMap { i in
            let part = i.html_url.pathComponents                                    // "/", 주인, 저장소, issues|pull, 번호
            guard i.html_url.scheme == "https", part.count > 2 else { return nil }
            return WorkItem(source: .github, id: "\(note) \(i.html_url)", key: "\(part[2])#\(i.number)", title: i.title, note: note, url: i.html_url)
        }
    }

    static func jira(_ data: Data, host: String) throws -> [WorkItem] {
        struct Page: Decodable { var issues: [Issue] }
        struct Issue: Decodable { var key: String; var fields: Fields }
        struct Fields: Decodable { var summary: String? }
        guard let p = try? JSONDecoder().decode(Page.self, from: data) else { throw WorkError.format }
        return p.issues.compactMap { i in
            URL(string: "https://\(host)/browse/\(i.key)").map { WorkItem(source: .jira, id: i.key, key: i.key, title: i.fields.summary ?? "", note: "배정", url: $0) }
        }
    }

    /// "https://회사.atlassian.net/jira/…" 처럼 붙여 넣어도 주소만 남긴다.
    static func host(_ s: String) -> String {
        var h = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        h = String(h.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
        return h.isEmpty || h.contains(".") ? h : h + ".atlassian.net"
    }
}
