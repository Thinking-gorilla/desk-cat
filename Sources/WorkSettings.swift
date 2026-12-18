import AppKit
import SwiftUI

/// 업무 알림 설정 창.
@MainActor final class WorkSettingsWindow {
    private var window: NSWindow?

    func show(_ watcher: WorkWatcher) {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WorkSettingsView(model: WorkSettingsModel(watcher))))
            w.title = "업무 알림 설정"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]      // 전체 화면 앱을 쓰는 중에도 그 자리에
            w.level = .floating
            w.setContentSize(CGSize(width: 460, height: 470))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

/// 입력값과 연결 동작. @State 는 Xcode 없이 빌드할 수 없는 매크로라 쓰지 않는다.
@MainActor private final class WorkSettingsModel: ObservableObject {
    let watcher: WorkWatcher
    @Published var accounts: [String] = []
    @Published var user = "" { didSet { if loaded { watcher.setGitHub(user) } } }
    @Published var host = ""
    @Published var email = ""
    @Published var token = ""
    @Published var connected = false
    @Published var busy = false
    @Published var message = ""
    @Published var failed = false
    private var loaded = false

    init(_ w: WorkWatcher) { watcher = w }

    func load() async {
        loaded = false
        host = watcher.jiraHost; email = watcher.jiraEmail; connected = watcher.hasJiraToken
        let now = watcher.githubUser, found = await GitHubCLI.accounts()
        accounts = now.isEmpty || found.contains(now) ? found : found + [now]
        user = now
        loaded = true
    }

    func connect() {
        let login = JiraLogin(host: WorkParser.host(host), email: email.trimmingCharacters(in: .whitespacesAndNewlines), token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        busy = true; message = ""
        Task {
            do {
                let name = try await login.myName()
                try watcher.setJira(login)
                host = login.host; token = ""; connected = true; failed = false; message = "\(name) 님으로 연결했습니다."
            } catch {
                failed = true
                message = error is URLError ? "주소에 연결하지 못했습니다. 주소를 확인해 주세요." : "연결하지 못했습니다: \(error.localizedDescription)"
            }
            busy = false
        }
    }

    func disconnect() {
        try? watcher.setJira(nil)
        host = ""; email = ""; token = ""; connected = false; message = ""
    }
}

private struct WorkSettingsView: View {
    @ObservedObject var model: WorkSettingsModel
    @AppStorage("hideTitles") private var hideTitles = false

    var body: some View {
        Form {
            Section {
                Picker("계정", selection: $model.user) {
                    Text("사용 안 함").tag("")
                    ForEach(model.accounts, id: \.self) { Text($0).tag($0) }
                }
            } header: { Text("GitHub") } footer: {
                Text("나에게 배정된 이슈·PR과 리뷰 요청을 알려 줍니다. 터미널에서 `gh auth login`으로 로그인한 계정이 보입니다.").foregroundStyle(.secondary)
            }
            Section {
                TextField("주소", text: $model.host, prompt: Text("회사이름.atlassian.net"))
                TextField("이메일", text: $model.email, prompt: Text("Jira 로그인 이메일"))
                SecureField("API 토큰", text: $model.token, prompt: Text(model.connected ? "저장됨 (바꿀 때만 입력)" : "붙여 넣기"))
                HStack {
                    Link("토큰 만들기", destination: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!)
                    Spacer()
                    if model.connected { Button("연결 해제", action: model.disconnect) }
                    Button("연결", action: model.connect).keyboardShortcut(.defaultAction)
                        .disabled(model.busy || model.host.isEmpty || model.email.isEmpty || model.token.isEmpty)
                }
                if !model.message.isEmpty { Text(model.message).foregroundStyle(model.failed ? .red : .green) }
            } header: { Text("Jira") } footer: {
                Text("담당자가 나로 지정된 이슈를 알려 줍니다. 토큰은 이 맥의 키체인에만 저장하고, 이슈를 읽기만 합니다.").foregroundStyle(.secondary)
            }
            Section { Toggle("말풍선에서 업무 제목 숨기기", isOn: $hideTitles) }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 470)
        .task { await model.load() }
    }
}
