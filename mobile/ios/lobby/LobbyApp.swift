import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Settings, ping and session organisation all go through the C ABI bridges
// in EngineBridge.h; Swift only renders and forwards user intent.
// Literals below mirror spectator_api.h (QM_SPECTATOR_ABI_VERSION = 3,
// PING states 0...4).
private let lobbyAbiExpectedVersion: Int32 = 3

private func readLobbySettings() -> (frameRate: Int, autoSpectate: Bool, hideHud: Bool, vsync: Bool)? {
    var frameRate: Int32 = 0
    var autoSpectate: Int32 = 0
    var hideHud: Int32 = 0
    var vsync: Int32 = 0
    var revision: UInt64 = 0
    guard DDNetLobbySettingsSnapshot(&frameRate, &autoSpectate, &hideHud, &vsync, &revision) == 0 else { return nil }
    return (Int(frameRate), autoSpectate != 0, hideHud != 0, vsync != 0)
}

private func applyLobbySettings(frameRate: Int, autoSpectate: Bool, hideHud: Bool, vsync: Bool) {
    _ = DDNetLobbySettingsApply(Int32(frameRate), autoSpectate ? 1 : 0, hideHud ? 1 : 0, vsync ? 1 : 0)
}

private func lobbyPingOne(_ address: String) async -> Int {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let request = address.withCString { DDNetLobbyPingStart($0, 1200) }
            guard let request else {
                continuation.resume(returning: -1)
                return
            }
            defer { DDNetLobbyPingDestroy(request) }
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                var state: Int32 = 0
                var latency: Int32 = -1
                if DDNetLobbyPingPoll(request, &state, &latency) != 0 {
                    _ = DDNetLobbyPingCancel(request)
                    continuation.resume(returning: -1)
                    return
                }
                if state == 1 {
                    continuation.resume(returning: Int(latency))
                    return
                }
                if state != 0 {
                    continuation.resume(returning: -1)
                    return
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            _ = DDNetLobbyPingCancel(request)
            continuation.resume(returning: -1)
        }
    }
}

private func lookupLobbyPlayer(_ name: String) async -> String? {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            var buffer = [CChar](repeating: 0, count: 129)
            let status = buffer.withUnsafeMutableBufferPointer { pointer in
                name.withCString { DDNetLobbyLookupPlayer($0, pointer.baseAddress, 129) }
            }
            let canonical = status == 0 ? String(cString: buffer) : ""
            continuation.resume(returning: canonical.isEmpty ? nil : canonical)
        }
    }
}

private struct FriendProfileFetch: Sendable {
    let date: String
    let skinName: String
    let clan: String
    let colorBody: Int?
    let colorFeet: Int?
}

// DDStats friend profile through the C ABI; the blocking call runs on a
// global queue (same pattern as lobbyPingOne / lookupLobbyPlayer), never
// on the main thread. Non-OK statuses (incl. NOT_FOUND / NETWORK_ERROR)
// map to nil so callers keep their retry/merge behaviour.
private func fetchFriendProfile(_ name: String) async -> FriendProfileFetch? {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            var lastSeen = [CChar](repeating: 0, count: 16)
            var skinName = [CChar](repeating: 0, count: 256)
            var clan = [CChar](repeating: 0, count: 256)
            var flags: Int32 = 0
            var colorBody: Int32 = 0
            var colorFeet: Int32 = 0
            let status = lastSeen.withUnsafeMutableBufferPointer { lastSeenPtr in
                skinName.withUnsafeMutableBufferPointer { skinPtr in
                    clan.withUnsafeMutableBufferPointer { clanPtr in
                        name.withCString {
                            DDNetLobbyFetchFriendProfile($0, lastSeenPtr.baseAddress, 16,
                                skinPtr.baseAddress, 256, clanPtr.baseAddress, 256,
                                &flags, &colorBody, &colorFeet)
                        }
                    }
                }
            }
            guard status == 0 else {
                continuation.resume(returning: nil)
                return
            }
            continuation.resume(returning: FriendProfileFetch(
                date: String(cString: lastSeen),
                skinName: String(cString: skinName).trimmingCharacters(in: .whitespaces),
                clan: String(cString: clan).trimmingCharacters(in: .whitespaces),
                colorBody: flags & 1 != 0 ? Int(colorBody) : nil,
                colorFeet: flags & 2 != 0 ? Int(colorFeet) : nil))
        }
    }
}

@MainActor
private func supportedFrameRates() -> [Int] {
    let maximum = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }.max() ?? 60
    return Set([30, 60, maximum].filter { $0 <= maximum }).sorted(by: >)
}

@MainActor
private final class LobbySession: ObservableObject {
    @Published var error: String?
    @Published var abiMismatch = false
    @Published private(set) var demoRevision = 0
    private var pending = false

    init() {
        abiMismatch = DDNetLobbyAbiVersion() != lobbyAbiExpectedVersion
    }

