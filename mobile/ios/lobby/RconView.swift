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
        log.removeAll()
        players.removeAll()
        let status = DDNetRconConnect(handle, address, 5000)
        if status != 0 { errorText = "连接请求失败（\(status)）" }
    }

    func auth() {
        guard let handle else { return }
        let status = DDNetRconAuth(handle, password)
        if status != 0 { errorText = "登录请求被拒绝（\(status)）" }
    }

    func refreshPlayers() {
        guard let handle else { return }
        _ = DDNetRconStatus(handle)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            loadPlayers()
        }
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
        _ = DDNetRconSnapshot(handle, &newState, &newConnected, &addressBuffer, 256, &errorBuffer, 256, &newRevision)
        revision = newRevision
        state = newState
        connected = newConnected != 0
        let message = String(cString: errorBuffer)
        if !message.isEmpty { errorText = message }
        if newState == RconState.authenticated {
            if lastState != newState {
                errorText = ""
                refreshPlayers()
            }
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
        for prefix in ["tw-0.6+udp://", "tw-0.7+udp://", "ddnet://"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        if let end = value.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            value = String(value[..<end])
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct RconView: View {
    @StateObject private var model: RconModel
    @State private var selected: RconModel.Player?
    @State private var command = ""
    private let close: () -> Void

    init(initialAddress: String, close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: RconModel(address: initialAddress))
        self.close = close
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.authenticated { console } else { connectForm }
            }
            .navigationTitle("远程控制台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { close() }
                }
                if model.authenticated {
                    ToolbarItem(placement: .primaryAction) {
                        Button("刷新玩家", systemImage: "arrow.clockwise") { model.refreshPlayers() }
                    }
                }
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .sheet(item: $selected) { player in
            RconPlayerSheet(player: player) { model.execute($0) }
        }
    }

    private var connectForm: some View {
        Form {
            Section("服务器") {
                TextField("地址，例如 1.2.3.4:8303", text: $model.address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("RCON 密码", text: $model.password)
            }
            Section {
                Button("连接") { model.connect() }
                    .disabled(!model.canConnect || model.connected)
                Button("登录") { model.auth() }
                    .disabled(model.state != RconState.ready)
                LabeledContent("状态", value: model.stateText)
                if !model.errorText.isEmpty {
                    Text(model.errorText).foregroundStyle(.red)
                }
            } footer: {
                Text("只填密码，用户名留空；官方服务端会按 admin / mod / helper 的默认 key 校验。")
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
        reason.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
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
                        send("kick \(player.id) \(cleanedReason)")
                        dismiss()
                    }
                    HStack {
                        TextField("分钟", text: $minutes).keyboardType(.numberPad)
                        Button("封禁") {
                            send("ban \(player.id) \(minutes) \(cleanedReason)")
                            dismiss()
                        }
                    }
                    HStack {
                        TextField("秒", text: $seconds).keyboardType(.numberPad)
                        Button("禁言") {
                            send("muteid \(player.id) \(seconds) \(cleanedReason)")
                            dismiss()
                        }
                    }
                    Button("解除禁言") {
                        send("unmuteid \(player.id)")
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
