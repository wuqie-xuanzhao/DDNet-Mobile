import SwiftUI
import UIKit
import UniformTypeIdentifiers

typealias EngineLaunch = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Bool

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
        let accepted = server.withCString { server in
            followName.withCString { followName in
                (demo?.path ?? "").withCString { launch(server, followName, $0) }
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

    var body: some View {
        LobbyTabs()
            .environmentObject(session)
            .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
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
    @State private var settings = false
    @State private var servers: [Server] = []
    @State private var directoryLoaded = false

    var body: some View {
        TabView {
            NavigationStack {
                ServerBrowser(servers: $servers, loaded: $directoryLoaded)
                    .toolbar {
                        Button("设置", systemImage: "gearshape") { settings = true }
                            .labelStyle(.iconOnly)
                    }
            }
            .tabItem { Label("服务器", systemImage: "server.rack") }

            NavigationStack { FriendList(servers: servers, directoryLoaded: directoryLoaded) }
                .tabItem { Label("好友", systemImage: "person.2") }

            NavigationStack { DemoLibrary() }
                .tabItem { Label("回放", systemImage: "play.rectangle") }
        }
        .sheet(isPresented: $settings) {
            NavigationStack { LobbySettings() }
        }
    }
}

private struct Directory: Decodable {
    let servers: [DirectoryEntry]
}

private struct DirectoryEntry: Decodable {
    let addresses: [String]
    let info: ServerInfo?
}

private struct ServerInfo: Decodable {
    struct Map: Decodable { let name: String }
    struct Player: Decodable {
        let name: String?
        let isPlayer: Bool?
    }

    let name: String
    let map: Map?
    let gameType: String?
    let maxPlayers: Int?
    let clients: [Player]?

    var players: Int { clients?.filter { $0.isPlayer != false }.count ?? 0 }
}

private struct Server: Identifiable, Hashable {
    let id: String
    let name: String
    let map: String
    let mode: String
    let players: Int
    let capacity: Int
    let clientNames: Set<String>
}

private struct ServerBrowser: View {
    @EnvironmentObject private var session: LobbySession
    @Binding var servers: [Server]
    @State private var search = ""
    @State private var error = false
    @State private var loading = false
    @Binding var loaded: Bool
    @AppStorage("occupiedOnly") private var occupiedOnly = true

    private var filtered: [Server] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return servers.filter {
            (!occupiedOnly || $0.players > 0) &&
            (text.isEmpty || [$0.name, $0.map, $0.mode].contains { $0.localizedCaseInsensitiveContains(text) })
        }
    }

    var body: some View {
        List(filtered) { server in
            NavigationLink(value: server) {
                LabeledContent {
                    Text(server.capacity > 0 ? "\(server.players)/\(server.capacity)" : "\(server.players)")
                        .monospacedDigit()
                        .accessibilityLabel("\(server.players) 位玩家")
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(server.name).font(.headline)
                        Text([server.map, server.mode].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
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
        .navigationDestination(for: Server.self) { server in
            List {
                Section("服务器") {
                    LabeledContent("地图", value: server.map.isEmpty ? "未知" : server.map)
                    LabeledContent("模式", value: server.mode.isEmpty ? "未知" : server.mode)
                    LabeledContent("在线", value: "\(server.players)")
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
        guard !loading, let url = URL(string: "https://master1.ddnet.org/ddnet/15/servers.json") else { return }
        loading = true
        defer { loading = false }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let entries = try decoder.decode(Directory.self, from: data)
            var seen = Set<String>()
            servers = entries.servers.compactMap { entry in
                guard let info = entry.info, !info.name.isEmpty,
                      let address = entry.addresses.first(where: { $0.hasPrefix("tw-0.6+udp://") }),
                      seen.insert(address).inserted else { return nil }
                return Server(id: address, name: info.name, map: info.map?.name ?? "",
                              mode: info.gameType ?? "", players: info.players, capacity: info.maxPlayers ?? 0,
                              clientNames: Set(info.clients?.compactMap(\.name) ?? []))
            }.sorted { $0.players == $1.players ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.players > $1.players }
            error = false
            loaded = true
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }
}

private struct FriendList: View {
    private enum Presence: String, CaseIterable {
        case all = "全部"
        case online = "在线"
        case offline = "离线"
    }

    @EnvironmentObject private var session: LobbySession
    let servers: [Server]
    let directoryLoaded: Bool
    @AppStorage("friends") private var saved = ""
    @AppStorage("pinnedFriends") private var savedPins = ""
    @State private var presence = Presence.all
    @State private var search = ""
    @State private var name = ""
    @State private var adding = false
    @State private var importing = false
    @State private var importMessage: String?

    private var friends: [String] { saved.split(separator: "\n").map(String.init) }
    private var pins: Set<String> { Set(savedPins.split(separator: "\n").map(String.init)) }
    private var onlineNames: Set<String> { Set(servers.flatMap(\.clientNames)) }
    private var visible: [String] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let online = onlineNames
        return friends.filter {
            (query.isEmpty || $0.localizedCaseInsensitiveContains(query)) &&
                (!directoryLoaded || presence == .all || online.contains($0) == (presence == .online))
        }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        let pinned = pins
        let online = onlineNames
        let groups = Dictionary(grouping: visible.filter { !pinned.contains($0) }, by: online.contains)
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
            friendSection(directoryLoaded ? "离线" : "状态未知", names: groups[false] ?? [])
        }
        .overlay {
            if visible.isEmpty {
                ContentUnavailableView(friends.isEmpty ? "暂无好友" : "没有匹配的好友", systemImage: "person.2")
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("好友")
        .searchable(text: $search, prompt: "玩家名")
        .toolbar {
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

    @ViewBuilder
    private func friendSection(_ title: String, names: [String]) -> some View {
        if !names.isEmpty {
            Section(title) {
                ForEach(names, id: \.self) { friend in
                    let matches = servers.filter { $0.clientNames.contains(friend) }
                    VStack(alignment: .leading, spacing: 4) {
                        Label(friend, systemImage: matches.isEmpty ? "person.crop.circle" : "person.crop.circle.badge.checkmark")
                        ForEach(matches) { server in
                            Button(server.name, systemImage: "eye") { session.start(server: server.id, followName: friend) }
                                .buttonStyle(.borderless)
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
}

private struct DemoLibrary: View {
    private enum Folder: String, CaseIterable {
        case recordings = "手动录制与导入"
        case automatic = "自动录制"
        case replays = "精彩回放"
    }

    @EnvironmentObject private var session: LobbySession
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
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("occupiedOnly") private var occupiedOnly = true

    var body: some View {
        Form {
            Section("外观") {
                Picker("主题", selection: $appearance) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                }
            }
            Section("服务器") { Toggle("只显示有玩家的服务器", isOn: $occupiedOnly) }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
}