    func start(server: String = "", followName: String = "", followClan: String = "", demo: URL? = nil) {
        guard !pending else { return }
        guard !abiMismatch else {
            error = "观战组件版本不匹配，请更新应用。"
            return
        }
        // Player name/clan and skin source stay platform-session parameters;
        // frame rate, auto-spectate, hide-HUD and vsync are read from the ABI
        // settings snapshot inside the bridge.
        let defaults = UserDefaults.standard
        let playerName = String((defaults.string(forKey: "playerName") ?? "").prefix(15))
        let playerClan = String((defaults.string(forKey: "playerClan") ?? "").prefix(11))
        let skinSource = Int32(max(0, min(3, defaults.integer(forKey: "skinSource"))))
        let skinUrl = defaults.string(forKey: "skinUrl") ?? ""
        let accepted: Bool
        if let demo {
            accepted = demo.path.withCString { path in
                playerName.withCString { name in
                    playerClan.withCString { clan in
                        skinUrl.withCString { url in DDNetLobbyStartDemo(path, name, clan, skinSource, url) == 0 }
                    }
                }
            }
        } else {
            accepted = server.withCString { server in
                followName.withCString { followName in
                    followClan.withCString { followClan in
                        playerName.withCString { name in
                            playerClan.withCString { clan in
                                skinUrl.withCString { url in
                                    DDNetLobbyStartSpectate(server, followName, followClan, name, clan, skinSource, url) == 0
                                }
                            }
                        }
                    }
                }
            }
        }
        pending = accepted
        if !accepted { error = "无法启动观战或回放。" }
    }

    func didReturn(error: String?) {
        pending = false
        demoRevision += 1
        self.error = error
    }
}

private struct LobbyRoot: View {
    @AppStorage("appearance") private var appearance = 0
    @ObservedObject var session: LobbySession
    private static var testOverlayShown = false
    private static var testSessionStarted = false

    var body: some View {
        LobbyTabs()
            .environmentObject(session)
            .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
            .onAppear {
                let environment = ProcessInfo.processInfo.environment
                if !Self.testSessionStarted, let server = environment["QM_TEST_SERVER"], !server.isEmpty {
                    Self.testSessionStarted = true
                    session.start(server: server)
                }
                if !Self.testOverlayShown, let delay = Double(environment["QM_SHOW_OVERLAY_AFTER"] ?? "") {
                    Self.testOverlayShown = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { ddnetShowSpectatorOverlay() }
                }
                if !Self.testOverlayShown, environment["QM_SHOW_OVERLAY"] == "1" {
                    Self.testOverlayShown = true
                    ddnetShowSpectatorOverlay()
                }
            }
            .alert("观战", isPresented: Binding(get: { session.error != nil }, set: { if !$0 { session.error = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(session.error ?? "") }
            .alert("版本不兼容", isPresented: $session.abiMismatch) {
                Button("好", role: .cancel) {}
            } message: { Text("观战组件版本与大厅不匹配，请更新应用后再试。") }
    }
}

private final class LobbyController: UIHostingController<LobbyRoot> {
    let session: LobbySession

    init() {
        session = LobbySession()
        super.init(rootView: LobbyRoot(session: session))
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("LobbyController is created by the engine") }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var prefersStatusBarHidden: Bool { false }
}

@_cdecl("DDNetCreateLobby")
func createLobby() -> UnsafeMutableRawPointer {
    MainActor.assumeIsolated {
        Unmanaged.passRetained(LobbyController()).toOpaque()
    }
}

@_cdecl("DDNetLobbyDidReturn")
func lobbyDidReturn(_ controller: UnsafeMutableRawPointer, _ error: UnsafePointer<CChar>) {
    let message = String(validatingUTF8: error).flatMap { $0.isEmpty ? nil : $0 }
    MainActor.assumeIsolated {
        Unmanaged<LobbyController>.fromOpaque(controller).takeUnretainedValue().session.didReturn(error: message)
    }
}

struct LobbyTabs: View {
    private enum Tab { case servers, friends, community, demos }

    @State private var selectedTab = Tab.servers
    @State private var settings = false
    @State private var servers: [Server] = []
    @State private var directoryLoaded = false
    @State private var selectedCommunity = ""
    @State private var serverSearch = ""
    @State private var communitySummaries: [CommunitySummary] = []
    @State private var pings: [String: Int] = [:]

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                ServerBrowser(servers: $servers, loaded: $directoryLoaded, community: $selectedCommunity,
                              pings: $pings, search: $serverSearch, communities: $communitySummaries)
                    .toolbar {
                        Button("设置", systemImage: "gearshape") { settings = true }
                            .labelStyle(.iconOnly)
                    }
            }
            .tabItem { Label("服务器", systemImage: "server.rack") }
            .tag(Tab.servers)

            NavigationStack {
                FriendList(servers: servers, directoryLoaded: directoryLoaded, pings: $pings, settings: $settings)
            }
                .tabItem { Label("好友", systemImage: "person.2") }
                .tag(Tab.friends)

            NavigationStack {
                List(communitySummaries) { community in
                    Button {
                        serverSearch = ""
                        selectedCommunity = community.id
                        selectedTab = .servers
                    } label: {
                        LabeledContent(community.name, value: "\(community.servers) 服 · \(community.players) 人")
                    }
                }
                .navigationTitle("社区")
                .toolbar {
                    Button("设置", systemImage: "gearshape") { settings = true }
                        .labelStyle(.iconOnly)
                }
            }
            .tabItem { Label("社区", systemImage: "square.grid.2x2") }
            .tag(Tab.community)

            NavigationStack { DemoLibrary(settings: $settings) }
                .tabItem { Label("回放", systemImage: "play.rectangle") }
                .tag(Tab.demos)
        }
        .sheet(isPresented: $settings) {
            NavigationStack { LobbySettings(clearPings: { pings.removeAll() }) }
        }
        .task {
            guard let tab = ProcessInfo.processInfo.environment["QM_TEST_TAB"] else { return }
            let delay = ProcessInfo.processInfo.environment["QM_TEST_TAB_DELAY"].flatMap(Double.init) ?? 5
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            switch tab {
            case "friends": selectedTab = .friends
            case "community": selectedTab = .community
            case "demos": selectedTab = .demos
            case "settings": settings = true
            default: break
            }
        }
    }
}

