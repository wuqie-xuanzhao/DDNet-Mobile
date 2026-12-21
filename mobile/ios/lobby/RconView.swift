import SwiftUI

private enum RconState {
    static let idle = Int32(QM_SPECTATOR_RCON_STATE_IDLE)
    static let connecting = Int32(QM_SPECTATOR_RCON_STATE_CONNECTING)
    static let joining = Int32(QM_SPECTATOR_RCON_STATE_JOINING)
    static let ready = Int32(QM_SPECTATOR_RCON_STATE_READY)
    static let authenticating = Int32(QM_SPECTATOR_RCON_STATE_AUTHENTICATING)
    static let authenticated = Int32(QM_SPECTATOR_RCON_STATE_AUTHENTICATED)
    static let disconnected = Int32(QM_SPECTATOR_RCON_STATE_DISCONNECTED)
    static let authFailed = Int32(QM_SPECTATOR_RCON_STATE_AUTH_FAILED)
    static let failed = Int32(QM_SPECTATOR_RCON_STATE_FAILED)
    static let timeout = Int32(QM_SPECTATOR_RCON_STATE_TIMEOUT)
}

@MainActor
final class RconModel: ObservableObject {
    struct Player: Identifiable, Equatable {
        let id: Int
        let name: String
        let address: String
        let client: String
        let flags: Int
    }

    @Published var address: String
    @Published var username = ""
    @Published var password = ""
    @Published var alias = ""
    @Published var savePassword = true
    @Published var savedServers: [RconSavedServer] = []
    @Published var savedNotice = ""
    @Published var state: Int32 = 0
    @Published var connected = false
    @Published var errorText = ""
    @Published var log: [String] = []
    @Published var players: [Player] = []
    @Published var playersComplete = false
    @Published var revision: UInt64 = 0

    private var handle: UnsafeMutableRawPointer?
    private var timer: Timer?
    private var lastState: Int32 = 0

    init(address: String) {
        self.address = Self.normalize(address)
    }

    var authenticated: Bool { state == RconState.authenticated }
    var addressValid: Bool { !Self.normalize(address).isEmpty }
    var canConnect: Bool { addressValid && !password.isEmpty }

    var stateText: String {
        switch state {
        case RconState.idle: return "未连接"
        case RconState.connecting: return "正在连接"
        case RconState.joining: return "正在加入"
        case RconState.ready: return "已连接，等待登录"
        case RconState.authenticating: return "正在验证密码"
        case RconState.authenticated: return "已登录"
        case RconState.disconnected: return "连接已断开"
        case RconState.authFailed: return "密码错误"
        case RconState.timeout: return "连接超时"
        case RconState.failed: return "连接失败"
        default: return "状态 \(state)"
        }
    }

