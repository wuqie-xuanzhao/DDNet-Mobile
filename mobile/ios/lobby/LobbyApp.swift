import SwiftUI
import UIKit
import UniformTypeIdentifiers

typealias EngineLaunch = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
    Int32, Bool, Bool, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, Bool) -> Bool

@_silgen_name("DDNetLobbyPing")
private func nativePing(_ address: UnsafePointer<CChar>) -> Int32

@MainActor
private func supportedFrameRates() -> [Int] {
    let maximum = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }.max() ?? 60
    return Set([30, 60, maximum].filter { $0 <= maximum }).sorted(by: >)
}

@MainActor
private final class LobbySession: ObservableObject {
    @Published var error: String?
    @Published private(set) var demoRevision = 0
    private var pending = false
    private let launch: EngineLaunch

    init(launch: @escaping EngineLaunch) {
        self.launch = launch
    }

    func start(server: String = "", followName: String = "", demo: URL? = nil) {
        guard !pending else { return }
        let defaults = UserDefaults.standard
        let rates = supportedFrameRates()
        let savedRate = defaults.integer(forKey: "frameRate")
        let rate = rates.contains(savedRate) ? savedRate : rates.first ?? 60
        let auto = defaults.object(forKey: "autoSpectate") as? Bool ?? true
        let playerName = String((defaults.string(forKey: "playerName") ?? "").prefix(15))
        let playerClan = String((defaults.string(forKey: "playerClan") ?? "").prefix(11))
        let skinSource = defaults.integer(forKey: "skinSource")
        let skinUrl = defaults.string(forKey: "skinUrl") ?? ""
        let vsync = defaults.bool(forKey: "vsync")
        let accepted = server.withCString { server in
            followName.withCString { followName in
                (demo?.path ?? "").withCString { demoPath in
                    playerName.withCString { name in
                        playerClan.withCString { clan in
                            skinUrl.withCString { url in
                                launch(server, followName, demoPath, Int32(rate), auto,
                                       defaults.bool(forKey: "hideHud"), name, clan,
                                       Int32(max(0, min(3, skinSource))), url, vsync)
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
    }
}

private final class LobbyController: UIHostingController<LobbyRoot> {
    let session: LobbySession

    init(launch: @escaping EngineLaunch) {
        session = LobbySession(launch: launch)
        super.init(rootView: LobbyRoot(session: session))
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("LobbyController is created by the engine") }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var prefersStatusBarHidden: Bool { false }
}

@_cdecl("DDNetCreateLobby")
func createLobby(_ launch: EngineLaunch) -> UnsafeMutableRawPointer {
    MainActor.assumeIsolated {
        Unmanaged.passRetained(LobbyController(launch: launch)).toOpaque()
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
    @State private var communityNames = [
        "ddnet": "DDraceNetwork", "kog": "King of Gores", "blockworlds": "Blockworlds",
        "unique": "Unique", "ntcn": "新中文社区", "axiom": "Axiom", "other": "其他社区",
    ]
    @State private var pings: [String: Int] = [:]

    private var communities: [CommunitySummary] {
        Dictionary(grouping: servers, by: \.community).map { id, servers in
            CommunitySummary(id: id, name: communityNames[id] ?? id, servers: servers.count,
                             players: servers.reduce(0) { $0 + $1.players })
        }.sorted { $0.servers == $1.servers ? $0.name < $1.name : $0.servers > $1.servers }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                ServerBrowser(servers: $servers, loaded: $directoryLoaded, community: $selectedCommunity,
                              communityNames: $communityNames, pings: $pings, search: $serverSearch, communities: communities)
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
                List(communities) { community in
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

private struct FriendQuery: Encodable {
    let name: String
    let clan: String
    let pinned: Bool
}

private struct FriendSnapshot: Decodable {
    let friends: [FriendPresenceEntry]?
}

private struct FriendPresenceEntry: Decodable {
    let name: String
    let serverAddress: String
    let online: Int
}

private func lobbyFriendPresence(friends: [String], pinned: Set<String>) -> [String: [String]] {
    let query = friends.map { FriendQuery(name: $0, clan: "", pinned: pinned.contains($0)) }
    guard let data = try? JSONEncoder().encode(query),
          let json = String(data: data, encoding: .utf8) else { return [:] }
    let status = json.withCString { DDNetLobbyFriendsReplace($0) }
    guard status == 0 else { return [:] }
    var length: Int32 = 0
    guard DDNetLobbyFriendsSnapshot(nil, 0, &length) == 0, length > 0 else { return [:] }
    var buffer = [CChar](repeating: 0, count: Int(length))
    let snapshotStatus = buffer.withUnsafeMutableBufferPointer { pointer in
        DDNetLobbyFriendsSnapshot(pointer.baseAddress, length, &length)
    }
    guard snapshotStatus == 0 else { return [:] }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard let snapshot = try? decoder.decode(FriendSnapshot.self, from: Data(bytes: buffer, count: Int(length))) else {
        return [:]
    }
    var result: [String: [String]] = [:]
    for entry in snapshot.friends ?? [] where entry.online != 0 && !entry.serverAddress.isEmpty {
        let key = entry.name.lowercased()
        var addresses = result[key] ?? []
        if !addresses.contains(entry.serverAddress) { addresses.append(entry.serverAddress) }
        result[key] = addresses
    }
    return result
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
    @Binding var communityNames: [String: String]
    @Binding var pings: [String: Int]
    @Binding var search: String
    let communities: [CommunitySummary]

    private var filtered: [Server] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return servers.filter {
            (!occupiedOnly || $0.players > 0) &&
            (community.isEmpty || $0.community == community) &&
            (text.isEmpty || [$0.name, $0.map, $0.mode].contains { $0.localizedCaseInsensitiveContains(text) })
        }
    }

    var body: some View {
        let matches = filtered
        let addresses = Array(Set(matches.prefix(80).map(\.pingAddress))).sorted()
        let displayed = sortByPing ? matches.sorted {
            let left = pings[$0.pingAddress, default: -1]
            let right = pings[$1.pingAddress, default: -1]
            return (left < 0 ? Int.max : left) < (right < 0 ? Int.max : right)
        } : matches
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
                            if let ping = pings[server.pingAddress] {
                                Text(ping < 0 ? "—" : "\(ping) ms").font(.caption).foregroundStyle(.secondary)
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
            if filtered.isEmpty {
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
        .task(id: [String(pingCacheRevision)] + addresses) { await loadLobbyPings(addresses, into: $pings) }
        .navigationDestination(for: Server.self) { server in
            List {
                Section("服务器") {
                    LabeledContent("地图", value: server.map.isEmpty ? "未知" : server.map)
                    LabeledContent("模式", value: server.mode.isEmpty ? "未知" : server.mode)
                    LabeledContent("在线", value: "\(server.players)")
                    LabeledContent("社区", value: communityNames[server.community] ?? server.community)
                    if let ping = pings[server.pingAddress] {
                        LabeledContent("延迟", value: ping < 0 ? "—" : "\(ping) ms")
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
                guard !entries.loading else {
                    try await Task.sleep(nanoseconds: 150_000_000)
                    continue
                }
                for entry in entries.communities ?? [] { communityNames[entry.id] = entry.name }
                var seen = Set<String>()
                servers = (entries.servers ?? []).compactMap { entry in
                    let connect = entry.connectAddress.isEmpty ? entry.address : entry.connectAddress
                    guard !entry.name.isEmpty, !entry.address.isEmpty,
                          seen.insert(entry.address).inserted else { return nil }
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
                                  pingAddress: entry.address)
                }.sorted { $0.players == $1.players
                    ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    : $0.players > $1.players }
                guard !servers.isEmpty else { throw URLError(.zeroByteResource) }
                if !community.isEmpty && !servers.contains(where: { $0.community == community }) { community = "" }
                error = false
                loaded = true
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
    for start in stride(from: 0, to: pending.count, by: 12) {
        guard !Task.isCancelled else { return }
        let batch = pending[start..<min(start + 12, pending.count)]
        let results = await withTaskGroup(of: (String, Int).self) { group in
            for address in batch {
                group.addTask {
                    let ping = await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos: .utility).async {
                            continuation.resume(returning: address.withCString { Int(nativePing($0)) })
                        }
                    }
                    return (address, ping)
                }
            }
            var results: [(String, Int)] = []
            for await result in group { results.append(result) }
            return results
        }
        guard !Task.isCancelled else { return }
        pings.wrappedValue.merge(results, uniquingKeysWith: { _, new in new })
    }
}

private struct FriendList: View {
    private struct Stats: Decodable {
        struct Entry: Decodable {
            let name: String?
            let lastSeen: String?
            let secondsPlayed: Int?
            let clan: String?
            let skinName: String?
            let skinColorBody: Int?
            let skinColorFeet: Int?
        }
        let recentPlayerInfo: [Entry]
    }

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
    @State private var importing = false
    @State private var importMessage: String?
    @State private var friendAddresses: [String: [String]] = [:]
    @State private var expandedFriends: Set<String> = []

    private var friends: [String] { saved.split(separator: "\n").map(String.init) }
    private var pins: Set<String> { Set(savedPins.split(separator: "\n").map(String.init)) }
    private var onlineNames: Set<String> { Set(friendAddresses.keys) }
    private var directoryFingerprint: Int {
        servers.reduce(17) { ($0 &* 31) &+ $1.id.hashValue &+ $1.players }
    }
    private var visible: [String] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let online = onlineNames
        return friends.filter {
            (query.isEmpty || $0.localizedCaseInsensitiveContains(query)) &&
                (!directoryLoaded || presence == .all || online.contains($0.lowercased()) == (presence == .online))
        }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        let pinned = pins
        let online = onlineNames
        let addresses = Array(Set(friendAddresses.values.flatMap { $0 })).sorted()
        let groups = Dictionary(grouping: visible.filter { !pinned.contains($0) }, by: { online.contains($0.lowercased()) })
        List {
            if directoryLoaded && !friends.isEmpty {
                Picker("好友状态", selection: $presence) {
                    ForEach(Presence.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
            friendSection("置顶", names: visible.filter(pinned.contains))
            friendSection("在线", names: groups[true] ?? [])
            friendSection(directoryLoaded ? "离线" : "状态未知", names: (groups[false] ?? []).sorted {
                (lastSeen[$0]?.date ?? "") > (lastSeen[$1]?.date ?? "")
            })
        }
        .task(id: friends.filter { !online.contains($0.lowercased()) }) {
            await loadLastSeen(for: friends.filter { !online.contains($0.lowercased()) })
        }
        .task(id: saved + "|" + savedPins + "|" + String(directoryFingerprint)) {
            let names = friends
            let pinned = pins
            friendAddresses = await Task.detached(priority: .userInitiated) {
                lobbyFriendPresence(friends: names, pinned: pinned)
            }.value
        }
        .task(id: [String(pingCacheRevision)] + addresses) { await loadLobbyPings(addresses, into: $pings) }
        .overlay {
            if visible.isEmpty {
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
            Button("添加") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty, !value.contains(where: \.isNewline),
                   !friends.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) {
                    saved = (friends + [value]).joined(separator: "\n")
                }
            }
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
                        var url = URLComponents()
                        url.scheme = "https"
                        url.host = "ddstats.tw"
                        url.path = "/player/json"
                        url.queryItems = [URLQueryItem(name: "player", value: name)]
                        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
                        guard let address = url.url else { return (name, nil) }
                        do {
                            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: address, timeoutInterval: 15))
                            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                                return (name, nil)
                            }
                            let decoder = JSONDecoder()
                            decoder.keyDecodingStrategy = .convertFromSnakeCase
                            let stats = try decoder.decode(Stats.self, from: data)
                            let best = stats.recentPlayerInfo
                                .filter { $0.name == name && $0.lastSeen?.firstMatch(of: #/^\d{4}-\d{2}-\d{2}$/#) != nil }
                                .max { left, right in
                                    let leftDate = left.lastSeen ?? ""
                                    let rightDate = right.lastSeen ?? ""
                                    if leftDate != rightDate { return leftDate < rightDate }
                                    return (left.secondsPlayed ?? 0) < (right.secondsPlayed ?? 0)
                                }
                            guard let best else { return (name, nil) }
                            return (name, Profile(
                                date: best.lastSeen ?? "",
                                skinName: best.skinName?.trimmingCharacters(in: .whitespaces) ?? "",
                                clan: best.clan?.trimmingCharacters(in: .whitespaces) ?? "",
                                colorBody: best.skinColorBody,
                                colorFeet: best.skinColorFeet
                            ))
                        } catch {
                            return (name, nil)
                        }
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
    private func friendSection(_ title: String, names: [String]) -> some View {
        if !names.isEmpty {
            Section(title) {
                ForEach(names, id: \.self) { friend in
                    let presenceAddresses = Set(friendAddresses[friend.lowercased()] ?? [])
                    let matches = servers.filter { presenceAddresses.contains($0.pingAddress) }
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
                                serverLink(server, friend: friend)
                            } else if matches.count > 1, expandedFriends.contains(friend) {
                                ForEach(matches) { server in
                                    serverLink(server, friend: friend)
                                }
                            }
                        }
                    }
                    .contextMenu {
                        Button(pins.contains(friend) ? "取消置顶" : "置顶",
                               systemImage: pins.contains(friend) ? "pin.slash" : "pin") {
                            var updated = pins
                            if !updated.insert(friend).inserted { updated.remove(friend) }
                            savedPins = updated.sorted().joined(separator: "\n")
                        }
                    }
                }
                .onDelete { offsets in
                    let removed = Set(offsets.map { names[$0] })
                    saved = friends.filter { !removed.contains($0) }.joined(separator: "\n")
                    savedPins = pins.subtracting(removed).sorted().joined(separator: "\n")
                }
            }
        }
    }

    private func serverLink(_ server: Server, friend: String) -> some View {
        Button {
            session.start(server: server.id, followName: friend)
        } label: {
            HStack {
                Label(server.name, systemImage: "eye")
                Spacer(minLength: 4)
                if let ping = pings[server.pingAddress] {
                    Text(ping < 0 ? "—" : "\(ping) ms")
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
    @AppStorage("frameRate") private var frameRate = 0
    @AppStorage("autoSpectate") private var autoSpectate = true
    @AppStorage("hideHud") private var hideHud = false
    @AppStorage("vsync") private var vsync = false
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
                Toggle("隐藏观战触控 HUD", isOn: $hideHud)
                Toggle("垂直同步", isOn: $vsync)
                let rates = supportedFrameRates()
                Picker("观战与回放帧率", selection: Binding(
                    get: { rates.contains(frameRate) ? frameRate : rates.first ?? 60 },
                    set: { frameRate = $0 }
                )) {
                    ForEach(rates, id: \.self) { rate in Text("\(rate) Hz").tag(rate) }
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