private struct CommunitySummary: Identifiable {
    let id: String
    let name: String
    let servers: Int
    let players: Int
}

private struct LobbySnapshot: Decodable {
    let revision: UInt64?
    let loading: Bool
    let communities: [LobbyCommunity]?
    let servers: [LobbyServer]?
}

private struct LobbyCommunity: Decodable {
    let id: String
    let name: String
    let servers: Int
    let players: Int
}

private struct LobbyServer: Decodable {
    let address: String
    let connectAddress: String
    let name: String
    let map: String
    let gameType: String
    let community: String
    let players: Int
    let maxPlayers: Int
    let pingMs: Int?
    let flags: Int?
    let location: String?
    let clients: [LobbyClient]?
}

private struct LobbyClient: Decodable {
    let name: String
    let clan: String
    let skin: String?
    let colorBody: Int?
    let colorFeet: Int?
}

private struct ServerClient: Hashable {
    let name: String
    let clan: String
    let skinName: String
    let colorBody: Int?
    let colorFeet: Int?
}

private struct Server: Identifiable, Hashable {
    let id: String
    let name: String
    let map: String
    let mode: String
    let players: Int
    let capacity: Int
    let clients: [ServerClient]
    let community: String
    let pingAddress: String
    var pingMs: Int = -2
    var flags: Int = 0
    let location: String
}

private struct LobbyViewFriendServer: Decodable {
    let address: String
    let clientName: String
    let clientClan: String
    let pingMs: Int?
}

private struct LobbyViewFriend: Decodable {
    let name: String
    let clan: String
    let pinned: Int
    let online: Int
    let lastSeen: String
    let servers: [LobbyViewFriendServer]?
}

private struct LobbyFriendGroup: Decodable {
    let key: String
    let friends: [LobbyViewFriend]?
}

private struct LobbyView: Decodable {
    let revision: UInt64?
    let loading: Bool?
    let servers: [LobbyServer]?
    let friendGroups: [LobbyFriendGroup]?
    let friendOnlineCount: Int?
}

private func lobbyServerRevision() -> (revision: UInt64, loading: Bool)? {
    var revision: UInt64 = 0
    var loading: Int32 = 0
    guard DDNetLobbyServerRevision(&revision, &loading) == 0 else { return nil }
    return (revision, loading != 0)
}

private func lobbySnapshotData() throws -> Data {
    var length: Int32 = 0
    guard DDNetLobbyServerSnapshot(nil, 0, &length) == 0, length > 0 else {
        throw URLError(.cannotParseResponse)
    }
    var buffer = [CChar](repeating: 0, count: Int(length))
    let status = buffer.withUnsafeMutableBufferPointer { pointer in
        DDNetLobbyServerSnapshot(pointer.baseAddress, length, &length)
    }
    guard status == 0 else { throw URLError(.cannotParseResponse) }
    return Data(bytes: buffer, count: Int(length))
}

private func lobbyViewData() throws -> Data {
    var length: Int32 = 0
    guard DDNetLobbyView(nil, 0, &length) == 0, length > 0 else {
        throw URLError(.cannotParseResponse)
    }
    var buffer = [CChar](repeating: 0, count: Int(length))
    let status = buffer.withUnsafeMutableBufferPointer { pointer in
        DDNetLobbyView(pointer.baseAddress, length, &length)
    }
    guard status == 0 else { throw URLError(.cannotParseResponse) }
    return Data(bytes: buffer, count: Int(length))
}

private func setLobbyQuery(_ fields: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: fields),
          let json = String(data: data, encoding: .utf8) else { return }
    _ = json.withCString { DDNetLobbyQuerySet($0) }
}

private func replaceLobbyFriends(_ friends: [String], pinned: Set<String>) {
    let query = friends.map { ["name": $0, "clan": "", "pinned": pinned.contains($0)] as [String: Any] }
    guard let data = try? JSONSerialization.data(withJSONObject: query),
          let json = String(data: data, encoding: .utf8) else { return }
    _ = json.withCString { DDNetLobbyFriendsReplace($0) }
}

private func fetchLobbyView() -> LobbyView? {
    guard let data = try? lobbyViewData() else { return nil }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try? decoder.decode(LobbyView.self, from: data)
}

private func lobbyViewServers(_ view: LobbyView) -> [Server] {
    (view.servers ?? []).compactMap { entry in
        let connect = entry.connectAddress.isEmpty ? entry.address : entry.connectAddress
        guard !entry.name.isEmpty, !entry.address.isEmpty else { return nil }
        return Server(id: connect, name: entry.name, map: entry.map,
                      mode: entry.gameType, players: max(0, entry.players),
                      capacity: max(0, entry.maxPlayers),
                      clients: (entry.clients ?? []).compactMap { player in
                          guard !player.name.isEmpty else { return nil }
                          return ServerClient(name: player.name, clan: player.clan,
                                              skinName: player.skin ?? "",
                                              colorBody: player.colorBody,
                                              colorFeet: player.colorFeet)
                      }, community: entry.community.isEmpty ? "other" : entry.community,
                      pingAddress: entry.address, pingMs: entry.pingMs ?? -2,
                      flags: entry.flags ?? 0, location: entry.location ?? "")
    }
}
private struct ServerBrowser: View {
    @EnvironmentObject private var session: LobbySession
    @Binding var servers: [Server]
    @State private var error = false
    @State private var loading = false
    @Binding var loaded: Bool
    @AppStorage("occupiedOnly") private var occupiedOnly = true
    @AppStorage("sortByPing") private var sortByPing = false
    @AppStorage("pingCacheRevision") private var pingCacheRevision = 0
    @Binding var community: String
    @Binding var pings: [String: Int]
    @Binding var search: String
    @Binding var communities: [CommunitySummary]
    @State private var displayed: [Server] = []
    @State private var lastServerRevision: UInt64?
    @State private var lastViewRevision: UInt64?
    @State private var lastViewFingerprint = ""

