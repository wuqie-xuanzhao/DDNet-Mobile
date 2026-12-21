import SwiftUI
import UIKit

private struct FriendPlayerMatch: Identifiable {
    let id: String
    let server: Server
    let client: ServerClient
}

struct FriendSearchView: View {
    @Binding var saved: String
    let servers: [Server]
    let onFollow: (Server, ServerClient) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searching = false
    @State private var lookupFailed = false
    @State private var profileFound = false
    @State private var profileName = ""
    @State private var skinName = "default"
    @State private var clan = ""
    @State private var lastSeen = ""
    @State private var colorBody: Int?
    @State private var colorFeet: Int?
    @State private var notice: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var lookupTask: Task<Void, Never>?
    @State private var addingName = ""
    @State private var playerMatches: [FriendPlayerMatch] = []

    private var friends: [String] { saved.split(separator: "\n").map(String.init) }

    private func isAdded(_ name: String) -> Bool {
        friends.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refreshPlayerMatches() {
        let value = trimmedQuery
        guard !value.isEmpty else {
            playerMatches = []
            return
        }
        playerMatches = searchLobbyPlayers(value).flatMap { server in
            server.clients.map { client in
                FriendPlayerMatch(id: "\(server.pingAddress)|\(client.name.lowercased())", server: server, client: client)
            }
        }
    }

    private func saveFriend(_ name: String) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: \.isNewline) else { return }
        guard !isAdded(value) else {
            notice = "该好友已在列表中"
            return
        }
        saved = (friends + [value]).joined(separator: "\n")
        notice = "已添加好友：\(value)"
    }

    private func addByName(_ name: String) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: \.isNewline) else { return }
        if isAdded(value) {
            notice = "该好友已在列表中"
            return
        }
        guard addingName.isEmpty else { return }
        addingName = value
        notice = nil
        lookupTask?.cancel()
        lookupTask = Task { @MainActor in
            let canonical = await lookupLobbyPlayer(value)
            addingName = ""
            guard !Task.isCancelled else { return }
            // 与 Android/HarmonyOS 对齐：档案查询失败时仍按输入名添加，不强制依赖网络校验。
            if let canonical, !canonical.isEmpty {
                saveFriend(canonical)
            } else {
                saveFriend(value)
            }
        }
    }

    private func copyPlayerId(_ name: String) {
        UIPasteboard.general.string = name
        notice = "已复制玩家 ID：\(name)"
    }

    private func scheduleSearch(_ raw: String) {
        searchTask?.cancel()
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            searching = false
            lookupFailed = false
            profileFound = false
            profileName = ""
            skinName = "default"
            clan = ""
            lastSeen = ""
            colorBody = nil
            colorFeet = nil
            return
        }
        searching = true
        lookupFailed = false
        profileFound = false
        profileName = ""
        skinName = "default"
        clan = ""
        lastSeen = ""
        colorBody = nil
        colorFeet = nil
        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            async let official = lookupLobbyPlayer(value)
            async let profile = fetchFriendProfile(value)
            let canonical = await official
            let fetched = await profile
            guard !Task.isCancelled else { return }
            searching = false
            lookupFailed = canonical == nil && fetched == nil
            if let fetched {
                profileFound = true
                profileName = canonical ?? value
                skinName = fetched.skinName.isEmpty ? "default" : fetched.skinName
                clan = fetched.clan
                lastSeen = fetched.date
                colorBody = fetched.colorBody
                colorFeet = fetched.colorFeet
            } else if let canonical, !canonical.isEmpty {
                profileFound = true
                profileName = canonical
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("玩家名", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit {
                                if trimmedQuery.count > 0 { addByName(trimmedQuery) }
                            }
                        if !query.isEmpty {
                            Button("清除", systemImage: "xmark.circle.fill") {
                                query = ""
                            }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("在已加载的服务器在线玩家中搜索；也可输入玩家名按官方档案或 DDStats 档案添加。")
                }
                if let notice {
                    Section {
                        Text(notice).foregroundStyle(.secondary)
                    }
                }
                if trimmedQuery.count > 0 {
                    if searching {
                        Section("搜索") {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在查询玩家…").foregroundStyle(.secondary)
                            }
                        }
                    } else if !playerMatches.isEmpty {
                        Section("在线玩家") {
                            ForEach(playerMatches) { match in
                                HStack(spacing: 10) {
                                    TeeAvatar(skinName: match.client.skinName.isEmpty ? "default" : match.client.skinName,
                                              colorBody: match.client.colorBody,
                                              colorFeet: match.client.colorFeet)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(match.client.clan.isEmpty ? match.client.name : "\(match.client.name) [\(match.client.clan)]")
                                            .onTapGesture { copyPlayerId(match.client.name) }
                                        Text(match.server.displayName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button {
                                        copyPlayerId(match.client.name)
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("复制玩家 ID")
                                    if isAdded(match.client.name) {
                                        Text("已添加")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Button("添加") { saveFriend(match.client.name) }
                                            .buttonStyle(.bordered)
                                            .buttonBorderShape(.capsule)
                                    }
                                    Button("跟随") { onFollow(match.server, match.client) }
                                        .buttonStyle(.borderedProminent)
                                        .buttonBorderShape(.capsule)
                                }
                            }
                        }
                    }
                    if profileFound {
                        Section("玩家档案") {
                            HStack(alignment: .top, spacing: 10) {
                                TeeAvatar(skinName: skinName, colorBody: colorBody, colorFeet: colorFeet)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(clan.isEmpty ? profileName : "\(profileName) [\(clan)]")
                                        .font(.headline)
                                        .onTapGesture { copyPlayerId(profileName) }
                                    if !lastSeen.isEmpty {
                                        Text("上次在线 \(lastSeen)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    copyPlayerId(profileName)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("复制玩家 ID")
                                if isAdded(profileName) {
                                    Text("已添加").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Button(addingName == profileName ? "查询中…" : "添加") {
                                        addByName(profileName)
                                    }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .disabled(!addingName.isEmpty)
                                }
                            }
                        }
                    } else if !searching && trimmedQuery.count > 0 {
                        Section {
                            if lookupFailed {
                                Text("无法查询该玩家档案，请检查网络后重试。")
                                    .foregroundStyle(.secondary)
                                Button("重试") { scheduleSearch(query) }
                                    .buttonStyle(.bordered)
                            } else {
                                Text("未找到匹配的在线玩家或玩家档案。")
                                    .foregroundStyle(.secondary)
                            }
                            if !isAdded(trimmedQuery) {
                                Button(addingName == trimmedQuery ? "查询中…" : "按此名字添加") {
                                    addByName(trimmedQuery)
                                }
                                .disabled(!addingName.isEmpty)
                            } else {
                                Text("该好友已在列表中").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("添加好友")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { refreshPlayerMatches() }
            .onChange(of: query) { _, value in
                refreshPlayerMatches()
                scheduleSearch(value)
            }
            .onChange(of: servers) { _, _ in refreshPlayerMatches() }
            .onDisappear {
                searchTask?.cancel()
                lookupTask?.cancel()
            }
        }
    }
}
