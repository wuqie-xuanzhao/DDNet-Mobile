import SwiftUI
import UIKit
import UniformTypeIdentifiers

private func lobbyResourceData(catalog: Bool, folder: String = "", search: String = "", sort: Int = 0) throws -> Data {
    for _ in 0..<3 {
        var length: Int32 = 0
        let queryStatus: Int32
        if catalog {
            queryStatus = folder.withCString { folderPointer in
                search.withCString { searchPointer in
                    DDNetLobbyResourceCatalogQuery(folderPointer, searchPointer, Int32(sort), nil, 0, &length)
                }
            }
        } else {
            queryStatus = DDNetLobbyResourceLibrary(nil, 0, &length)
        }
        guard queryStatus == 0, length > 0 else {
            throw URLError(.cannotParseResponse)
        }
        let capacity = Int(length) + 65536
        var buffer = [CChar](repeating: 0, count: capacity)
        let status: Int32 = buffer.withUnsafeMutableBufferPointer { pointer in
            if catalog {
                return folder.withCString { folderPointer in
                    search.withCString { searchPointer in
                        DDNetLobbyResourceCatalogQuery(folderPointer, searchPointer, Int32(sort), pointer.baseAddress, Int32(capacity), &length)
                    }
                }
            }
            return DDNetLobbyResourceLibrary(pointer.baseAddress, Int32(capacity), &length)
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
    let file: String
    let preview: String
    let size: Int
    let updatedAt: Int
    let active: Bool
}

// 与 Android/HarmonyOS 同口径的路径解析：目录预览走缓存路径（未就绪为空串需轮询），
// 本地资源走 ABI 的 local_path（kind 1 预览优先、0 本体）。
private func lobbyPathString(_ call: (UnsafeMutablePointer<CChar>?, Int32, UnsafeMutablePointer<Int32>?) -> Int32) -> String {
    var length: Int32 = 0
    guard call(nil, 0, &length) == 0, length > 0 else { return "" }
    var buffer = [CChar](repeating: 0, count: Int(length) + 1)
    let capacity = Int32(buffer.count)
    let status = buffer.withUnsafeMutableBufferPointer { call($0.baseAddress, capacity, &length) }
    guard status == 0, length > 0 else { return "" }
    return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

private func lobbyCatalogPreviewPath(hash: String, url: String) -> String {
    lobbyPathString { DDNetLobbyResourcePreviewPath(hash, url, $0, $1, $2) }
}

private func lobbyLocalResourcePath(slot: Int, id: String, kind: Int32) -> String {
    lobbyPathString { DDNetLobbyResourceLocalPath(Int32(slot), id, kind, $0, $1, $2) }
}

private func lobbyLoadImage(at path: String) -> UIImage? {
    guard !path.isEmpty else { return nil }
    return UIImage(contentsOfFile: path)
}

// 灯箱目标：目录条目（可下载/已下载时可应用或回滚）与本地条目，与 Android LightboxTarget 对齐。
private enum LobbyLightboxTarget: Identifiable {
    case catalog(WsCatalogEntry, local: WsLocalEntry?)
    case local(WsLocalEntry)
    var id: String {
        switch self {
        case let .catalog(entry, _): return "catalog-\(entry.key)"
        case let .local(entry): return "local-\(entry.id)"
        }
    }
}

private struct LobbyWorkshopPreview: View {
    let title: String
    let subtitle: String
    let path: String
    let actionTitle: String?
    let onAction: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var loaded = false
    @State private var backdrop = 0 // 0 棋盘格 / 1 深 / 2 浅
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("关闭预览")
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text("\(subtitle) · 双指缩放或双击放大")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if scale != 1 {
                    Button("1:1") { scale = 1; lastScale = 1 }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            ZStack {
                backdropView
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in scale = min(max(lastScale * value, 1), 5) }
                                .onEnded { _ in lastScale = scale }
                        )
                        .onTapGesture(count: 2) {
                            if scale > 1.2 { scale = 1; lastScale = 1 } else { scale = 2.5; lastScale = 2.5 }
                        }
                } else {
                    Text(loaded ? "无法显示预览" : "正在加载高清预览…").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            HStack(spacing: 8) {
                Picker("背景", selection: $backdrop) {
                    Text("棋盘格").tag(0)
                    Text("深色").tag(1)
                    Text("浅色").tag(2)
                }
                .pickerStyle(.segmented)
                if let actionTitle, let onAction {
                    Button(actionTitle) { onAction(); dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
        }
        .task(id: path) {
            loaded = false
            image = await Task.detached(priority: .userInitiated) { lobbyLoadImage(at: path) }.value
            loaded = true
        }
    }

    @ViewBuilder
    private var backdropView: some View {
        switch backdrop {
        case 1:
            Color(red: 0.06, green: 0.07, blue: 0.09)
        case 2:
            Color(red: 0.91, green: 0.92, blue: 0.94)
        default:
            Canvas { context, size in
                let cell: CGFloat = 24
                var y: CGFloat = 0
                var row = 0
                while y < size.height {
                    var x: CGFloat = 0
                    var col = 0
                    while x < size.width {
                        context.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)),
                                     with: .color((row + col) % 2 == 0 ? Color(white: 0.23) : Color(white: 0.13)))
                        x += cell; col += 1
                    }
                    y += cell; row += 1
                }
            }
        }
    }
}

private struct LobbyThumbImage: View {
    let path: String
    @State private var image: UIImage?
    @State private var loaded = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground))
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(3)
            } else if loaded {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: path) {
            image = await Task.detached(priority: .userInitiated) { lobbyLoadImage(at: path) }.value
            loaded = true
        }
    }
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

