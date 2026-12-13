import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
                applyLobbyGameOptions()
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

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                ServerBrowser(servers: $servers, loaded: $directoryLoaded, community: $selectedCommunity,
                              search: $serverSearch, communities: $communitySummaries)
                    .toolbar {
                        Button("设置", systemImage: "gearshape") { settings = true }
                            .labelStyle(.iconOnly)
                    }
            }
            .tabItem { Label("服务器", systemImage: "server.rack") }
            .tag(Tab.servers)

            NavigationStack {
                FriendList(servers: servers, directoryLoaded: directoryLoaded, settings: $settings)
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
            NavigationStack { LobbySettings(clearPings: { _ = DDNetLobbyClearPings() }) }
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

private struct ServerBrowser: View {
    @EnvironmentObject private var session: LobbySession
    @Binding var servers: [Server]
    @State private var error = false
    @State private var loading = false
    @Binding var loaded: Bool
    @AppStorage("occupiedOnly") private var occupiedOnly = true
    @AppStorage("sortByPing") private var sortByPing = false
    @AppStorage("pingCacheRevision") private var pingCacheRevision = 0
    @AppStorage("serverCountry") private var serverCountry = ""
    @AppStorage("serverMode") private var serverMode = ""
    @AppStorage("pinnedFilters") private var pinnedCsv = ""
    @State private var filterOpen = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var community: String
    @Binding var search: String
    @Binding var communities: [CommunitySummary]
    @State private var displayed: [Server] = []
    @State private var lastServerRevision: UInt64?
    @State private var lastViewRevision: UInt64?
    @State private var lastPingRevision: UInt64 = 0
    @State private var lastViewFingerprint = ""

    private var viewFingerprint: String {
        [search, community, serverCountry, serverMode, String(occupiedOnly), String(sortByPing), String(pingCacheRevision)].joined(separator: "|")
    }

    private func refreshView(forcePingUpdate: Bool = false) {
        setLobbyQuery([
            "server_search": search,
            "server_community": community,
            "server_country": serverCountry,
            "server_mode": serverMode,
            "only_non_empty": occupiedOnly,
            "include_clients": false,
            "server_sort": sortByPing ? "ping" : "players",
        ])
        let fingerprint = viewFingerprint
        if !forcePingUpdate, lastViewFingerprint == fingerprint, let revision = lastViewRevision,
           let current = lobbyFullRevision(), current.serverRevision == revision, current.pingRevision == lastPingRevision {
            return
        }
        if let view = fetchLobbyView() {
            displayed = lobbyViewServers(view)
            lastViewRevision = view.revision
            if let current = lobbyFullRevision() {
                lastPingRevision = current.pingRevision
            }
            lastViewFingerprint = fingerprint
        }
    }

    private var pinnedKeys: [String] {
        pinnedCsv.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private func togglePin(_ key: String) {
        var keys = pinnedKeys
        if let index = keys.firstIndex(of: key) {
            keys.remove(at: index)
        } else {
            keys.append(key)
        }
        pinnedCsv = keys.joined(separator: "\n")
    }

    private static func countryLabel(_ code: String) -> String {
        let known: [String: String] = [
            "cn": "中国", "hk": "香港", "tw": "台湾", "mo": "澳门", "jp": "日本", "kr": "韩国", "sg": "新加坡",
            "de": "德国", "fr": "法国", "nl": "荷兰", "fi": "芬兰", "pl": "波兰", "ru": "俄罗斯", "tr": "土耳其",
            "gb": "英国", "uk": "英国", "us": "美国", "ca": "加拿大", "br": "巴西", "cl": "智利", "ar": "阿根廷",
            "au": "澳大利亚", "za": "南非", "ua": "乌克兰", "se": "瑞典", "es": "西班牙", "it": "意大利",
            "cz": "捷克", "at": "奥地利", "ch": "瑞士", "be": "比利时", "dk": "丹麦", "no": "挪威",
            "eu": "欧洲", "as": "亚洲", "na": "北美洲", "sa": "南美洲", "af": "非洲", "oc": "大洋洲",
        ]
        if let label = known[code] { return label }
        if code.count == 2 {
            return Locale(identifier: "zh_CN").localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
        }
        return code.uppercased()
    }

    private var countryOptions: [CountryOption] {
        var byLabel: [String: Set<String>] = [:]
        var counts: [String: Int] = [:]
        var unknownCodes = Set<String>()
        for server in servers {
            let raw = server.location.trimmingCharacters(in: .whitespaces)
            let code = (raw.split(separator: ":").last.map(String.init) ?? raw).lowercased()
            if code.isEmpty {
                unknownCodes.insert("__unknown__")
                continue
            }
            let label = Self.countryLabel(code)
            if label == code.uppercased() {
                unknownCodes.insert(code)
                continue
            }
            byLabel[label, default: []].insert(code)
            counts[label, default: 0] += 1
        }
        var options = byLabel.map { CountryOption(label: $0.key, codes: $0.value.sorted().joined(separator: ",")) }
            .sorted { (counts[$0.label] ?? 0) > (counts[$1.label] ?? 0) }
        if !unknownCodes.isEmpty {
            options.append(CountryOption(label: "未知", codes: unknownCodes.sorted().joined(separator: ",")))
        }
        return options
    }

    private var modeOptions: [String] {
        var counts: [String: Int] = [:]
        var display: [String: String] = [:]
        for server in servers {
            let trimmed = server.mode.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let key = trimmed.lowercased()
            counts[key, default: 0] += 1
            display[key] = trimmed
        }
        return counts.sorted { $0.value > $1.value }.prefix(8).compactMap { display[$0.key] }
    }

    private func toggleCountryCodes(_ codesCsv: String) {
        let codes = codesCsv.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var current = Set(serverCountry.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        if codes.allSatisfy({ current.contains($0) }) {
            codes.forEach { current.remove($0) }
        } else {
            codes.forEach { current.insert($0) }
        }
        serverCountry = current.sorted().joined(separator: ",")
        refreshView()
    }

    private func toggleModeType(_ type: String) {
        var current = Set(serverMode.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        if current.contains(type) {
            current.remove(type)
        } else {
            current.insert(type)
        }
        serverMode = current.joined(separator: ",")
        refreshView()
    }

    private var pinnedChips: [PinnedChipInfo] {
        let countrySelected = Set(serverCountry.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let modeSelected = Set(serverMode.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        return pinnedKeys.compactMap { key in
            if key.hasPrefix("community:") {
                let id = String(key.dropFirst("community:".count))
                let name = communities.first { $0.id == id }?.name ?? id
                return PinnedChipInfo(key: key, label: name, selected: community == id)
            }
            if key.hasPrefix("country:") {
                let codes = String(key.dropFirst("country:".count))
                let label = countryOptions.first { $0.codes == codes }?.label ?? codes
                let selected = codes.split(separator: ",").allSatisfy { countrySelected.contains(String($0).trimmingCharacters(in: .whitespaces)) }
                return PinnedChipInfo(key: key, label: label, selected: selected)
            }
            if key.hasPrefix("mode:") {
                let type = String(key.dropFirst("mode:".count))
                return PinnedChipInfo(key: key, label: type, selected: modeSelected.contains(type))
            }
            return nil
        }
    }

    private func handlePinnedChip(_ key: String) {
        if key.hasPrefix("community:") {
            let id = String(key.dropFirst("community:".count))
            community = community == id ? "" : id
            refreshView()
        } else if key.hasPrefix("country:") {
            toggleCountryCodes(String(key.dropFirst("country:".count)))
        } else if key.hasPrefix("mode:") {
            toggleModeType(String(key.dropFirst("mode:".count)))
        }
    }

    @ViewBuilder
    private func serverRow(_ server: Server) -> some View {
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
                    Text([server.map, server.mapDifficulty, server.mode].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    var body: some View {
        let addresses = Array(Set(displayed.prefix(80).map(\.pingAddress))).sorted()
        Group {
            if horizontalSizeClass == .regular {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(displayed) { server in
                            serverRow(server)
                                .padding(12)
                                .background(Color(.secondarySystemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    }
                    .padding(12)
                }
            } else {
                List {
                    HStack {
                        Picker("社区", selection: $community) {
                            Text("全部社区").tag("")
                            ForEach(communities) { item in Text(item.name).tag(item.id) }
                        }.pickerStyle(.menu)
                        Spacer()
                        Button { filterOpen = true } label: { Label("筛选", systemImage: "slider.horizontal.3") }
                    }
                    if !pinnedKeys.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(pinnedChips) { chip in
                                    Button { handlePinnedChip(chip.key) } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "star.fill").font(.caption2)
                                            Text(chip.label).font(.subheadline)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(chip.selected ? Color.accentColor : .secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    ForEach(displayed) { server in
                        serverRow(server)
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
        .sheet(isPresented: $filterOpen) {
            ServerFilterSheet(
                communities: communities,
                countryOptions: countryOptions,
                modeOptions: modeOptions,
                initialCountry: serverCountry,
                initialMode: serverMode,
                initialCommunity: community,
                occupiedOnly: $occupiedOnly,
                pinnedKeys: pinnedKeys,
                onTogglePin: { togglePin($0) },
                onCommit: { newCommunity, newCountry, newMode in
                    community = newCommunity
                    serverCountry = newCountry
                    serverMode = newMode
                    refreshView()
                }
            )
            .presentationDetents([.medium, .large])
        }
        .refreshable { await reload() }
        .task { if !loaded { await reload() } }
        .task(id: [String(pingCacheRevision)] + addresses) {
            if !addresses.isEmpty { setLobbyPingTargets(addresses) }
            while !Task.isCancelled {
                if let current = lobbyFullRevision(), current.pingRevision != lastPingRevision {
                    refreshView(forcePingUpdate: true)
                }
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
        }
        .onChange(of: search) { _, _ in refreshView() }
        .onChange(of: community) { _, _ in refreshView() }
        .onChange(of: serverCountry) { _, _ in refreshView() }
        .onChange(of: serverMode) { _, _ in refreshView() }
        .onChange(of: occupiedOnly) { _, _ in refreshView() }
        .onChange(of: sortByPing) { _, _ in _ = DDNetLobbyResort(); refreshView(forcePingUpdate: true) }
        .navigationDestination(for: Server.self) { server in
            List {
                Section("服务器") {
                    LabeledContent("地图", value: server.map.isEmpty ? "未知" : server.map)
                    if !server.mapDifficulty.isEmpty {
                        LabeledContent("难度", value: server.mapDifficulty)
                    }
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
    private func applySnapshot(_ data: Data) -> Bool {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let entries = try? decoder.decode(LobbySnapshot.self, from: data), !entries.loading else {
            return false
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
                          flags: entry.flags ?? 0, location: entry.location ?? "",
                          mapDifficulty: entry.mapDifficulty ?? "")
        }
        guard !servers.isEmpty else { return false }
        if !community.isEmpty && !servers.contains(where: { $0.community == community }) { community = "" }
        error = false
        loaded = true
        refreshView()
        return true
    }

    @MainActor
    private func reload() async {
        if !loaded, let cachedData = try? lobbySnapshotData() {
            _ = applySnapshot(cachedData)
        }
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
                guard applySnapshot(data) else { throw URLError(.zeroByteResource) }
                return
            }
            throw URLError(.timedOut)
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }
}

private enum SettingsSheetKind: Identifiable {
    case workshop
    case log
    case changelog
    case license
    case thirdparty
    var id: String {
        switch self {
        case .workshop: return "workshop"
        case .log: return "log"
        case .changelog: return "changelog"
        case .license: return "license"
        case .thirdparty: return "thirdparty"
        }
    }
}

private func attributedMarkdown(_ source: String) -> AttributedString {
    var options = AttributedString.MarkdownParsingOptions()
    options.interpretedSyntax = .inlineOnlyPreservingWhitespace
    return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
}

private func changelogBodyAttributed(_ item: ReleaseNoteItem) -> AttributedString {
    attributedMarkdown(item.body.isEmpty ? "暂无更新说明" : item.body)
}

private struct StorageRowItem: Identifiable {
    let label: String
    let bytes: Int64
    var id: String { label }
}

private struct ReleaseNoteItem: Decodable, Identifiable {
    let tag: String
    let publishedAt: String
    let body: String
    let draft: Bool
    var id: String { tag }
    var date: String { publishedAt }
    var isDraft: Bool { draft }

    enum CodingKeys: String, CodingKey {
        case tag = "tag_name"
        case publishedAt = "published_at"
        case body
        case draft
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
    @AppStorage("languageFileSel") private var languageFileSel = "system"
    @State private var languages: [GameLanguageOption] = loadLobbyLanguages()
    @State private var diagLogText = ""
    @State private var settingsSheet: SettingsSheetKind?
    @State private var storageRows: [StorageRowItem] = []
    @State private var aboutVersion = ""
    @State private var changelogItems: [ReleaseNoteItem] = []
    @State private var changelogLoading = false
    @State private var licenseText = ""
    @State private var updateAlertText: String?
    @State private var soundActive = false
    @State private var soundImportPresented = false
    @State private var soundError = ""
    @AppStorage("autoDemoRecord") private var autoDemoRecord = true
    @AppStorage("autoDemoMax") private var autoDemoMax = 10
    @AppStorage("gameFps") private var gameShowFps = false
    @AppStorage("gameNameplates") private var gameNameplates = true
    @AppStorage("gameClan") private var gameNameplatesClan = false
    @AppStorage("gameHookGuide") private var gameHookGuide = true
    @AppStorage("gameOtherTeams") private var gameOtherTeams = 1
    @AppStorage("gameChat") private var gameShowChat = true
    @AppStorage("gameKillFeed") private var gameShowKillfeed = true
    @AppStorage("gameHighDetail") private var gameHighDetail = true
    @AppStorage("gameMotd") private var gameShowMotd = true
    @AppStorage("gameMainVol") private var gameMainVolume = 30
    @AppStorage("gameAmbientVol") private var gameAmbientVolume = 100
    @AppStorage("gameEffectsVol") private var gameEffectsVolume = 100
    @AppStorage("gameUiVol") private var gameUiVolume = 100
    @AppStorage("gameDragSmooth") private var gameDragSmooth = 60
    @AppStorage("gameDragSpeed") private var gameDragSpeed = 100

    private func handleSoundImport(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            soundError = "无法读取所选文件"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("sound-pack-import.zip")
        try? FileManager.default.removeItem(at: staged)
        do {
            try FileManager.default.copyItem(at: url, to: staged)
            let status = DDNetLobbySoundPackImport(staged.path)
            soundActive = status == 0
            soundError = status == 0 ? "" : "导入失败（\(status)）"
        } catch {
            soundError = "无法导入音效包"
        }
    }

    private var thirdPartyLicensesText: String {
        """
        DDNet 引擎（Teeworlds / DDRace / DDNet）
        开源许可证见「开源许可证」

        SDL3
        zlib 许可证 · https://www.libsdl.org/

        ddnet-libs 预编译依赖
        随上游各自许可证，见源代码仓库
        """
    }

    private func storageGroupPaths(_ label: String) -> [URL] {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let documents else { return [] }
        switch label {
        case "地图":
            return [documents.appendingPathComponent("downloadedmaps")]
        case "皮肤":
            var urls = [documents.appendingPathComponent("downloadedskins")]
            if let caches { urls.append(caches.appendingPathComponent("skins")) }
            return urls
        case "工坊预览和目录":
            if let caches { return [caches.appendingPathComponent("lobby-cache/workshop")] }
            return []
        case "自动录制":
            return [documents.appendingPathComponent("demos/auto")]
        case "日志":
            return [documents]
        default:
            return []
        }
    }

    private func sumSize(at url: URL) -> Int64 {
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let fileURL as URL in enumerator {
                if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                   values.isRegularFile == true {
                    total += Int64(values.fileSize ?? 0)
                }
            }
        }
        return total
    }

    private func logFileURLs() -> [URL] {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return [] }
        var urls: [URL] = []
        if let enumerator = FileManager.default.enumerator(at: documents, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let fileURL as URL in enumerator {
                if fileURL.lastPathComponent.lowercased().contains("log") {
                    urls.append(fileURL)
                }
            }
        }
        return urls
    }

    private func collectStorage() {
        let labels = ["地图", "皮肤", "工坊预览和目录", "自动录制", "日志"]
        storageRows = labels.map { label in
            var bytes: Int64 = 0
            if label == "日志" {
                for url in logFileURLs() {
                    if let values = try? url.resourceValues(forKeys: [.fileSizeKey]) {
                        bytes += Int64(values.fileSize ?? 0)
                    }
                }
            } else {
                for url in storageGroupPaths(label) {
                    bytes += sumSize(at: url)
                }
            }
            return StorageRowItem(label: label, bytes: bytes)
        }
    }

    private func clearStorageGroup(_ label: String) {
        if label == "日志" {
            for url in logFileURLs() {
                try? FileManager.default.removeItem(at: url)
            }
        } else {
            for dir in storageGroupPaths(label) {
                if let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for url in contents {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
            }
        }
        collectStorage()
    }

    private func loadLicenseText() -> String {
        if let url = Bundle.main.url(forResource: "ddnet_license", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return "DDNet 采用 zlib 许可证，见源代码仓库。"
    }

    private func loadChangelog() {
        if changelogLoading { return }
        changelogLoading = true
        Task {
            defer { changelogLoading = false }
            guard let url = URL(string: "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30"),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let items = try? JSONDecoder().decode([ReleaseNoteItem].self, from: data) else {
                await MainActor.run { changelogItems = [] }
                return
            }
            await MainActor.run {
                changelogItems = items.filter { !$0.isDraft && !$0.tag.isEmpty }
            }
        }
    }

    private func compareReleaseVersions(_ a: String, _ b: String) -> ComparisonResult {
        func splitVersion(_ value: String) -> [String] {
            value.dropFirst(value.hasPrefix("v") ? 1 : 0).split(separator: "-").map(String.init)
        }
        let left = splitVersion(a)
        let right = splitVersion(b)
        let leftCore = (left.first ?? "").split(separator: ".").map(String.init)
        let rightCore = (right.first ?? "").split(separator: ".").map(String.init)
        for index in 0..<max(leftCore.count, rightCore.count) {
            let x = index < leftCore.count ? Int(leftCore[index]) ?? 0 : 0
            let y = index < rightCore.count ? Int(rightCore[index]) ?? 0 : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        let leftSuffix = left.count > 1 ? left[1] : ""
        let rightSuffix = right.count > 1 ? right[1] : ""
        if leftSuffix == rightSuffix { return .orderedSame }
        if leftSuffix.isEmpty { return .orderedDescending }
        if rightSuffix.isEmpty { return .orderedAscending }
        return leftSuffix < rightSuffix ? .orderedAscending : .orderedDescending
    }

    private func checkForUpdates() {
        Task {
            guard let url = URL(string: "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30"),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let releases = try? JSONDecoder().decode([ReleaseNoteItem].self, from: data) else {
                await MainActor.run { updateAlertText = "无法获取版本信息，请稍后重试" }
                return
            }
            let latest = releases.filter { !$0.isDraft && !$0.tag.isEmpty }
                .max { compareReleaseVersions($0.tag, $1.tag) == .orderedAscending }
            guard let latest else {
                await MainActor.run { updateAlertText = "尚未发布可更新版本" }
                return
            }
            await MainActor.run {
                if compareReleaseVersions(latest.tag, aboutVersion) != .orderedDescending {
                    updateAlertText = "当前已是最新版本"
                } else {
                    updateAlertText = "发现新版本 \(latest.tag)"
                    if let pageURL = URL(string: "https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases") {
                        UIApplication.shared.open(pageURL)
                    }
                }
            }
        }
    }

    private func gameSliderRow(_ title: String, _ value: Binding<Int>, range: ClosedRange<Int> = 0...100) -> some View {
        HStack {
            Text(title)
            Slider(value: Binding(
                get: { Double(value.wrappedValue) },
                set: { value.wrappedValue = Int($0.rounded()); applyLobbyGameOptions() }
            ), in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
            Text("\(value.wrappedValue)")
                .frame(width: 36, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        Form {
            Section("外观") {
                ForEach(0..<3, id: \.self) { index in
                    Button { appearance = index } label: {
                        HStack {
                            Text(["跟随系统", "浅色", "深色"][index])
                            Spacer()
                            if appearance == index { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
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
                ForEach(0..<5, id: \.self) { index in
                    Button { skinSource = index } label: {
                        HStack {
                            Text(["官方", "社区", "不下载", "自定义 URL", "DDStats"][index])
                            Spacer()
                            if skinSource == index { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
                if skinSource == 3 {
                    TextField("https://example.com/skin/", text: $skinUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
            }
            Section("语言") {
                ForEach(languages) { option in
                    Button {
                        languageFileSel = option.file.isEmpty ? "english" : option.file
                        applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync)
                    } label: {
                        HStack {
                            Text(option.label)
                            Spacer()
                            if languageFileSel == (option.file.isEmpty ? "english" : option.file) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            }
            Section("回放") {
                Toggle("自动录制回放", isOn: $autoDemoRecord)
                    .onChange(of: autoDemoRecord) { _, _ in applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync) }
                ForEach([0, 5, 10, 20, 50, 100], id: \.self) { value in
                    Button {
                        autoDemoMax = value
                        applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync)
                    } label: {
                        HStack {
                            Text(value == 0 ? "无限" : "\(value) 个")
                            Spacer()
                            if autoDemoMax == value { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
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
                if UserDefaults.standard.object(forKey: "languageFileSel") == nil,
                   let legacyIndex = (UserDefaults.standard.object(forKey: "languageIndex") as? NSNumber)?.intValue {
                    let legacyFiles = ["system", "languages/simplified_chinese.txt",
                                       "languages/traditional_chinese.txt", "english",
                                       "languages/japanese.txt", "languages/korean.txt"]
                    if legacyFiles.indices.contains(legacyIndex) {
                        languageFileSel = legacyFiles[legacyIndex]
                    }
                }
                if let seeded = readLobbySettings() {
                    frameRate = seeded.frameRate
                    autoSpectate = seeded.autoSpectate
                    hideHud = seeded.hideHud
                    vsync = seeded.vsync
                }
                var soundFlag: Int32 = 0
                if DDNetLobbySoundPackActive(&soundFlag) == 0 {
                    soundActive = soundFlag != 0
                }
                collectStorage()
                if aboutVersion.isEmpty {
                    let info = Bundle.main.infoDictionary
                    let shortVersion = info?["CFBundleShortVersionString"] as? String ?? ""
                    let buildVersion = info?["CFBundleVersion"] as? String ?? ""
                    aboutVersion = shortVersion.isEmpty ? buildVersion : shortVersion
                }
            }
            Section("画面") {
                Toggle("显示 FPS", isOn: $gameShowFps)
                    .onChange(of: gameShowFps) { _, _ in applyLobbyGameOptions() }
                Toggle("显示昵称", isOn: $gameNameplates)
                    .onChange(of: gameNameplates) { _, _ in applyLobbyGameOptions() }
                Toggle("显示战队", isOn: $gameNameplatesClan)
                    .onChange(of: gameNameplatesClan) { _, _ in applyLobbyGameOptions() }
                Toggle("他人钩索辅助线", isOn: $gameHookGuide)
                    .onChange(of: gameHookGuide) { _, _ in applyLobbyGameOptions() }
                Picker("非同队玩家", selection: $gameOtherTeams) {
                    Text("关闭").tag(0)
                    Text("开启").tag(1)
                    Text("仅同队").tag(2)
                }
                .onChange(of: gameOtherTeams) { _, _ in applyLobbyGameOptions() }
                Toggle("聊天框", isOn: $gameShowChat)
                    .onChange(of: gameShowChat) { _, _ in applyLobbyGameOptions() }
                Toggle("击杀提示", isOn: $gameShowKillfeed)
                    .onChange(of: gameShowKillfeed) { _, _ in applyLobbyGameOptions() }
                Toggle("地图高细节", isOn: $gameHighDetail)
                    .onChange(of: gameHighDetail) { _, _ in applyLobbyGameOptions() }
                Toggle("显示服务器 MOTD", isOn: $gameShowMotd)
                    .onChange(of: gameShowMotd) { _, _ in applyLobbyGameOptions() }
            }
            Section("音量") {
                gameSliderRow("主音量", $gameMainVolume)
                gameSliderRow("环境音量", $gameAmbientVolume)
                gameSliderRow("音效音量", $gameEffectsVolume)
                gameSliderRow("界面音量", $gameUiVolume)
            }
            Section("自由视角") {
                gameSliderRow("拖拽平滑", $gameDragSmooth)
                gameSliderRow("拖动速度", $gameDragSpeed, range: 50...300)
            }
            Section("资源") {
                Button("资源与工坊") { settingsSheet = .workshop }
                Button("查看诊断日志") {
                    diagLogText = lobbyDiagnosticLogTail()
                    settingsSheet = .log
                }
                HStack {
                    Text(soundActive ? "音效包：自定义" : "音效包：默认")
                    Spacer()
                    Button("导入音效 ZIP") { soundImportPresented = true }
                    if soundActive {
                        Button("恢复默认") {
                            let status = DDNetLobbySoundPackClear()
                            soundActive = status != 0
                            soundError = status == 0 ? "" : "恢复默认失败（\(status)）"
                        }
                    }
                }
                if !soundError.isEmpty {
                    Text(soundError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("服务器") {
                Toggle("只显示有玩家的服务器", isOn: $occupiedOnly)
                Toggle("按 Ping 排序", isOn: $sortByPing)
            }
            Section("存储与缓存") {
                if storageRows.isEmpty {
                    Text("正在统计…").foregroundStyle(.secondary)
                }
                ForEach(storageRows) { row in
                    HStack {
                        Text(row.label)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: row.bytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                        if row.bytes > 0 {
                            Button("清理") {
                                clearStorageGroup(row.label)
                            }
                        }
                    }
                }
                if !storageRows.isEmpty {
                    Button("清理全部", role: .destructive) {
                        for row in storageRows {
                            clearStorageGroup(row.label)
                        }
                    }
                }
            }
            Section("关于") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DDNet Mobile").font(.headline)
                    Text(aboutVersion.isEmpty ? "版本未知" : "版本 \(aboutVersion)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("作者 DYL · DDraceNetwork 观战、回放与服务器管理")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("检查更新") { checkForUpdates() }
                Button("更新日志") {
                    settingsSheet = .changelog
                    loadChangelog()
                }
                Button("源代码") {
                    if let url = URL(string: "https://github.com/wuqie-xuanzhao/DDNet-Mobile") {
                        UIApplication.shared.open(url)
                    }
                }
                Button("开源许可证") {
                    if licenseText.isEmpty {
                        licenseText = loadLicenseText()
                    }
                    settingsSheet = .license
                }
                Button("第三方许可证") { settingsSheet = .thirdparty }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .sheet(item: $settingsSheet) { kind in
            switch kind {
            case .workshop:
                NavigationStack { LobbyWorkshop() }
            case .changelog:
                changelogSheet()
            case .license:
                licenseSheet()
            case .thirdparty:
                thirdPartySheet()
            case .log:
                logSheet()
            }
        }
        .alert("检查更新", isPresented: Binding(get: { updateAlertText != nil }, set: { if !$0 { updateAlertText = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(updateAlertText ?? "")
        }
        .fileImporter(isPresented: $soundImportPresented, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first {
                    handleSoundImport(url)
                }
            case let .failure(error):
                soundError = "无法打开所选文件：\(error.localizedDescription)"
            }
        }
    }

    @ViewBuilder
    private func changelogSheet() -> some View {
        NavigationStack {
            Group {
                if changelogLoading {
                    ProgressView("加载中…")
                } else if changelogItems.isEmpty {
                    Text("暂无更新日志").foregroundStyle(.secondary)
                } else {
                    List(changelogItems) { item in
                        Section(item.tag + (item.date.isEmpty ? "" : "  " + String(item.date.prefix(10)))) {
                            Text(changelogBodyAttributed(item))
                                .font(.callout)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("更新日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { settingsSheet = nil } } }
        }
    }

    @ViewBuilder
    private func licenseSheet() -> some View {
        NavigationStack {
            ScrollView {
                Text(licenseText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("开源许可证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { settingsSheet = nil } } }
        }
    }

    @ViewBuilder
    private func thirdPartySheet() -> some View {
        NavigationStack {
            ScrollView {
                Text(thirdPartyLicensesText)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("第三方许可证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { settingsSheet = nil } } }
        }
    }

    @ViewBuilder
    private func logSheet() -> some View {
        NavigationStack {
            ScrollView {
                Text(diagLogText.isEmpty ? "暂无日志文件" : diagLogText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("诊断日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { settingsSheet = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("复制") { UIPasteboard.general.string = diagLogText }
                }
            }
        }
    }

}


private func lobbyDiagnosticLogTail() -> String {
    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    guard let logURL = documents?.appendingPathComponent("log.txt"),
          let handle = try? FileHandle(forReadingFrom: logURL) else { return "" }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    let tail = min(size, 65536)
    try? handle.seek(toFileOffset: size - tail)
    let data = (try? handle.read(upToCount: Int(tail))) ?? Data()
    return String(decoding: data, as: UTF8.self)
}

private func lobbyResourceData(catalog: Bool) throws -> Data {
    for _ in 0..<3 {
        var length: Int32 = 0
        let queryStatus = catalog ? DDNetLobbyResourceCatalog(nil, 0, &length) : DDNetLobbyResourceLibrary(nil, 0, &length)
        guard queryStatus == 0, length > 0 else {
            throw URLError(.cannotParseResponse)
        }
        let capacity = Int(length) + 65536
        var buffer = [CChar](repeating: 0, count: capacity)
        let status = buffer.withUnsafeMutableBufferPointer { pointer in
            catalog ? DDNetLobbyResourceCatalog(pointer.baseAddress, Int32(capacity), &length)
                    : DDNetLobbyResourceLibrary(pointer.baseAddress, Int32(capacity), &length)
        }
        if status == 0 {
            return Data(bytes: buffer, count: Int(length))
        }
    }
    throw URLError(.cannotParseResponse)
}

private struct WsCatalogEntry: Decodable, Identifiable {
    let key: String
    let name: String
    let author: String
    let hash: String
    let category: String
    let folder: String
    let original: String
    let preview: String
    let ext: String
    let downloads: Int
    let downloaded: Bool
    let active: Bool
    var id: String { key }
}

private struct WsCatalogSnapshot: Decodable {
    let revision: Int
    let loading: Bool
    let error: String
    let entries: [WsCatalogEntry]
}

private struct WsLocalEntry: Decodable, Identifiable {
    let id: String
    let name: String
    let author: String
    let source: String
    let hash: String
    let size: Int
    let updatedAt: Int
    let active: Bool
}

private struct WsSlotInfo: Decodable, Identifiable {
    let folder: String
    let label: String
    let index: Int
    let isMap: Bool
    let entries: [WsLocalEntry]
    var id: String { folder }
}

private struct WsLibrarySnapshot: Decodable {
    let slots: [WsSlotInfo]
}

private struct LobbyWorkshop: View {
    @Environment(\.dismiss) private var dismiss
    @State private var slotIndex = 0
    @State private var sortIndex = 0
    @State private var busy = true
    @State private var errorText = ""
    @State private var catalog: [WsCatalogEntry] = []
    @State private var locals: [WsLocalEntry] = []
    @State private var slots: [WsSlotInfo] = []
    @State private var importPresented = false

    private let fallbackFolders = ["game", "entities", "entity_bg", "hud", "particles", "emoticons", "extras"]
    private let fallbackLabels = ["游戏", "DDNet 实体层", "实体层背景图", "HUD", "粒子", "表情", "其他"]

    private var currentFolder: String {
        if slots.indices.contains(slotIndex) {
            return slots[slotIndex].folder
        }
        return fallbackFolders.indices.contains(slotIndex) ? fallbackFolders[slotIndex] : ""
    }

    private var currentIsMap: Bool {
        if slots.indices.contains(slotIndex) {
            return slots[slotIndex].isMap
        }
        return slotIndex == 2
    }

    private var visibleEntries: [WsCatalogEntry] {
        let filtered = catalog.filter { $0.folder == currentFolder }
        switch sortIndex {
        case 1:
            return filtered.sorted { $0.author != $1.author ? $0.author < $1.author : $0.name < $1.name }
        case 2:
            return filtered.sorted { $0.downloads != $1.downloads ? $0.downloads > $1.downloads : $0.name < $1.name }
        default:
            return filtered.sorted { $0.name < $1.name }
        }
    }

    private func refreshLocals() {
        guard let data = try? lobbyResourceData(catalog: false),
              let snapshot = try? JSONDecoder().decode(WsLibrarySnapshot.self, from: data) else { return }
        slots = snapshot.slots
        locals = slots.indices.contains(slotIndex) ? slots[slotIndex].entries : []
    }

    private func pollCatalog() {
        Task {
            for _ in 0..<80 {
                guard let data = try? lobbyResourceData(catalog: true),
                      let snapshot = try? JSONDecoder().decode(WsCatalogSnapshot.self, from: data) else {
                    await MainActor.run { busy = false }
                    return
                }
                await MainActor.run {
                    busy = snapshot.loading
                    errorText = snapshot.error
                    catalog = snapshot.entries
                    refreshLocals()
                }
                if !snapshot.loading {
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            await MainActor.run { busy = false }
        }
    }

    private func startRefresh() {
        _ = DDNetLobbyResourceRefresh()
        busy = true
        pollCatalog()
    }

    private func workshopAction(_ status: Int32) {
        errorText = status == 0 ? "" : "操作失败（\(status)）"
        refreshLocals()
        if status == 0 {
            pollCatalog()
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case let .success(url) = result else {
            errorText = "无法打开所选文件"
            return
        }
        guard url.startAccessingSecurityScopedResource() else {
            errorText = "无法读取所选文件"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("workshop-import.\(ext.isEmpty ? "png" : ext)")
        try? FileManager.default.removeItem(at: staged)
        do {
            try FileManager.default.copyItem(at: url, to: staged)
            let status = DDNetLobbyResourceImport(Int32(slotIndex), staged.path, name)
            workshopAction(status)
        } catch {
            errorText = "无法导入资源"
        }
    }

    var body: some View {
        List {
            Section("槽位") {
                Picker("槽位", selection: $slotIndex) {
                    ForEach(0..<7, id: \.self) { index in
                        Text(slots.indices.contains(index) ? slots[index].label : fallbackLabels[index]).tag(index)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: slotIndex) { _, _ in
                    refreshLocals()
                    pollCatalog()
                }
            }
            Section("本地资源库") {
                if locals.isEmpty {
                    Text("暂无本地资源，可从工坊下载或导入")
                        .foregroundStyle(.secondary)
                }
                ForEach(locals) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).lineLimit(1)
                            Text("\(entry.author.isEmpty ? "" : entry.author + " · ")\(entry.source == "workshop" ? "工坊下载" : "本地导入") · \(max(1, entry.size / 1024)) KB\(entry.active ? " · 使用中" : "")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !entry.active {
                            Button("应用") { workshopAction(DDNetLobbyResourceApply(Int32(slotIndex), entry.id)) }
                        }
                        Button("删除", role: .destructive) { workshopAction(DDNetLobbyResourceDelete(Int32(slotIndex), entry.id)) }
                    }
                }
                HStack {
                    Button("导入文件") { importPresented = true }
                    Spacer()
                    Button("恢复默认") { workshopAction(DDNetLobbyResourceClearActive(Int32(slotIndex))) }
                }
            }
            Section("工坊目录") {
                HStack {
                    Picker("排序", selection: $sortIndex) {
                        Text("按名称").tag(0)
                        Text("按作者").tag(1)
                        Text("按下载量").tag(2)
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    Button("刷新") { startRefresh() }
                }
                if busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("加载中…").foregroundStyle(.secondary)
                    }
                }
                if !errorText.isEmpty {
                    Text(errorText).font(.caption).foregroundStyle(.red)
                }
                if !busy && visibleEntries.isEmpty {
                    Text("暂无目录条目").foregroundStyle(.secondary)
                }
                ForEach(visibleEntries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).lineLimit(1)
                            Text("\(entry.author.isEmpty ? "" : entry.author + " · ")下载 \(entry.downloads)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if entry.downloaded {
                            Text(entry.active ? "使用中" : "已下载").foregroundStyle(.secondary)
                        } else {
                            Button("下载") { workshopAction(DDNetLobbyResourceDownload(entry.hash)) }
                        }
                    }
                }
            }
        }
        .navigationTitle("资源与工坊")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .onAppear {
            refreshLocals()
            startRefresh()
        }
        .fileImporter(isPresented: $importPresented,
                      allowedContentTypes: currentIsMap ? [UTType(filenameExtension: "map") ?? .data] : [.png],
                      allowsMultipleSelection: false) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first {
                    handleImport(.success(url))
                }
            case let .failure(error):
                errorText = "无法打开所选文件：\(error.localizedDescription)"
            }
        }
    }
}
