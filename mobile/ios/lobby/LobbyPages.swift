import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ServerFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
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
                .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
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

struct DemoLibrary: View {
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
    let servers: [Server]
    let directoryLoaded: Bool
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