private struct LobbyCatalogThumb: View {
    let hash: String
    let url: String
    @State private var image: UIImage?
    @State private var loaded = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground))
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(3)
            } else if loaded {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: hash) {
            var path = ""
            for _ in 0..<14 {
                path = lobbyCatalogPreviewPath(hash: hash, url: url)
                if !path.isEmpty { break }
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
            image = await Task.detached(priority: .userInitiated) { lobbyLoadImage(at: path) }.value
            loaded = true
        }
    }
}

private struct LobbyCatalogLightbox: View {
    let entry: WsCatalogEntry
    let local: WsLocalEntry?
    let slotIndex: Int
    let previewPath: () async -> String
    let onAction: (Int32) -> Void
    @State private var path: String?
    var body: some View {
        Group {
            if let path {
                LobbyWorkshopPreview(
                    title: entry.name,
                    subtitle: "\(entry.author.isEmpty ? "" : entry.author + " · ")下载 \(entry.downloads)",
                    path: path,
                    actionTitle: local == nil ? "下载到本地库" : local!.active ? "恢复默认" : "应用",
                    onAction: {
                        if let local {
                            onAction(local.active
                                ? DDNetLobbyResourceClearActive(Int32(slotIndex))
                                : DDNetLobbyResourceApply(Int32(slotIndex), local.id))
                        } else {
                            onAction(DDNetLobbyResourceDownload(entry.hash))
                        }
                    })
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载高清预览…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { path = await previewPath() }
    }
}

private struct LobbyLocalLightbox: View {
    let entry: WsLocalEntry
    let slotIndex: Int
    let path: String
    let onAction: (Int32) -> Void
    var body: some View {
        LobbyWorkshopPreview(
            title: entry.name,
            subtitle: "\(entry.author.isEmpty ? "" : entry.author + " · ")\(entry.source == "workshop" ? "工坊下载" : "本地导入") · \(max(1, entry.size / 1024)) KB",
            path: path,
            actionTitle: entry.active ? "恢复默认" : "应用",
            onAction: {
                onAction(entry.active
                    ? DDNetLobbyResourceClearActive(Int32(slotIndex))
                    : DDNetLobbyResourceApply(Int32(slotIndex), entry.id))
            })
    }
}

enum LobbyWorkshopImportKind {
    case resource
    case sound
}

struct LobbyWorkshop: View {
    let liveSession: Bool

    init(liveSession: Bool = false) {
        self.liveSession = liveSession
    }

    @Environment(\.dismiss) private var dismiss
    @State private var slotIndex = 0
    @State private var sortIndex = 0
    @State private var busy = true
    @State var errorText = ""
    @State private var catalog: [WsCatalogEntry] = []
    @State private var locals: [WsLocalEntry] = []
    @State private var slots: [WsSlotInfo] = []
    @State private var importPresented = false
    @State private var lightbox: LobbyLightboxTarget?
    @State private var localThumbPaths: [String: String] = [:]
    @State private var query = ""
    @State private var queryTask: Task<Void, Never>?
    @State private var pendingDelete: WsLocalEntry?
    @State private var importKind: LobbyWorkshopImportKind = .resource
    @State var soundActive = false
    @State var soundError = ""

    private let fallbackFolders = ["game", "entities", "entity_bg", "hud", "particles", "emoticons", "extras"]
    private let fallbackLabels = ["游戏", "DDNet 实体层", "实体层背景图", "HUD", "粒子", "表情", "其他"]

    var currentFolder: String {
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

    private var catalogSortWire: Int {
        sortIndex
    }

    private var visibleEntries: [WsCatalogEntry] {
        catalog
    }

    private func refreshLocals() {
        guard let data = try? lobbyResourceData(catalog: false),
              let snapshot = try? JSONDecoder().decode(WsLibrarySnapshot.self, from: data) else { return }
        slots = snapshot.slots
        locals = slots.indices.contains(slotIndex) ? slots[slotIndex].entries : []
        var paths: [String: String] = [:]
        for entry in locals {
            var path = lobbyLocalResourcePath(slot: slotIndex, id: entry.id, kind: 1)
            if path.isEmpty {
                path = lobbyLocalResourcePath(slot: slotIndex, id: entry.id, kind: 0)
            }
            paths[entry.id] = path
        }
        localThumbPaths = paths
    }

    private func localMatch(for entry: WsCatalogEntry) -> WsLocalEntry? {
        locals.first { !$0.hash.isEmpty && $0.hash == entry.hash }
    }

    private func catalogPreviewPath(for entry: WsCatalogEntry) async -> String {
        for _ in 0..<14 {
            let path = lobbyCatalogPreviewPath(hash: entry.hash, url: entry.preview)
            if !path.isEmpty { return path }
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        return ""
    }

    private func pollCatalog() {
        Task {
            for _ in 0..<80 {
                let folder = currentFolder
                let search = query
                let sort = catalogSortWire
                guard let data = try? lobbyResourceData(catalog: true, folder: folder, search: search, sort: sort),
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

    private func workshopAction(_ status: Int32, reload: Bool = false) {
        errorText = status == 0 ? "" : "操作失败（\(status)）"
        refreshLocals()
        if status == 0 {
            pollCatalog()
            if reload { requestLiveReload() }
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
            if liveSession {
                Section("音效包") {
                    HStack {
                        Text(soundActive ? "自定义音效包" : "默认")
                        Spacer()
                        Button("导入音效 ZIP") {
                            importKind = .sound
                            importPresented = true
                        }
                        if soundActive {
                            Button("恢复默认") {
                                applySoundStatus(DDNetLobbySoundPackClear())
                            }
                        }
                    }
                    if !soundError.isEmpty {
                        Text(soundError).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            Section("本地资源库") {
                if locals.isEmpty {
                    Text("暂无本地资源，可从工坊下载或导入")
                        .foregroundStyle(.secondary)
                }
                ForEach(locals) { entry in
                    HStack(spacing: 10) {
                        LobbyThumbImage(path: localThumbPaths[entry.id] ?? "")
                            .accessibilityLabel("点击放大预览")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).lineLimit(1)
                            Text("\(entry.author.isEmpty ? "" : entry.author + " · ")\(entry.source == "workshop" ? "工坊下载" : "本地导入") · \(max(1, entry.size / 1024)) KB\(entry.active ? " · 使用中" : "")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !entry.active {
                            Button("应用") { workshopAction(DDNetLobbyResourceApply(Int32(slotIndex), entry.id), reload: true) }
                        } else {
                            Button("恢复默认") { workshopAction(DDNetLobbyResourceClearActive(Int32(slotIndex)), reload: true) }
                        }
                        Button("删除", role: .destructive) { pendingDelete = entry }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { lightbox = .local(entry) }
                }
                HStack {
                    Button("导入文件") {
                        importKind = .resource
                        importPresented = true
                    }
                    Spacer()
                    Button("恢复默认") { workshopAction(DDNetLobbyResourceClearActive(Int32(slotIndex)), reload: true) }
                }
            }
            Section("工坊目录") {
                HStack {
                    Picker("排序", selection: $sortIndex) {
                        Text("默认").tag(0)
                        Text("名称 A-Z").tag(1)
                        Text("名称 Z-A").tag(2)
                        Text("作者").tag(3)
                        Text("下载量").tag(4)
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
                    HStack(spacing: 10) {
                        LobbyCatalogThumb(hash: entry.hash, url: entry.preview)
                            .accessibilityLabel("点击放大预览")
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
                    .contentShape(Rectangle())
                    .onTapGesture { lightbox = .catalog(entry, local: localMatch(for: entry)) }
                }
            }
        }
        .navigationTitle("资源与工坊")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索名称或作者")
        .onChange(of: query) { _, _ in
            queryTask?.cancel()
            queryTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                pollCatalog()
            }
        }
        .onChange(of: sortIndex) { _, _ in pollCatalog() }
        .onDisappear { queryTask?.cancel() }
        .sheet(item: $lightbox) { target in
            switch target {
            case let .catalog(entry, local):
                LobbyCatalogLightbox(entry: entry, local: local, slotIndex: slotIndex,
                                     previewPath: { await catalogPreviewPath(for: entry) },
                                     onAction: { status in workshopAction(status, reload: local != nil) })
            case let .local(entry):
                LobbyLocalLightbox(entry: entry, slotIndex: slotIndex,
                                   path: localThumbPaths[entry.id] ?? lobbyLocalResourcePath(slot: slotIndex, id: entry.id, kind: 0),
                                   onAction: { status in workshopAction(status, reload: true) })
            }
        }
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .onAppear {
            refreshLocals()
            startRefresh()
            var active: Int32 = 0
            if DDNetLobbySoundPackActive(&active) == 0 {
                soundActive = active != 0
            }
        }
        .fileImporter(isPresented: $importPresented,
                      allowedContentTypes: importKind == .sound ? [.zip]
                        : (currentIsMap ? [UTType(filenameExtension: "map") ?? .data] : [.png]),
                      allowsMultipleSelection: false) { result in
            switch result {
            case let .success(urls):
                if let url = urls.first {
                    if importKind == .sound {
                        handleSoundImport(.success(url))
                    } else {
                        handleImport(.success(url))
                    }
                }
            case let .failure(error):
                if importKind == .sound {
                    soundError = "无法打开所选文件：\(error.localizedDescription)"
                } else {
                    errorText = "无法打开所选文件：\(error.localizedDescription)"
                }
            }
        }
        .alert("删除资源？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("删除", role: .destructive) {
                if let entry = pendingDelete {
                    workshopAction(DDNetLobbyResourceDelete(Int32(slotIndex), entry.id), reload: true)
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.active == true
                 ? "「\(pendingDelete?.name ?? "")」正在使用中，删除后该槽位会恢复默认资源。"
                 : "将删除「\(pendingDelete?.name ?? "")」，此操作无法撤销。")
        }
    }
}