    func start() {
        guard handle == nil else { return }
        savedServers = RconSavedServerStore.load()
        handle = DDNetRconCreate()
        if handle == nil {
            errorText = "RCON 原生接口版本不匹配"
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let handle {
            DDNetRconDisconnect(handle)
            DDNetRconDestroy(handle)
        }
        handle = nil
    }

    func connect() {
        guard let handle, canConnect else { return }
        address = Self.normalize(address)
        _ = DDNetRconDisconnect(handle)
        lastState = 0
        state = RconState.connecting
        connected = false
        errorText = ""
        savedNotice = ""
        log.removeAll()
        players.removeAll()
        playersComplete = false
        // 连接时带用户名与密码，会话线程在 Ready 后自动鉴权，不再需要单独登录一步。
        let status = DDNetRconConnect(handle, address, 5000, username, password)
        if status != 0 { errorText = "连接请求失败（\(status)）" }
    }

    func saveCurrentServer() {
        let value = Self.normalize(address)
        guard !value.isEmpty else {
            errorText = "请填写有效的服务器地址"
            return
        }
        let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayAlias = trimmedAlias.isEmpty ? value : trimmedAlias
        let entry = RconSavedServer(alias: displayAlias, address: value, username: username)
        if let index = savedServers.firstIndex(where: { $0.address == value }) {
            savedServers[index] = entry
        } else {
            savedServers.append(entry)
        }
        RconSavedServerStore.save(savedServers)
        if !password.isEmpty {
            RconSavedServerStore.savePassword(password, address: value, persist: savePassword)
        } else if !savePassword {
            RconSavedServerStore.deletePassword(address: value)
        }
        savedNotice = savePassword && !password.isEmpty ? "已保存服务器（密码存于系统钥匙串）" : "已保存服务器"
        errorText = ""
    }

    func connectSaved(_ server: RconSavedServer) {
        let savedPassword = RconSavedServerStore.password(address: server.address)
        guard !savedPassword.isEmpty else {
            address = server.address
            alias = server.alias
            username = server.username
            password = ""
            errorText = "该服务器未保存密码，请输入密码后连接"
            return
        }
        address = server.address
        alias = server.alias
        username = server.username
        password = savedPassword
        connect()
    }

    func deleteSaved(_ server: RconSavedServer) {
        savedServers.removeAll { $0.address == server.address }
        RconSavedServerStore.save(savedServers)
        RconSavedServerStore.deletePassword(address: server.address)
        savedNotice = ""
    }

    func refreshPlayers() {
        // 玩家列表由会话线程按秒自动刷新；手动刷新只需立刻取一次快照（含玩家）。
        poll()
    }

    func clearLog() {
        log.removeAll()
    }

    func execute(_ command: String) {
        guard let handle else { return }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        log.append("> \(trimmed)")
        let status = DDNetRconExecute(handle, trimmed)
        if status != 0 {
            errorText = "发送失败：\(Self.statusText(status))"
        } else {
            errorText = ""
        }
        if trimmed.hasPrefix("kick ") || trimmed.hasPrefix("ban ") || trimmed.hasPrefix("muteid ") || trimmed.hasPrefix("unmuteid ") {
            refreshPlayers()
        }
    }

    func playerAction(_ player: Player, action: Int32, duration: Int32, reason: String) -> Int32 {
        guard let handle else { return -1 }
        let status = DDNetRconPlayerAction(handle, Int32(player.id), player.name, action, duration, reason)
        if status == 0 {
            refreshPlayers()
        } else {
            errorText = "发送失败：\(Self.statusText(status))"
        }
        return status
    }

    static func statusText(_ status: Int32) -> String {
        switch status {
        case 0: return "成功"
        case 1: return "参数无效"
        case 2: return "当前版本不支持"
        case 3: return "未找到目标"
        case 4: return "命令队列繁忙，请稍后重试"
        case 5: return "超时"
        case 6: return "已取消"
        case 7: return "网络错误"
        case 8: return "内部错误"
        default: return "本地调用异常（\(status)）"
        }
    }

    private func poll() {
        guard let handle else { return }
        var newState: Int32 = 0
        var newConnected: Int32 = 0
        var addressBuffer = [CChar](repeating: 0, count: 256)
        var errorBuffer = [CChar](repeating: 0, count: 256)
        var newRevision: UInt64 = 0
        var newComplete: Int32 = 0
        _ = DDNetRconSnapshot(handle, &newState, &newConnected, &addressBuffer, 256, &errorBuffer, 256, &newRevision, &newComplete)
        revision = newRevision
        state = newState
        connected = newConnected != 0
        let message = String(cString: errorBuffer)
        if !message.isEmpty { errorText = message }
        if newState == RconState.authenticated {
            if lastState != newState {
                errorText = ""
                password = ""
            }
            loadPlayers()
        } else if newState == RconState.authFailed
            || newState == RconState.failed
            || newState == RconState.timeout {
            if lastState != newState { errorText = stateText }
        }
        lastState = newState
        pollLog(handle)
    }

    private func pollLog(_ handle: UnsafeMutableRawPointer) {
        var buffer = [CChar](repeating: 0, count: 8192)
        var length: Int32 = 0
        var dropped: Int32 = 0
        _ = DDNetRconPollLog(handle, &buffer, 8192, &length, &dropped)
        if length > 0 {
            let text = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
            if !lines.isEmpty {
                log.append(contentsOf: lines)
                if log.count > 500 { log.removeFirst(log.count - 500) }
            }
        }
        if dropped > 0 {
            log.append("（服务端日志丢弃 \(dropped) 行）")
        }
    }

    private func loadPlayers() {
        guard let handle else { return }
        var count: Int32 = 0
        var complete: Int32 = 0
        guard DDNetRconPlayers(handle, &count, &complete) == 0 else { return }
        playersComplete = complete != 0
        var result: [Player] = []
        for index in 0..<Int(max(0, count)) {
            var id: Int32 = 0
            var name = [CChar](repeating: 0, count: 128)
            var address = [CChar](repeating: 0, count: 64)
            var client = [CChar](repeating: 0, count: 32)
            var flags: Int32 = 0
            guard DDNetRconPlayerAt(handle, Int32(index), &id, &name, 128, &address, 64, &client, 32, &flags) == 0 else {
                continue
            }
            result.append(Player(id: Int(id), name: String(cString: name),
                                 address: String(cString: address), client: String(cString: client),
                                 flags: Int(flags)))
        }
        players = result
    }

    static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var buffer = [CChar](repeating: 0, count: 256)
        let status = buffer.withUnsafeMutableBufferPointer { output in
            trimmed.withCString { DDNetRconNormalizeAddress($0, output.baseAddress, 256) }
        }
        guard status == 0 else { return "" }
        return String(cString: buffer)
    }
}

