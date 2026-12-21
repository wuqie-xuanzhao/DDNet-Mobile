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
    @Published var revision: UInt64 = 0

    private var handle: UnsafeMutableRawPointer?
    private var timer: Timer?
    private var lastState: Int32 = 0

    init(address: String) {
        self.address = Self.normalize(address)
    }

    var authenticated: Bool { state == RconState.authenticated }
    var canConnect: Bool {
        let value = Self.normalize(address)
        return !value.isEmpty && value.contains(":")
    }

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
        errorText = ""
        savedNotice = ""
        log.removeAll()
        players.removeAll()
        // 连接时带密码，会话线程在 Ready 后自动鉴权，不再需要单独登录一步。
        let status = DDNetRconConnect(handle, address, 5000, password)
        if status != 0 { errorText = "连接请求失败（\(status)）" }
    }

    func saveCurrentServer() {
        let value = Self.normalize(address)
        guard !value.isEmpty, value.contains(":") else {
            errorText = "请填写有效的服务器地址"
            return
        }
        let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayAlias = trimmedAlias.isEmpty ? value : trimmedAlias
        if let index = savedServers.firstIndex(where: { $0.address == value }) {
            savedServers[index] = RconSavedServer(alias: displayAlias, address: value)
        } else {
            savedServers.append(RconSavedServer(alias: displayAlias, address: value))
        }
        RconSavedServerStore.save(savedServers)
        RconSavedServerStore.savePassword(password, address: value, persist: savePassword)
        savedNotice = savePassword ? "已保存服务器（密码存于系统钥匙串）" : "已保存服务器（未保存密码）"
        errorText = ""
    }

    func connectSaved(_ server: RconSavedServer) {
        address = server.address
        alias = server.alias
        password = RconSavedServerStore.password(address: server.address)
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
        _ = DDNetRconExecute(handle, trimmed)
        if trimmed.hasPrefix("kick ") || trimmed.hasPrefix("ban ") || trimmed.hasPrefix("muteid ") || trimmed.hasPrefix("unmuteid ") {
            refreshPlayers()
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
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        var scheme = ""
        if let schemeEnd = value.range(of: "://") {
            scheme = String(value[..<schemeEnd.lowerBound]).lowercased() + "://"
            value = String(value[schemeEnd.upperBound...])
        }
        if let end = value.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            value = String(value[..<end])
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        if !value.contains(":") || value.hasSuffix("]") {
            value += ":8303"
        }
        switch scheme {
        case "":
            return normalizeServerAddress(value) ?? ""
        case "ddnet://", "udp://":
            return normalizeServerAddress(value) ?? ""
        case "tw-0.6+udp://", "tw-0.7+udp://":
            return normalizeServerAddress(scheme + value) ?? ""
        default:
            return ""
        }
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
            RconPlayerSheet(player: player) { model.execute($0) }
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
                .disabled(!model.canConnect)
                LabeledContent("状态", value: model.stateText)
                if !model.savedNotice.isEmpty {
                    Text(model.savedNotice).foregroundStyle(.secondary)
                }
                if !model.errorText.isEmpty {
                    Text(model.errorText).foregroundStyle(.red)
                }
            } footer: {
                Text("只填密码，用户名留空；官方服务端会按 admin / mod / helper 的默认 key 校验。保存服务器时密码写入系统钥匙串。")
            }
        }
    }

    private var console: some View {
        VStack(spacing: 0) {
            List {
                Section("玩家（\(model.players.count)）") {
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
    let send: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var minutes = "10"
    @State private var seconds = "60"

    private var cleanedReason: String {
        let replaced = reason
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        let filtered = replaced.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && !(scalar.value >= 0x80 && scalar.value <= 0x9F)
        }.map { String($0) }.joined()
        let collapsed = filtered.split(whereSeparator: { $0 == " " }).joined(separator: " ")
        return String(collapsed.prefix(120))
    }

    private func encodedReason(_ fallback: String) -> String {
        let value = cleanedReason.isEmpty ? fallback : cleanedReason
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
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
                    Button("踢出") {
                        send("kick \(player.id) \(encodedReason("管理员移出"))")
                        dismiss()
                    }
                    HStack {
                        TextField("分钟", text: $minutes).keyboardType(.numberPad)
                        Button("封禁") {
                            send("ban \(player.id) \(minutes) \(encodedReason("违反服务器规则"))")
                            dismiss()
                        }
                    }
                    HStack {
                        TextField("秒", text: $seconds).keyboardType(.numberPad)
                        Button("禁言") {
                            send("muteid \(player.id) \(seconds) \(encodedReason("违反服务器规则"))")
                            dismiss()
                        }
                    }
                    Button("解除禁言") {
                        send("unmuteid \(player.id)")
                        dismiss()
                    }
                    Button("移入观战") {
                        send("set_team \(player.id) -1")
                        dismiss()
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
