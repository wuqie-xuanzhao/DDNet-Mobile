import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ServerFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.lobbyAccent) private var lobbyAccent
    let communities: [CommunitySummary]
    let countryOptions: [CountryOption]
    let modeOptions: [String]
    let initialCountry: String
    let initialMode: String
    let initialCommunity: String
    @Binding var occupiedOnly: Bool
    let pinnedKeys: [String]
    var onTogglePin: (String) -> Void
    var onCommit: (String, String, String) -> Void
    @State private var draftCountry = ""
    @State private var draftMode = ""
    @State private var draftCommunity = ""

    private func csvSet(_ csv: String) -> Set<String> {
        Set(csv.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    private func toggleCountry(_ codesCsv: String) {
        let codes = codesCsv.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var current = csvSet(draftCountry)
        if codes.allSatisfy({ current.contains($0) }) {
            codes.forEach { current.remove($0) }
        } else {
            codes.forEach { current.insert($0) }
        }
        draftCountry = current.sorted().joined(separator: ",")
    }

    private func toggleMode(_ mode: String) {
        var current = csvSet(draftMode)
        if current.contains(mode) {
            current.remove(mode)
        } else {
            current.insert(mode)
        }
        draftMode = current.joined(separator: ",")
    }

    @ViewBuilder
    private func pinButton(_ key: String) -> some View {
        let pinned = pinnedKeys.contains(key)
        Button { onTogglePin(key) } label: {
            Image(systemName: pinned ? "star.fill" : "star")
                .foregroundStyle(pinned ? lobbyAccent : Color.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(pinned ? "取消顶栏常驻" : "顶栏常驻")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("仅看有人服务器") {
                    Toggle("仅看有人服务器", isOn: $occupiedOnly)
                }
                Section("国家/地区") {
                    ForEach(countryOptions) { option in
                        let selected = csvSet(draftCountry)
                        let codes = option.codes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        HStack {
                            Button { toggleCountry(option.codes) } label: {
                                HStack {
                                    Text(option.label)
                                    Spacer()
                                    if codes.allSatisfy({ selected.contains($0) }) {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                            pinButton("country:\(option.codes)")
                        }
                    }
                }
                Section("游戏模式") {
                    ForEach(modeOptions, id: \.self) { mode in
                        HStack {
                            Button { toggleMode(mode) } label: {
                                HStack {
                                    Text(mode)
                                    Spacer()
                                    if csvSet(draftMode).contains(mode) {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                            pinButton("mode:\(mode)")
                        }
                    }
                }
                Section("社区") {
                    HStack {
                        Button { draftCommunity = "" } label: {
                            HStack {
                                Text("全部社区")
                                Spacer()
                                if draftCommunity.isEmpty { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                    ForEach(communities) { item in
                        HStack {
                            Button {
                                draftCommunity = item.id
                                onCommit(item.id, draftCountry, draftMode)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(item.name)
                                    Spacer()
                                    if draftCommunity == item.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                            pinButton("community:\(item.id)")
                        }
                    }
                }
            }
            .navigationTitle("全部筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        onCommit(draftCommunity, draftCountry, draftMode)
                        dismiss()
                    }
                }
            }
            .onAppear {
                draftCountry = initialCountry
                draftMode = initialMode
                draftCommunity = initialCommunity
            }
        }
    }
}

@MainActor

private struct DemoImportError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct LobbyActivityView: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DemoLibrary: View {
    private enum Folder: String, CaseIterable {
        case recordings = "手动录制与导入"
        case automatic = "自动录制"
        case replays = "精彩回放"
    }

    private enum SelectionAction { case export, delete }

    @EnvironmentObject private var session: LobbySession
    @State private var files: [Folder: [URL]] = [:]
    @State private var importing = false
    @State private var error: String?
    @State private var selecting = false
    @State private var selectionAction: SelectionAction = .export
    @State private var selected: Set<URL> = []
    @State private var exportItems: [URL] = []
    @State private var pendingDelete: [URL] = []
    @State private var confirmClearAuto = false
    private let demoType = UTType(filenameExtension: "demo") ?? .data

    private var allFiles: [URL] {
        Folder.allCases.flatMap { files[$0] ?? [] }
    }

    private func startSelection(_ action: SelectionAction) {
        selectionAction = action
        selected = []
        selecting = true
    }

    private func cancelSelection() {
        selecting = false
        selected = []
    }

    private func toggleSelection(_ file: URL) {
        if selected.contains(file) { selected.remove(file) } else { selected.insert(file) }
    }

    private func confirmSelection() {
        guard !selected.isEmpty, !importing else { return }
        let picked = Array(selected)
        if selectionAction == .delete {
            pendingDelete = picked
        } else {
            exportItems = picked
        }
        cancelSelection()
    }

    var body: some View {
        List {
            ForEach(Folder.allCases, id: \.self) { folder in
                if let recordings = files[folder], !recordings.isEmpty {
                    Section(folder.rawValue) {
                        if folder == .automatic {
                            Button("清理自动录制", role: .destructive) {
                                confirmClearAuto = true
                            }
                            .disabled((files[.automatic] ?? []).isEmpty)
                        }
                        ForEach(recordings, id: \.self) { file in
                            Button {
                                if selecting { toggleSelection(file) } else { session.start(demo: file) }
                            } label: {
                                HStack {
                                    Image(systemName: selecting
                                        ? (selected.contains(file) ? "checkmark.circle.fill" : "circle")
                                        : "play.circle")
                                    Text(file.deletingPathExtension().lastPathComponent)
                                }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if files.values.allSatisfy(\.isEmpty) { ContentUnavailableView("暂无回放", systemImage: "film") }
        }
        .navigationTitle(selecting
            ? (selectionAction == .delete ? "选择要删除的回放" : "选择要导出的回放")
            : "回放")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if selecting {
                    Button(selectionAction == .delete ? "确认删除" : "确认导出",
                           systemImage: selectionAction == .delete ? "trash" : "square.and.arrow.up") {
                        confirmSelection()
                    }
                    .labelStyle(.iconOnly)
                    .disabled(selected.isEmpty || importing)
                    Button("取消选择", systemImage: "xmark") { cancelSelection() }
                        .labelStyle(.iconOnly)
                        .disabled(importing)
                } else {
                    Button("导出回放", systemImage: "square.and.arrow.up") { startSelection(.export) }
                        .labelStyle(.iconOnly)
                        .disabled(allFiles.isEmpty || importing)
                    Button("删除回放", systemImage: "trash") { startSelection(.delete) }
                        .labelStyle(.iconOnly)
                        .disabled(allFiles.isEmpty || importing)
                    Button("导入回放", systemImage: "square.and.arrow.down") { importing = true }
                        .labelStyle(.iconOnly)
                        .disabled(importing)
                }
            }
        }
        .task(id: session.demoRevision) { refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [demoType], allowsMultipleSelection: true) { result in
            do {
                importDemos(try result.get())
            } catch {
                self.error = error.localizedDescription
            }
        }
        .sheet(isPresented: Binding(
            get: { !exportItems.isEmpty },
            set: { if !$0 { exportItems = [] } }
        )) {
            LobbyActivityView(items: exportItems)
        }
        .alert("无法导入回放", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
        .alert("清理自动录制回放？", isPresented: $confirmClearAuto) {
            Button("清理", role: .destructive) {
                for file in files[.automatic] ?? [] {
                    try? FileManager.default.removeItem(at: file)
                }
                refresh()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除全部自动录制的 Demo 文件，此操作无法恢复。手动录制与精彩回放不受影响。")
        }
        .alert("删除所选回放？", isPresented: Binding(
            get: { !pendingDelete.isEmpty },
            set: { if !$0 { pendingDelete = [] } }
        )) {
            Button("删除", role: .destructive) {
                for target in pendingDelete {
                    try? FileManager.default.removeItem(at: target)
                }
                pendingDelete = []
                refresh()
            }
            Button("取消", role: .cancel) { pendingDelete = [] }
        } message: {
            Text("将删除选中的 \(pendingDelete.count) 个回放，此操作无法恢复。")
        }
    }

    private func importDemos(_ urls: [URL]) {
        var imported = 0
        var firstError: String?
        for source in urls {
            do {
                try importDemo(source)
                imported += 1
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if imported > 0 { refresh() }
        if let firstError {
            self.error = imported > 0
                ? "已导入 \(imported) 个，\(urls.count - imported) 个失败：\(firstError)"
                : firstError
        }
    }

    private func importDemo(_ source: URL) throws {
        if let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > 512 * 1024 * 1024 {
            throw DemoImportError("回放文件超过 512 MiB。")
        }
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        guard source.pathExtension.lowercased() == "demo",
              try handle.read(upToCount: 7) == Data([84, 87, 68, 69, 77, 79, 0]) else {
            throw DemoImportError("请选择有效的 DDNet Demo 文件。")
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
        if DDNetLobbyValidateDemo(target.path) == 0 {
            try? FileManager.default.removeItem(at: target)
            throw DemoImportError("回放文件不完整或版本不受支持。")
        }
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

struct FriendList: View {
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
    @Environment(\.lobbyAccent) private var lobbyAccent
    let servers: [Server]
    let directoryLoaded: Bool
    @AppStorage("pingCacheRevision") private var pingCacheRevision = 0
    @AppStorage("friends") private var saved = ""
    @AppStorage("pinnedFriends") private var savedPins = ""
    @AppStorage("friendLastSeen") private var savedLastSeen = Data()
    @AppStorage("recentServers") private var recentData = Data()
    @State private var confirmClear = false
    @State private var lastSeen: [String: LastSeen] = [:]
    @State private var presence = Presence.all
    @State private var search = ""
    @State private var showAddFriend = false
    @State private var importing = false
    @State private var importMessage: String?
    @State private var friendAddresses: [String: [String]] = [:]
    @State private var expandedFriends: Set<String> = []
    @State private var lastFriendRevision: UInt64?
    @State private var lastPingRevision: UInt64 = 0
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
        ])
        let lastSeenPart = lastSeenDates.keys.sorted().map { "\($0)=\(lastSeenDates[$0] ?? "")" }.joined(separator: ",")
        let fingerprint = [saved, savedPins, search, filterName, String(directoryLoaded), lastSeenPart].joined(separator: "|")
        if lastFriendFingerprint == fingerprint, let revision = lastFriendRevision,
           let current = lobbyFullRevision(), current.serverRevision == revision, current.pingRevision == lastPingRevision {
            return
        }
        guard let view = fetchLobbyView() else { return }
        lastFriendRevision = view.revision
        if let current = lobbyFullRevision() {
            lastPingRevision = current.pingRevision
        }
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

    private var friendList: some View {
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
                friendSection(groupTitle(for: group.key), friendsInGroup: group.friends ?? [])
            }
        }
    }

    private func groupTitle(for key: String) -> String {
        switch key {
        case "pinned": return "置顶"
        case "online": return "在线"
        case "offline": return "离线"
        default: return "状态未知"
        }
    }

    var body: some View {
        let addresses = Array(Set(friendAddresses.values.flatMap { $0 })).sorted()
        friendList
        .task(id: friends.filter { !onlineNames.contains($0.lowercased()) }) {
            await loadLastSeen(for: friends.filter { !onlineNames.contains($0.lowercased()) })
            refreshView()
        }
        .task(id: saved + "|" + savedPins + "|" + String(directoryFingerprint)) {
            refreshView()
        }
        .task(id: [String(pingCacheRevision)] + addresses) {
            if !addresses.isEmpty { setLobbyPingTargets(addresses) }
            while !Task.isCancelled {
                if let current = lobbyFullRevision(), current.pingRevision != lastPingRevision {
                    refreshView()
                }
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
        }
        .onChange(of: search) { _, _ in refreshView() }
        .onChange(of: presence) { _, _ in refreshView() }
        .overlay {
            if friendGroups.allSatisfy({ ($0.friends ?? []).isEmpty }) {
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
                showAddFriend = true
            }
            .labelStyle(.iconOnly)
            Menu {
                Button(role: .destructive) { confirmClear = true } label: {
                    Label("清除全部好友", systemImage: "trash")
                }
                .disabled(friends.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多操作")
        }
        .sheet(isPresented: $showAddFriend) {
            FriendSearchView(saved: $saved, servers: servers, onFollow: { server, client in
                recordRecent(server, friend: client.name)
                session.start(server: server.id, followName: client.name, followClan: client.clan)
            })
        }
        .alert("清除全部好友？", isPresented: $confirmClear) {
            Button("清除", role: .destructive) {
                saved = ""
                savedPins = ""
                lastSeen = [:]
                savedLastSeen = Data()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将移除当前列表中的全部 \(friends.count) 位好友，此操作无法撤销。")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            importFriends(from: result)
        }
        .alert("导入好友", isPresented: Binding(
            get: { importMessage != nil },
            set: { if !$0 { importMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
    }

    // 从导入的 CFG 里解析 add_friend 行，合并进已保存的好友列表。
    private func importFriends(from result: Result<URL, Error>) {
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
                    let viewServers = viewFriend.servers ?? []
                    let pingByAddress = Dictionary(uniqueKeysWithValues: viewServers.map { ($0.address, $0.pingMs ?? -2) })
                    let matches = servers.filter { pingByAddress[$0.pingAddress] != nil }.map { server -> Server in
                        var enriched = server
                        enriched.pingMs = pingByAddress[server.pingAddress] ?? -2
                        return enriched
                    }
                    let viewClient = viewServers.first
                    let fallbackClient = matches.compactMap { server in
                        server.clients.first { $0.name.caseInsensitiveCompare(friend) == .orderedSame }
                    }.first
                    let profile = lastSeen[friend]
                    let skinName = (viewClient?.clientSkin).flatMap { $0.isEmpty ? nil : $0 }
                        ?? (fallbackClient?.skinName).flatMap { $0.isEmpty ? nil : $0 }
                        ?? (profile?.skinName).flatMap { $0.isEmpty ? nil : $0 }
                        ?? "default"
                    let clanFromView: String? = (viewClient?.clientClan).flatMap { $0.isEmpty ? nil : $0 }
                    let clanFromServer: String? = (fallbackClient?.clan).flatMap { $0.isEmpty ? nil : $0 }
                    let clanFromProfile: String? = (profile?.clan).flatMap { $0.isEmpty ? nil : $0 }
                    let clan = clanFromView ?? clanFromServer ?? clanFromProfile ?? ""
                    HStack(alignment: .top, spacing: 10) {
                        TeeAvatar(
                            skinName: skinName,
                            colorBody: viewClient?.clientColorBody ?? fallbackClient?.colorBody ?? profile?.colorBody,
                            colorFeet: viewClient?.clientColorFeet ?? fallbackClient?.colorFeet ?? profile?.colorFeet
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
                                serverLink(server, friend: friend, client: server.clients.first { $0.name.caseInsensitiveCompare(friend) == .orderedSame })
                            } else if matches.count > 1, expandedFriends.contains(friend) {
                                ForEach(matches) { server in
                                    serverLink(server, friend: friend, client: server.clients.first { $0.name.caseInsensitiveCompare(friend) == .orderedSame })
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

    private func recordRecent(_ server: Server, friend: String) {
        guard let normalized = normalizeServerAddress(server.pingAddress) else { return }
        var items = [ServerBookmark(address: normalized, name: server.name.isEmpty ? normalized : server.name)]
        items += parseServerBookmarks(recentData).filter {
            serverBookmarkKey($0.address) != serverBookmarkKey(normalized)
        }
        if let encoded = try? JSONEncoder().encode(Array(items.prefix(30))) {
            recentData = encoded
        }
    }

    private func serverLink(_ server: Server, friend: String, client: ServerClient?) -> some View {
        Button {
            recordRecent(server, friend: friend)
            session.start(server: server.id, followName: friend, followClan: client?.clan ?? "")
        } label: {
            HStack {
                Label(server.displayName, systemImage: "eye")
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


struct ServerBrowser: View {
    @EnvironmentObject private var session: LobbySession
    @Environment(\.lobbyAccent) private var lobbyAccent
    @Binding var servers: [Server]
    @State private var error = false
    @State private var loading = false
    @Binding var loaded: Bool
    @AppStorage("occupiedOnly") private var occupiedOnly = true
    @AppStorage("sortByPing") private var sortByPing = false
    @AppStorage("serverSortMode") private var sortModeRaw = ""
    @AppStorage("serverSortReverse") private var sortReverse = false
    @AppStorage("pingCacheRevision") private var pingCacheRevision = 0
    @AppStorage("serverCountry") private var serverCountry = ""
    @AppStorage("serverMode") private var serverMode = ""
    @AppStorage("pinnedFilters") private var pinnedCsv = ""
    @AppStorage("serverBookmarks") private var favoritesData = Data()
    @AppStorage("recentServers") private var recentData = Data()
    @State private var shortcut = ""
    @State private var manualOpen = false
    @State private var manualText = ""
    @State private var manualError = ""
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
        [search, community, serverCountry, serverMode, String(occupiedOnly), effectiveSortMode, String(sortReverse), String(pingCacheRevision)].joined(separator: "|")
    }

    // 独立排序（与筛选分离）；未设新键时沿用旧 sortByPing 开关，否则默认人数与延迟。
    private var effectiveSortMode: String {
        if !sortModeRaw.isEmpty { return sortModeRaw }
        return sortByPing ? "ping" : "population_latency"
    }

    private var sortMenuLabel: String {
        switch effectiveSortMode {
        case "ping": return sortReverse ? "延迟↓" : "延迟↑"
        case "population_latency": return sortReverse ? "人数与延迟↓" : "人数与延迟"
        default: return "排序"
        }
    }

    private func applySort(mode: String, reverse: Bool) {
        sortModeRaw = mode
        sortReverse = mode != "players" && reverse
        sortByPing = mode == "ping"
        _ = DDNetLobbyResort()
        refreshView(forcePingUpdate: true)
    }

    private func refreshView(forcePingUpdate: Bool = false) {
        setLobbyQuery([
            "server_search": search,
            "server_community": community,
            "server_country": serverCountry,
            "server_mode": serverMode,
            "only_non_empty": occupiedOnly,
            "include_clients": false,
            "server_sort": effectiveSortMode,
            "server_reverse": sortReverse && effectiveSortMode != "players",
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

    private var favorites: [ServerBookmark] { parseServerBookmarks(favoritesData) }
    private var recentServers: [ServerBookmark] { parseServerBookmarks(recentData) }

    private var visibleServers: [Server] {
        switch shortcut {
        case "收藏": return shortcutServers(favorites, servers)
        case "最近观战": return shortcutServers(recentServers, servers)
        default: return displayed
        }
    }

    private func isFavorite(_ server: Server) -> Bool {
        favorites.contains { $0.key == serverBookmarkKey(server.pingAddress) }
    }

    private func storeBookmarks(_ bookmarks: [ServerBookmark], into data: (Data) -> Void) {
        if let encoded = try? JSONEncoder().encode(bookmarks) { data(encoded) }
    }

    private func toggleFavorite(_ server: Server) {
        var items = favorites
        if let index = items.firstIndex(where: { $0.key == serverBookmarkKey(server.pingAddress) }) {
            items.remove(at: index)
        } else {
            items.append(ServerBookmark(address: server.pingAddress, name: server.name))
        }
        storeBookmarks(items) { favoritesData = $0 }
    }

    private func recordRecent(_ address: String, name: String) {
        guard let normalized = normalizeServerAddress(address) else { return }
        var items = [ServerBookmark(address: normalized, name: name.isEmpty ? normalized : name)]
        items += recentServers.filter { $0.address != normalized }
        storeBookmarks(Array(items.prefix(30))) { recentData = $0 }
    }

    private func manualConnect() {
        guard let address = normalizeServerAddress(manualText) else {
            manualError = "地址格式不正确，需要 IP:Port 或 tw-0.6+udp://IP:Port"
            return
        }
        let live = servers.first { serverBookmarkKey($0.pingAddress) == serverBookmarkKey(address) }
        recordRecent(address, name: live?.name ?? "")
        manualOpen = false
        session.start(server: address)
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

    private var countryOptions: [CountryOption] {
        var byLabel: [String: Set<String>] = [:]
        var counts: [String: Int] = [:]
        var unknownCodes = Set<String>()
        for server in servers {
            let code = server.regionCode
            if code.isEmpty {
                unknownCodes.insert("__unknown__")
                continue
            }
            let label = server.regionLabel.isEmpty ? code.uppercased() : server.regionLabel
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
                        Text("\(server.pingMs) ms").font(.caption).bold()
                            .foregroundStyle(server.pingMs <= 79 ? Color.green : server.pingMs <= 159 ? Color.secondary : Color.orange)
                    } else if server.pingMs == -1 {
                        Text("无响应").font(.caption).bold().foregroundStyle(Color.red)
                    }
                }.monospacedDigit()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(server.displayName).font(.headline)
                    Text([server.map, server.mapDifficulty, server.mode].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            Button { toggleFavorite(server) } label: {
                Label(isFavorite(server) ? "取消收藏" : "收藏", systemImage: isFavorite(server) ? "star.slash" : "star.fill")
            }
            .tint(.orange)
        }
    }

    @ViewBuilder
    private func shortcutChips() -> some View {
        HStack(spacing: 8) {
            ForEach(["收藏", "最近观战"], id: \.self) { label in
                Button { shortcut = shortcut == label ? "" : label } label: {
                    Text(label).font(.subheadline)
                }
                .buttonStyle(.bordered)
                .tint(shortcut == label ? lobbyAccent : .secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func serverControls() -> some View {
        VStack(spacing: 8) {
            shortcutChips()
            HStack {
                Picker("社区", selection: $community) {
                    Text("全部社区").tag("")
                    ForEach(communities) { item in Text(item.name).tag(item.id) }
                }.pickerStyle(.menu)
                Spacer()
                Menu {
                    Button("人数与延迟（默认）") { applySort(mode: "population_latency", reverse: false) }
                    Button("人数与延迟（反向）") { applySort(mode: "population_latency", reverse: true) }
                    Button("仅按人数") { applySort(mode: "players", reverse: false) }
                    Button("延迟从低到高") { applySort(mode: "ping", reverse: false) }
                    Button("延迟从高到低") { applySort(mode: "ping", reverse: true) }
                } label: { Label(sortMenuLabel, systemImage: "arrow.up.arrow.down") }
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
                            .tint(chip.selected ? lobbyAccent : .secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    var body: some View {
        let addresses = Array(Set((visibleServers.prefix(80).map(\.pingAddress) + favorites.map(\.address) + recentServers.map(\.address)))).sorted()
        VStack(spacing: 0) {
            serverControls()
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)
            Group {
                if horizontalSizeClass == .regular {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(visibleServers) { server in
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
                        ForEach(visibleServers) { server in
                            serverRow(server)
                        }
                    }
                }
            }
        }
        .overlay {
            if visibleServers.isEmpty {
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { manualText = ""; manualError = ""; manualOpen = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("手动直连")
            }
        }
        .sheet(isPresented: $manualOpen) {
            NavigationStack {
                Form {
                    Section("服务器地址") {
                        TextField("IP:Port 或 tw-0.6+udp://IP:Port", text: $manualText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !manualError.isEmpty {
                            Text(manualError).font(.footnote).foregroundStyle(.red)
                        }
                    }
                    Section {
                        Button("连接") { manualConnect() }
                    }
                    Section {
                        Text("仅支持 tw-0.6+udp / tw-0.7+udp 地址，必须带端口。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("手动直连")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { manualOpen = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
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
        .onChange(of: sortModeRaw) { _, _ in _ = DDNetLobbyResort(); refreshView(forcePingUpdate: true) }
        .onChange(of: sortReverse) { _, _ in _ = DDNetLobbyResort(); refreshView(forcePingUpdate: true) }
        .navigationDestination(for: Server.self) { server in
            List {
                Section("服务器") {
                    LabeledContent("地图", value: server.map.isEmpty ? "未知" : server.map)
                    if !server.mapDifficulty.isEmpty {
                        LabeledContent("难度", value: server.mapDifficulty)
                    }
                    LabeledContent("模式", value: server.mode.isEmpty ? "未知" : server.mode)
                    LabeledContent("在线", value: server.capacity > 0 ? "\(server.players)/\(server.capacity)" : "\(server.players)")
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
                    Button("进入服务器", systemImage: "play.fill") {
                        recordRecent(server.pingAddress, name: server.name)
                        session.start(server: server.id)
                    }
                    Button(isFavorite(server) ? "取消收藏" : "收藏", systemImage: isFavorite(server) ? "star.slash" : "star") {
                        toggleFavorite(server)
                    }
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
                          mapDifficulty: entry.mapDifficulty ?? "",
                          displayName: ((entry.displayName ?? "").isEmpty ? entry.name : (entry.displayName ?? entry.name)),
                          regionCode: entry.regionCode ?? "",
                          regionLabel: entry.regionLabel ?? "")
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

enum SettingsSheetKind: Identifiable {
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

func changelogBodyAttributed(_ item: ReleaseNoteItem) -> AttributedString {
    attributedMarkdown(item.body.isEmpty ? "暂无更新说明" : item.body)
}