@MainActor
final class LiveRconShare {
    static let shared = LiveRconShare()
    var model: RconModel?
}

struct RconView: View {
    @StateObject private var model: RconModel
    @State private var selected: RconModel.Player?
    @State private var command = ""
    private let close: () -> Void
    private let showClose: Bool
    private let stopOnDisappear: Bool
    private let onWatchLive: ((String) -> Void)?

    init(initialAddress: String, showClose: Bool = true, stopOnDisappear: Bool = true,
         sharedModel: RconModel? = nil,
         onWatchLive: ((String) -> Void)? = nil, close: @escaping () -> Void) {
        if let sharedModel {
            _model = StateObject(wrappedValue: sharedModel)
            self.stopOnDisappear = false
        } else {
            _model = StateObject(wrappedValue: RconModel(address: initialAddress))
            self.stopOnDisappear = stopOnDisappear
        }
        self.close = close
        self.showClose = showClose
        self.onWatchLive = onWatchLive
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.authenticated { console } else { connectForm }
            }
            .navigationTitle("远程控制台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showClose {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { close() }
                    }
                }
                if model.authenticated {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let onWatchLive {
                            Button("查看实时画面", systemImage: "eye") {
                                let address = RconModel.normalize(model.address)
                                LiveRconShare.shared.model = model
                                onWatchLive(address)
                                if showClose { close() }
                            }
                        }
                        Button("刷新玩家", systemImage: "arrow.clockwise") { model.refreshPlayers() }
                        Button("清空日志", systemImage: "trash") { model.clearLog() }
                    }
                }
            }
        }
        .onAppear { model.start() }
        .onDisappear { if stopOnDisappear { model.stop() } }
        .sheet(item: $selected) { player in
            RconPlayerSheet(player: player) { action, duration, reason in
                model.playerAction(player, action: action, duration: duration, reason: reason)
            }
        }
    }

    private var connectForm: some View {
        Form {
            if !model.savedServers.isEmpty {
                Section("已保存的服务器") {
                    ForEach(model.savedServers) { server in
                        HStack(spacing: 10) {
                            Button {
                                model.connectSaved(server)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.alias)
                                    Text(server.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if !server.username.isEmpty {
                                        Text("用户名：\(server.username)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Button("删除", role: .destructive) { model.deleteSaved(server) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section("服务器") {
                TextField("地址，例如 1.2.3.4:8303", text: $model.address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("用户名（官方服务器必填，社区通常留空）", text: $model.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("RCON 密码", text: $model.password)
                TextField("别名（可选）", text: $model.alias)
                Toggle("加密保存密码", isOn: $model.savePassword)
                    .disabled(model.password.isEmpty)
            }
            Section {
                Button("连接并登录") { model.connect() }
                    .disabled(!model.canConnect || model.connected)
                Button("保存服务器") {
                    model.address = RconModel.normalize(model.address)
                    model.saveCurrentServer()
                }
                .disabled(!model.addressValid)
                LabeledContent("状态", value: model.stateText)
                if !model.savedNotice.isEmpty {
                    Text(model.savedNotice).foregroundStyle(.secondary)
                }
                if !model.errorText.isEmpty {
                    Text(model.errorText).foregroundStyle(.red)
                }
            } footer: {
                Text("官方 DDNet 服务器需要用户名（admin / mod / helper）；社区服务器通常只填密码、用户名留空。保存服务器时密码写入系统钥匙串。")
            }
        }
    }

    private var console: some View {
        VStack(spacing: 0) {
            List {
                Section("玩家（\(model.players.count)）") {
                    if model.players.isEmpty {
                        Text(model.playersComplete ? "服务器当前没有在线玩家。" : "正在读取在线玩家…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.players) { player in
                        Button { selected = player } label: {
                            HStack(spacing: 8) {
                                Text("#\(player.id)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Text(player.name)
                                Spacer()
                                if player.flags & 1 != 0 {
                                    Image(systemName: "moon.zzz")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("挂机")
                                }
                                Text(player.address)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 260)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.log.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.log.count) { _, _ in
                    if let last = model.log.indices.last {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                TextField("命令，例如 status", text: $command)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { send() }
                Button("发送") { send() }
                    .disabled(command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(10)
        }
    }

    private func send() {
        let value = command
        command = ""
        model.execute(value)
    }
}

private struct RconPlayerSheet: View {
    let player: RconModel.Player
    let perform: (Int32, Int32, String) -> Int32

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var minutes = "10"
    @State private var seconds = "60"
    @State private var errorText = ""

    private func run(_ action: Int32, _ duration: Int32 = 0) {
        let status = perform(action, duration, reason)
        if status == 0 {
            dismiss()
        } else {
            errorText = "发送失败：\(RconModel.statusText(status))"
        }
    }

    private func parsedDuration(_ text: String) -> Int32? {
        Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(player.name) {
                    LabeledContent("ID", value: "\(player.id)")
                    LabeledContent("地址", value: player.address)
                    if !player.client.isEmpty {
                        LabeledContent("客户端", value: player.client)
                    }
                    if player.flags & 1 != 0 {
                        LabeledContent("状态", value: "挂机")
                    }
                }
                Section("原因") {
                    TextField("可选", text: $reason)
                }
                Section("操作") {
                    Button("踢出") { run(1) }
                    HStack {
                        TextField("分钟", text: $minutes).keyboardType(.numberPad)
                        Button("封禁") {
                            guard let duration = parsedDuration(minutes) else {
                                errorText = "封禁时长需为 0–525600 分钟"
                                return
                            }
                            run(2, duration)
                        }
                    }
                    HStack {
                        TextField("秒", text: $seconds).keyboardType(.numberPad)
                        Button("禁言") {
                            guard let duration = parsedDuration(seconds) else {
                                errorText = "禁言时长需为 1–86400 秒"
                                return
                            }
                            run(3, duration)
                        }
                    }
                    Button("解除禁言") { run(4) }
                    Button("移入观战") { run(5) }
                }
                if !errorText.isEmpty {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("玩家操作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