    private var viewFingerprint: String {
        let pingPart = pings.keys.sorted().map { "\($0)=\(pings[$0] ?? 0)" }.joined(separator: ",")
        return [search, community, String(occupiedOnly), String(sortByPing), pingPart].joined(separator: "|")
    }

    private func refreshView() {
        setLobbyQuery([
            "server_search": search,
            "server_community": community,
            "only_non_empty": occupiedOnly,
            "server_sort": sortByPing ? "ping" : "players",
            "pings": pings,
        ])
        let fingerprint = viewFingerprint
        // Revision short-circuit: unchanged server data + unchanged query
        // skips the lobby-view rebuild; loading is still honoured by reload().
        if lastViewFingerprint == fingerprint, let revision = lastViewRevision,
           let current = lobbyServerRevision(), current.revision == revision {
            return
        }
        if let view = fetchLobbyView() {
            displayed = lobbyViewServers(view)
            lastViewRevision = view.revision
            lastViewFingerprint = fingerprint
        }
    }

    var body: some View {
        let addresses = Array(Set(displayed.prefix(80).map(\.pingAddress))).sorted()
        List {
            Picker("社区", selection: $community) {
                Text("全部社区").tag("")
                ForEach(communities) { item in Text(item.name).tag(item.id) }
            }.pickerStyle(.menu)
            ForEach(displayed) { server in
                NavigationLink(value: server) {
                    LabeledContent {
                        VStack(alignment: .trailing) {
                            Text(server.capacity > 0 ? "\(server.players)/\(server.capacity)" : "\(server.players)")
                                .accessibilityLabel("\(server.players) 位玩家")
                            if server.pingMs >= 0 {
                                Text("\(server.pingMs) ms").font(.caption).foregroundStyle(.secondary)
                            } else if server.pingMs == -1 {
                                Text("—").font(.caption).foregroundStyle(.secondary)
                            }
                        }.monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(server.name).font(.headline)
                            Text([server.map, server.mode].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .overlay {
            if displayed.isEmpty {
                if loading || (!loaded && !error) {
                    ProgressView("正在加载服务器")
                } else if error && servers.isEmpty {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text("无法获取服务器列表。")
                    } actions: {
                        Button("重试") { Task { await reload() } }
                    }
                } else {
                    ContentUnavailableView("没有匹配的服务器", systemImage: "magnifyingglass")
                        .allowsHitTesting(false)
                }
            }
        }
        .safeAreaInset(edge: .top) {
            if error && !servers.isEmpty {
                Text("刷新失败 · 显示上次结果")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 6).background(.bar)
            }
        }
        .navigationTitle("服务器")
        .searchable(text: $search, prompt: "服务器、地图或模式")
        .refreshable { await reload() }
        .task { if !loaded { await reload() } }
        .task(id: [String(pingCacheRevision)] + addresses) { await loadLobbyPings(addresses, into: $pings); refreshView() }
        .onChange(of: search) { _, _ in refreshView() }
        .onChange(of: community) { _, _ in refreshView() }
        .onChange(of: occupiedOnly) { _, _ in refreshView() }
        .onChange(of: sortByPing) { _, _ in refreshView() }
        .onChange(of: pings) { _, _ in refreshView() }
        .navigationDestination(for: Server.self) { server in
            List {
                Section("服务器") {
                    LabeledContent("地图", value: server.map.isEmpty ? "未知" : server.map)
                    LabeledContent("模式", value: server.mode.isEmpty ? "未知" : server.mode)
                    LabeledContent("在线", value: "\(server.players)")
                    LabeledContent("社区", value: communities.first { $0.id == server.community }?.name ?? server.community)
                    if !server.location.isEmpty {
                        LabeledContent("地区", value: server.location)
                    }
                    if server.flags & 1 != 0 {
                        LabeledContent("密码", value: "需要")
                    }
                    if server.pingMs >= 0 {
                        LabeledContent("延迟", value: "\(server.pingMs) ms")
                    } else if server.pingMs == -1 {
                        LabeledContent("延迟", value: "—")
                    }
                }
                Section {
                    Button("进入服务器", systemImage: "play.fill") { session.start(server: server.id) }
                    ShareLink(item: server.id) { Label("分享服务器地址", systemImage: "square.and.arrow.up") }
                }
            }
            .navigationTitle(server.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @MainActor
    private func reload() async {
        guard !loading, DDNetLobbyServerRefresh() == 0 else { return }
        loading = true
        defer { loading = false }
        do {
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline {
                let data = try lobbySnapshotData()
                let decoder = JSONDecoder()
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                let entries = try decoder.decode(LobbySnapshot.self, from: data)
                // Revision short-circuit: still exit polling on loading, but
                // skip rebuilding the list when the data revision is unchanged.
                if let revision = entries.revision, revision == lastServerRevision, !servers.isEmpty {
                    loaded = true
                    error = false
                    return
                }
                lastServerRevision = entries.revision
                guard !entries.loading else {
                    try await Task.sleep(nanoseconds: 150_000_000)
                    continue
                }
                communities = (entries.communities ?? []).map {
                    CommunitySummary(id: $0.id, name: $0.name, servers: $0.servers, players: $0.players)
                }
                servers = (entries.servers ?? []).compactMap { entry in
                    let connect = entry.connectAddress.isEmpty ? entry.address : entry.connectAddress
                    guard !entry.name.isEmpty, !entry.address.isEmpty else { return nil }
                    return Server(id: connect, name: entry.name, map: entry.map,
                                  mode: entry.gameType, players: max(0, entry.players),
                                  capacity: max(0, entry.maxPlayers),
                                  clients: (entry.clients ?? []).compactMap { player in
                                      guard !player.name.isEmpty else { return nil }
                                      return ServerClient(name: player.name, clan: player.clan,
                                                          skinName: player.skin ?? "",
                                                          colorBody: player.colorBody,
                                                          colorFeet: player.colorFeet)
                                  }, community: entry.community.isEmpty ? "other" : entry.community,
                                  pingAddress: entry.address,
                                  flags: entry.flags ?? 0, location: entry.location ?? "")
                }
                // guard is after the short-circuit above: an unchanged
                // revision keeps the previous non-empty list.
                guard !servers.isEmpty else { throw URLError(.zeroByteResource) }
                if !community.isEmpty && !servers.contains(where: { $0.community == community }) { community = "" }
                error = false
                loaded = true
                refreshView()
                return
            }
            throw URLError(.timedOut)
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }
}

@MainActor
private func loadLobbyPings(_ addresses: [String], into pings: Binding<[String: Int]>) async {
    let pending = addresses.filter { pings.wrappedValue[$0] == nil }
    // ABI async ping (states 1=READY carries latency; 2/4 become -1 so the
    // lobby view renders measured-no-response distinctly).
    for start in stride(from: 0, to: pending.count, by: 12) {
        guard !Task.isCancelled else { return }
        let batch = pending[start..<min(start + 12, pending.count)]
        let results = await withTaskGroup(of: (String, Int).self) { group in
            for address in batch {
                group.addTask { (address, await lobbyPingOne(address)) }
            }
            var collected: [(String, Int)] = []
            for await result in group { collected.append(result) }
            return collected
        }
        guard !Task.isCancelled else { return }
        pings.wrappedValue.merge(results, uniquingKeysWith: { _, new in new })
    }
}

private struct FriendList: View {
    private struct LastSeen: Codable {
        let date: String
        let retryAt: Date
        var skinName: String? = nil
        var clan: String? = nil
        var colorBody: Int? = nil
        var colorFeet: Int? = nil
    }

    private struct Profile: Sendable {
        let date: String
        let skinName: String
        let clan: String
        let colorBody: Int?
        let colorFeet: Int?
    }
    private enum Presence: String, CaseIterable {
        case all = "全部"
        case online = "在线"
        case offline = "离线"
    }

    @EnvironmentObject private var session: LobbySession
    let servers: [Server]
    let directoryLoaded: Bool
    @Binding var pings: [String: Int]
    @Binding var settings: Bool
    @AppStorage("pingCacheRevision") private var pingCacheRevision = 0
    @AppStorage("friends") private var saved = ""
    @AppStorage("pinnedFriends") private var savedPins = ""
    @AppStorage("friendLastSeen") private var savedLastSeen = Data()
    @State private var lastSeen: [String: LastSeen] = [:]
    @State private var presence = Presence.all
    @State private var search = ""
    @State private var name = ""
    @State private var adding = false
    @State private var addError: String?
    @State private var lookingUp = false
    @State private var importing = false
    @State private var importMessage: String?
    @State private var friendAddresses: [String: [String]] = [:]
    @State private var expandedFriends: Set<String> = []
    @State private var lastFriendRevision: UInt64?
    @State private var lastFriendFingerprint = ""

    private var friends: [String] { saved.split(separator: "\n").map(String.init) }
    private var pins: Set<String> { Set(savedPins.split(separator: "\n").map(String.init)) }
    private var onlineNames: Set<String> { Set(friendAddresses.keys) }
    private var directoryFingerprint: Int {
        servers.reduce(17) { ($0 &* 31) &+ $1.id.hashValue &+ $1.players }
    }
    @State private var friendGroups: [LobbyFriendGroup] = []

    private func refreshView() {
        replaceLobbyFriends(friends, pinned: pins)
        var lastSeenDates: [String: String] = [:]
        for (name, entry) in lastSeen where !entry.date.isEmpty {
            lastSeenDates[name.lowercased()] = entry.date
        }
        let filterName: String
        switch presence {
        case .online: filterName = "online"
        case .offline: filterName = "offline"
        case .all: filterName = "all"
        }
        setLobbyQuery([
            "friend_search": search,
            "friend_filter": filterName,
            "presence_known": directoryLoaded,
            "friend_last_seen": lastSeenDates,
            "pings": pings,
        ])
        let lastSeenPart = lastSeenDates.keys.sorted().map { "\($0)=\(lastSeenDates[$0] ?? "")" }.joined(separator: ",")
        let pingPart = pings.keys.sorted().map { "\($0)=\(pings[$0] ?? 0)" }.joined(separator: ",")
        let fingerprint = [saved, savedPins, search, filterName, String(directoryLoaded), lastSeenPart, pingPart].joined(separator: "|")
        if lastFriendFingerprint == fingerprint, let revision = lastFriendRevision,
           let current = lobbyServerRevision(), current.revision == revision {
            return
        }
        guard let view = fetchLobbyView() else { return }
        lastFriendRevision = view.revision
        lastFriendFingerprint = fingerprint
        friendGroups = view.friendGroups ?? []
        var addresses: [String: [String]] = [:]
        for group in friendGroups {
            for friend in group.friends ?? [] where friend.online != 0 {
                addresses[friend.name.lowercased()] = (friend.servers ?? []).map(\.address)
            }
        }
        friendAddresses = addresses
    }

    var body: some View {
        let addresses = Array(Set(friendAddresses.values.flatMap { $0 })).sorted()
        List {
            if directoryLoaded && !friends.isEmpty {
                Picker("好友状态", selection: $presence) {
                    ForEach(Presence.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
            ForEach(friendGroups, id: \.key) { group in
                friendSection(group.key == "pinned" ? "置顶" : group.key == "online" ? "在线" : group.key == "offline" ? "离线" : "状态未知",
                              friendsInGroup: group.friends ?? [])
            }
        }
        .task(id: friends.filter { !onlineNames.contains($0.lowercased()) }) {
            await loadLastSeen(for: friends.filter { !onlineNames.contains($0.lowercased()) })
            refreshView()
        }
        .task(id: saved + "|" + savedPins + "|" + String(directoryFingerprint)) {
            refreshView()
        }
        .task(id: [String(pingCacheRevision)] + addresses) { await loadLobbyPings(addresses, into: $pings); refreshView() }
        .onChange(of: search) { _, _ in refreshView() }
        .onChange(of: presence) { _, _ in refreshView() }
        .onChange(of: pings) { _, _ in refreshView() }
        .overlay {
            if friendGroups.allSatisfy({ ($0.friends ?? []).isEmpty }) {
                ContentUnavailableView(friends.isEmpty ? "暂无好友" : "没有匹配的好友", systemImage: "person.2")
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("好友")
        .searchable(text: $search, prompt: "玩家名")
        .toolbar {
            Button("设置", systemImage: "gearshape") { settings = true }
                .labelStyle(.iconOnly)
            Button("导入好友", systemImage: "square.and.arrow.down") {
                importing = true
            }
            .labelStyle(.iconOnly)
            Button("添加好友", systemImage: "plus") {
                name = ""
                addError = nil
                lookingUp = false
                adding = true
            }
            .labelStyle(.iconOnly)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                guard url.pathExtension.lowercased() == "cfg" else { throw CocoaError(.fileReadUnsupportedScheme) }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let limit = 4 * 1024 * 1024
                let data = try file.read(upToCount: limit + 1) ?? Data()
                guard data.count <= limit, let text = String(data: data, encoding: .utf8) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let pattern = #/^[ \t]*add_friend[ \t]+("(?:\\.|[^"\\])*"|[^\s"#;]+)(?=[ \t#]|$)/#
                var seen = Set(friends.map { $0.lowercased() })
                let added = text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                    guard let match = line.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
                        .firstMatch(of: pattern) else { return nil }
                    let token = match.1
                    let player = token.hasPrefix("\"")
                        ? token.dropFirst().dropLast().replacingOccurrences(of: #"\\(["\\])"#, with: "$1", options: .regularExpression)
                        : String(token)
                    guard !player.isEmpty, seen.insert(player.lowercased()).inserted else { return nil }
                    return player
                }
                saved = (friends + added).joined(separator: "\n")
                importMessage = "已导入 \(added.count) 位好友"
            } catch {
                importMessage = "无法读取好友配置。请选择 4 MiB 以内的 UTF-8 CFG 文件。"
            }
        }
        .alert("导入好友", isPresented: Binding(
            get: { importMessage != nil },
            set: { if !$0 { importMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
        .alert("添加好友", isPresented: $adding) {
            TextField("玩家名", text: $name)
            Button("取消", role: .cancel) {}
            Button(lookingUp ? "查询中…" : "添加") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !lookingUp, !value.isEmpty, !value.contains(where: \.isNewline) else { return }
                lookingUp = true
                addError = nil
                Task {
                    // Official exact-ID lookup through the ABI; only the
                    // canonical player name it returns is stored.
                    let canonical = await lookupLobbyPlayer(value)
                    lookingUp = false
                    guard let canonical, !canonical.isEmpty else {
                        addError = "未找到该玩家，请检查玩家名后重试。"
                        return
                    }
                    if friends.contains(where: { $0.caseInsensitiveCompare(canonical) == .orderedSame }) {
                        addError = "该好友已在列表中"
                        return
                    }
                    saved = (friends + [canonical]).joined(separator: "\n")
                    adding = false
                }
            }
            .disabled(lookingUp)
        }
        .alert("添加好友", isPresented: Binding(
            get: { addError != nil },
            set: { if !$0 { addError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(addError ?? "")
        }
    }

    @MainActor
    private func loadLastSeen(for names: [String]) async {
        lastSeen = (try? JSONDecoder().decode([String: LastSeen].self, from: savedLastSeen)) ?? [:]
        let pending = names.filter { (lastSeen[$0]?.retryAt ?? .distantPast) <= Date() }
        for start in stride(from: 0, to: pending.count, by: 4) {
            guard !Task.isCancelled else { return }
            let batch = pending[start..<min(start + 4, pending.count)]
            let updates = await withTaskGroup(of: (String, Profile?).self) { group in
                for name in batch {
                    group.addTask {
                        // Profile data comes from the C ABI bridge; an empty
                        // last_seen there means no date (previous value kept
                        // through the merge below, as before).
                        guard let profile = await fetchFriendProfile(name) else { return (name, nil) }
                        return (name, Profile(
                            date: profile.date,
                            skinName: profile.skinName,
                            clan: profile.clan,
                            colorBody: profile.colorBody,
                            colorFeet: profile.colorFeet))
                    }
                }
                var results: [(String, Profile?)] = []
                for await result in group { results.append(result) }
                return results
            }
            guard !Task.isCancelled else { return }
            for (name, profile) in updates {
                let previous = lastSeen[name]
                lastSeen[name] = LastSeen(
                    date: profile?.date ?? previous?.date ?? "",
                    retryAt: Date().addingTimeInterval(profile == nil ? 1800 : 86400),
                    skinName: profile?.skinName ?? previous?.skinName,
                    clan: profile?.clan ?? previous?.clan,
                    colorBody: profile?.colorBody ?? previous?.colorBody,
                    colorFeet: profile?.colorFeet ?? previous?.colorFeet
                )
            }
            lastSeen = lastSeen.filter { friends.contains($0.key) }
            if let data = try? JSONEncoder().encode(lastSeen) { savedLastSeen = data }
        }
    }

    @ViewBuilder
    private func friendSection(_ title: String, friendsInGroup: [LobbyViewFriend]) -> some View {
        if !friendsInGroup.isEmpty {
            Section(title) {
                ForEach(friendsInGroup, id: \.name) { viewFriend in
                    let friend = viewFriend.name
                    let pingByAddress = Dictionary(uniqueKeysWithValues: (viewFriend.servers ?? []).map { ($0.address, $0.pingMs ?? -2) })
                    let matches = servers.filter { pingByAddress[$0.pingAddress] != nil }.map { server -> Server in
                        var enriched = server
                        enriched.pingMs = pingByAddress[server.pingAddress] ?? -2
                        return enriched
                    }
                    let client = matches.compactMap { server in
                        server.clients.first { $0.name.caseInsensitiveCompare(friend) == .orderedSame }
                    }.first
                    let profile = lastSeen[friend]
                    let skinName = (client?.skinName).flatMap { $0.isEmpty ? nil : $0 }
                        ?? (profile?.skinName).flatMap { $0.isEmpty ? nil : $0 }
                        ?? "default"
                    let clan = (client?.clan).flatMap { $0.isEmpty ? nil : $0 }
                        ?? (profile?.clan).flatMap { $0.isEmpty ? nil : $0 }
                        ?? ""
                    HStack(alignment: .top, spacing: 10) {
                        TeeAvatar(
                            skinName: skinName,
                            colorBody: client?.colorBody ?? profile?.colorBody,
                            colorFeet: client?.colorFeet ?? profile?.colorFeet
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Label(clan.isEmpty ? friend : "\(friend) [\(clan)]",
                                  systemImage: matches.isEmpty ? "person.crop.circle" : "person.crop.circle.badge.checkmark")
                            if matches.count > 1 {
                                Button {
                                    if expandedFriends.contains(friend) {
                                        expandedFriends.remove(friend)
                                    } else {
                                        expandedFriends.insert(friend)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("在线 · \(matches.count) 个服务器")
                                        Image(systemName: expandedFriends.contains(friend) ? "chevron.up" : "chevron.down")
                                    }
                                }
                                .font(.caption)
                                .buttonStyle(.borderless)
                                .accessibilityLabel(expandedFriends.contains(friend) ? "收起服务器" : "展开 \(matches.count) 个服务器")
                            }
                            if matches.isEmpty, let date = profile?.date, !date.isEmpty {
                                Text("上次在线 \(date)").font(.caption).foregroundStyle(.secondary)
                            }
                            if matches.count == 1, let server = matches.first {
                                serverLink(server, friend: friend, client: client)
                            } else if matches.count > 1, expandedFriends.contains(friend) {
                                ForEach(matches) { server in
                                    serverLink(server, friend: friend, client: client)
                                }
                            }
                        }
                    }
                    .contextMenu {
                        Button(viewFriend.pinned != 0 ? "取消置顶" : "置顶",
                               systemImage: viewFriend.pinned != 0 ? "pin.slash" : "pin") {
                            var updated = pins
                            if !updated.insert(friend).inserted { updated.remove(friend) }
                            savedPins = updated.sorted().joined(separator: "\n")
                        }
                    }
                }
                .onDelete { offsets in
                    let removed = Set(offsets.map { friendsInGroup[$0].name })
                    saved = friends.filter { !removed.contains($0) }.joined(separator: "\n")
                    savedPins = pins.subtracting(removed).sorted().joined(separator: "\n")
                }
            }
        }
    }

    private func serverLink(_ server: Server, friend: String, client: ServerClient?) -> some View {
        Button {
            session.start(server: server.id, followName: friend, followClan: client?.clan ?? "")
        } label: {
            HStack {
                Label(server.name, systemImage: "eye")
                Spacer(minLength: 4)
                if server.pingMs >= 0 {
                    Text("\(server.pingMs) ms")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if server.pingMs == -1 {
                    Text("—")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.borderless)
    }
}

private struct DemoLibrary: View {
    private enum Folder: String, CaseIterable {
        case recordings = "手动录制与导入"
        case automatic = "自动录制"
        case replays = "精彩回放"
    }

    @EnvironmentObject private var session: LobbySession
    @Binding var settings: Bool
    @State private var files: [Folder: [URL]] = [:]
    @State private var importing = false
    @State private var error: String?
    private let demoType = UTType(filenameExtension: "demo") ?? .data

    var body: some View {
        List {
            ForEach(Folder.allCases, id: \.self) { folder in
                if let recordings = files[folder], !recordings.isEmpty {
                    Section(folder.rawValue) {
                        ForEach(recordings, id: \.self) { file in
                            Button(file.deletingPathExtension().lastPathComponent, systemImage: "play.circle") {
                                session.start(demo: file)
                            }
                            .contextMenu {
                                ShareLink(item: file) { Label("导出回放", systemImage: "square.and.arrow.up") }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if files.values.allSatisfy(\.isEmpty) { ContentUnavailableView("暂无回放", systemImage: "film") }
        }
        .navigationTitle("回放")
        .toolbar {
            Button("设置", systemImage: "gearshape") { settings = true }
                .labelStyle(.iconOnly)
            Button("导入回放", systemImage: "square.and.arrow.down") { importing = true }
                .labelStyle(.iconOnly)
        }
        .task(id: session.demoRevision) { refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [demoType]) { result in
            do {
                let source = try result.get()
                let accessing = source.startAccessingSecurityScopedResource()
                defer { if accessing { source.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: source)
                defer { try? handle.close() }
                guard source.pathExtension.lowercased() == "demo",
                      try handle.read(upToCount: 7) == Data([84, 87, 68, 69, 77, 79, 0]) else {
                    error = "请选择有效的 DDNet Demo 文件。"
                    return
                }
                let folder = try directory()
                let stem = source.deletingPathExtension().lastPathComponent
                var target = folder.appendingPathComponent(source.lastPathComponent)
                var suffix = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    target = folder.appendingPathComponent("\(stem) (\(suffix)).demo")
                    suffix += 1
                }
                try FileManager.default.copyItem(at: source, to: target)
                refresh()
            } catch {
                self.error = error.localizedDescription
            }
        }
        .alert("无法导入回放", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func directory() throws -> URL {
        let folder = try documents().appendingPathComponent("demos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func refresh() {
        guard let folder = try? directory(), let documents = try? documents() else {
            files = [:]
            return
        }
        var paths = Set<String>()
        func recordings(in directories: [URL]) -> [URL] {
            directories.flatMap { directory in
                (try? FileManager.default.contentsOfDirectory(
                    at: directory.resolvingSymlinksInPath(),
                    includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                    options: .skipsHiddenFiles
                )) ?? []
            }
            .filter {
                $0.pathExtension.lowercased() == "demo" &&
                    (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true &&
                    paths.insert($0.path).inserted
            }
            .sorted {
                let first = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let second = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return first == second ? $0.path < $1.path : first > second
            }
        }
        files = [
            .recordings: recordings(in: [folder, documents.appendingPathComponent("Demos", isDirectory: true)]),
            .automatic: recordings(in: [folder.appendingPathComponent("auto", isDirectory: true)]),
            .replays: recordings(in: [folder.appendingPathComponent("replays", isDirectory: true)]),
        ]
    }

    private func documents() throws -> URL {
        try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }
}

private struct LobbySettings: View {
    @Environment(\.dismiss) private var dismiss
    let clearPings: () -> Void
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("occupiedOnly") private var occupiedOnly = true
    @AppStorage("sortByPing") private var sortByPing = false
    @AppStorage("pingCacheRevision") private var pingCacheRevision = 0
    // ABI settings are the single source of truth; @State only mirrors the
    // snapshot for rendering and forwards edits back through the bridge.
    @State private var frameRate = 0
    @State private var autoSpectate = true
    @State private var hideHud = false
    @State private var vsync = false
    @AppStorage("playerName") private var playerName = ""
    @AppStorage("playerClan") private var playerClan = ""
    @AppStorage("skinSource") private var skinSource = 0
    @AppStorage("skinUrl") private var skinUrl = ""

    var body: some View {
        Form {
            Section("外观") {
                Picker("主题", selection: $appearance) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                }
            }
            Section("玩家") {
                TextField("玩家名", text: $playerName)
                    .onChange(of: playerName) { _, value in
                        if value.count > 15 { playerName = String(value.prefix(15)) }
                    }
                TextField("战队名", text: $playerClan)
                    .onChange(of: playerClan) { _, value in
                        if value.count > 11 { playerClan = String(value.prefix(11)) }
                    }
            }
            Section("他人皮肤") {
                Picker("来源", selection: $skinSource) {
                    Text("官方").tag(0)
                    Text("社区").tag(1)
                    Text("不下载").tag(2)
                    Text("自定义 URL").tag(3)
                }
                if skinSource == 3 {
                    TextField("https://example.com/skin/", text: $skinUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                Text("只影响引擎内其他玩家的皮肤下载；大厅好友头像固定走官方皮肤库。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("观战") {
                Toggle("进服自动切自由视角", isOn: $autoSpectate)
                    .onChange(of: autoSpectate) { _, _ in applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync) }
                Toggle("隐藏观战触控 HUD", isOn: $hideHud)
                    .onChange(of: hideHud) { _, _ in applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync) }
                Toggle("垂直同步", isOn: $vsync)
                    .onChange(of: vsync) { _, _ in applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync) }
                let rates = supportedFrameRates()
                Picker("观战与回放帧率", selection: Binding(
                    get: { rates.contains(frameRate) ? frameRate : rates.first ?? 60 },
                    set: { frameRate = $0; applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync) }
                )) {
                    ForEach(rates, id: \.self) { rate in Text("\(rate) Hz").tag(rate) }
                }
            }
            .onAppear {
                if let seeded = readLobbySettings() {
                    frameRate = seeded.frameRate
                    autoSpectate = seeded.autoSpectate
                    hideHud = seeded.hideHud
                    vsync = seeded.vsync
                }
            }
            Section("服务器") {
                Toggle("只显示有玩家的服务器", isOn: $occupiedOnly)
                Toggle("按 Ping 排序", isOn: $sortByPing)
                Button("清除 Ping 缓存") {
                    clearPings()
                    pingCacheRevision += 1
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
}
