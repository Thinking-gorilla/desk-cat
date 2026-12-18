import Foundation
import Security

/// Jira 토큰 보관. 파일이나 설정에는 남기지 않는다.
enum TokenStore {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.usenine.deskcat.jira", kSecAttrAccount as String: "token"]

    static func load() -> String? {
        var q = base, out: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// nil 이면 지운다.
    static func save(_ token: String?) throws {
        SecItemDelete(base as CFDictionary)
        guard let token else { return }
        var q = base
        q[kSecValueData as String] = Data(token.utf8)
        let s = SecItemAdd(q as CFDictionary, nil)
        if s != errSecSuccess { throw WorkError.message("키체인에 저장하지 못했습니다 (\(s))") }
    }
}

/// GitHub 명령줄 도구(gh)의 로그인을 빌려 쓴다.
enum GitHubCLI {
    private static let path = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }

    private static func run(_ args: [String]) async throws -> String {
        guard let path else { throw WorkError.message("GitHub 명령줄 도구(gh)가 없습니다") }
        return try await withCheckedThrowingContinuation { c in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: path); p.arguments = args
                p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch { c.resume(throwing: error); return }
                let d = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                c.resume(returning: String(decoding: d, as: UTF8.self))
            }
        }
    }

    static func accounts() async -> [String] {
        guard let s = try? await run(["auth", "status", "--hostname", "github.com"]) else { return [] }
        return s.components(separatedBy: "\n").compactMap { l in
            l.range(of: "Logged in to github.com account ").map { String(l[$0.upperBound...].prefix { $0 != " " }) }
        }
    }

    static func token(_ user: String) async throws -> String {
        let t = try await run(["auth", "token", "--hostname", "github.com", "--user", user]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { throw WorkError.message("gh에 \(user) 로그인이 없습니다") }
        return t
    }
}

struct JiraLogin: Equatable {
    var host: String, email: String, token: String

    func get(_ path: String, _ query: [String: String] = [:]) async throws -> Data {
        var u = URLComponents(); u.scheme = "https"; u.host = host; u.path = "/rest/api/3/" + path
        if !query.isEmpty { u.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = u.url else { throw WorkError.message("Jira 주소를 확인해 주세요") }
        return try await fetch(url, auth: "Basic " + Data("\(email):\(token)".utf8).base64EncodedString())
    }

    /// Jira는 토큰이 틀려도 조회에는 "성공, 0건"으로 답한다. 그래서 본인 확인을 따로 한다.
    func myName() async throws -> String {
        struct Me: Decodable { var displayName: String }
        guard let me = try? JSONDecoder().decode(Me.self, from: try await get("myself")) else { throw WorkError.login }
        return me.displayName
    }
}

private let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 20
    return URLSession(configuration: c)
}()

private func fetch(_ url: URL, auth: String) async throws -> Data {
    var r = URLRequest(url: url)
    r.setValue(auth, forHTTPHeaderField: "Authorization")
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    r.setValue("DeskCat", forHTTPHeaderField: "User-Agent")
    let (d, res) = try await session.data(for: r)
    switch (res as? HTTPURLResponse)?.statusCode ?? 0 {
    case 200: return d
    case 401: throw WorkError.login
    case let s: throw WorkError.message("서버가 오류로 답했습니다 (\(s))")
    }
}

/// 09:00부터 18:00 전까지 10분 간격으로 새 업무를 확인한다.
@MainActor final class WorkWatcher {
    enum State { case off, waiting, ok(Date), failed(String) }

    private(set) var inbox = Inbox()
    private(set) var states: [WorkSource: State] = [:]
    /// 새 업무가 왔거나(true) 남은 목록이 바뀌었을 때(false)
    var onChange: (_ arrived: Bool) -> Void = { _ in }

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var clockObservers: [NSObjectProtocol] = []
    private var githubToken: String?
    private var jiraToken: String?
    private var round = 0                        // 설정이 바뀌면 진행 중이던 이전 확인은 버린다
    private let lastCheckKey = "work.lastCheckStarted"

    var githubUser: String { defaults.string(forKey: "githubUser") ?? "" }
    var jiraHost: String { defaults.string(forKey: "jiraHost") ?? "" }
    var jiraEmail: String { defaults.string(forKey: "jiraEmail") ?? "" }
    var hasJiraToken: Bool { jiraToken != nil }

    func start() {
        for s in WorkSource.allCases { if let d = defaults.dictionary(forKey: "seen.\(s)") as? [String: Double] { inbox.restore(s, d) } }
        if !jiraHost.isEmpty { jiraToken = TokenStore.load() }
        if clockObservers.isEmpty {
            for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
                clockObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.scheduleAutomaticCheck() }
                })
            }
        }
        scheduleAutomaticCheck()
    }

    private func nextCheck(onOrAfter now: Date) -> Date {
        WorkPolling.nextCheck(onOrAfter: now, lastCheck: defaults.object(forKey: lastCheckKey) as? Date)
    }

    private func scheduleAutomaticCheck() {
        timer?.invalidate()
        timer = nil
        guard !githubUser.isEmpty || !jiraHost.isEmpty else { return }
        let next = Timer(fire: nextCheck(onOrAfter: Date()), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAutomatically() }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private func checkAutomatically() {
        // 절전 모드에서 깬 뒤나 시간대가 바뀐 뒤에도 실제 조회 시각을 다시 검사한다.
        let now = Date()
        if nextCheck(onOrAfter: now) == now { check() } else { scheduleAutomaticCheck() }
    }

    func setGitHub(_ user: String) {
        guard user != githubUser else { return }
        defaults.set(user, forKey: "githubUser"); githubToken = nil; reset(.github)
    }

    func setJira(_ login: JiraLogin?) throws {
        try TokenStore.save(login?.token)
        let moved = login?.host != jiraHost || login?.email != jiraEmail
        defaults.set(login?.host ?? "", forKey: "jiraHost"); defaults.set(login?.email ?? "", forKey: "jiraEmail"); jiraToken = login?.token
        if moved { reset(.jira) } else { scheduleAutomaticCheck() }
    }

    private func reset(_ s: WorkSource) {
        round += 1; inbox.forget(s); states[s] = .off; save(); onChange(false)
        scheduleAutomaticCheck()
    }

    func read(_ i: WorkItem) { inbox.read(i); save(); onChange(false) }
    func readAll() { inbox.readAll(); save(); onChange(false) }

    private func save() { for s in WorkSource.allCases { defaults.set(inbox.saved(s), forKey: "seen.\(s)") } }

    func check() {
        if !githubUser.isEmpty || !jiraHost.isEmpty { defaults.set(Date(), forKey: lastCheckKey) }
        defer { scheduleAutomaticCheck() }
        let now = round
        for s in WorkSource.allCases {
            guard s == .github ? !githubUser.isEmpty : !jiraHost.isEmpty else { states[s] = .off; continue }
            if case .ok = states[s] {} else { states[s] = .waiting }
            Task {
                do {
                    let items = try await s == .github ? github() : jira()
                    guard now == round else { return }
                    let before = inbox.unread, fresh = inbox.update(s, items)
                    states[s] = .ok(Date()); save()
                    if inbox.unread != before { onChange(!fresh.isEmpty) }
                } catch {
                    guard now == round else { return }
                    states[s] = .failed(error is URLError ? "인터넷 연결을 기다리는 중" : error.localizedDescription)
                }
            }
        }
    }

    private func github() async throws -> [WorkItem] {
        if githubToken == nil { githubToken = try await GitHubCLI.token(githubUser) }
        func search(_ q: String, _ note: String) async throws -> [WorkItem] {
            var u = URLComponents(string: "https://api.github.com/search/issues")!
            u.queryItems = [.init(name: "q", value: q), .init(name: "sort", value: "updated"), .init(name: "per_page", value: "\(Inbox.page)")]
            return try WorkParser.github(try await fetch(u.url!, auth: "Bearer \(githubToken ?? "")"), note: note)
        }
        do { return try await search("review-requested:@me is:open is:pr", "리뷰 요청") + search("assignee:@me is:open", "배정") }
        catch WorkError.login { githubToken = nil; throw WorkError.login }        // 다음 번에 gh에서 새로 받는다
    }

    private func jira() async throws -> [WorkItem] {
        guard let jiraToken else { throw WorkError.login }
        let login = JiraLogin(host: jiraHost, email: jiraEmail, token: jiraToken)
        _ = try await login.myName()
        let d = try await login.get("search/jql", ["jql": "assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC", "fields": "summary", "maxResults": "\(Inbox.page)"])
        return try WorkParser.jira(d, host: jiraHost)
    }
}
