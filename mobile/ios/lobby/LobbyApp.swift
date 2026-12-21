import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CFNetwork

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
                if session.canRetry {
                    Button("重试") { session.retry() }
                }
                Button("返回大厅", role: .cancel) {}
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
    private enum Tab { case servers, friends, demos, admin, settings }

    @EnvironmentObject private var session: LobbySession
    @State private var selectedTab = Tab.servers
    @State private var servers: [Server] = []
    @State private var directoryLoaded = false
    @State private var selectedCommunity = ""
    @State private var serverSearch = ""
    @State private var communitySummaries: [CommunitySummary] = []

    var body: some View {
        // 与 Android 信息架构一致：服务器/好友/回放/管理/设置五页；
        // 社区筛选收进服务器页筛选面板，不再单设一页。
        TabView(selection: $selectedTab) {
            NavigationStack {
                ServerBrowser(servers: $servers, loaded: $directoryLoaded, community: $selectedCommunity,
                              search: $serverSearch, communities: $communitySummaries)
            }
            .tabItem { Label("服务器", systemImage: "server.rack") }
            .tag(Tab.servers)

            NavigationStack {
                FriendList(servers: servers, directoryLoaded: directoryLoaded)
            }
                .tabItem { Label("好友", systemImage: "person.2") }
                .tag(Tab.friends)

            NavigationStack { DemoLibrary() }
                .tabItem { Label("回放", systemImage: "play.rectangle") }
                .tag(Tab.demos)

            RconView(initialAddress: "", showClose: false, stopOnDisappear: false,
                     onWatchLive: { address in session.start(server: address) }) {}
                .tabItem { Label("管理", systemImage: "wrench.and.screwdriver") }
                .tag(Tab.admin)

            NavigationStack { LobbySettings(clearPings: { _ = DDNetLobbyClearPings() }) }
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .task {
            guard let tab = ProcessInfo.processInfo.environment["QM_TEST_TAB"] else { return }
            let delay = ProcessInfo.processInfo.environment["QM_TEST_TAB_DELAY"].flatMap(Double.init) ?? 5
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            switch tab {
            case "friends": selectedTab = .friends
            case "demos": selectedTab = .demos
            case "admin": selectedTab = .admin
            case "settings": selectedTab = .settings
            default: break
            }
        }
    }
}

private struct StorageRowItem: Identifiable {
    let label: String
    let bytes: Int64
    var id: String { label }
}

struct ReleaseNoteItem: Decodable, Identifiable {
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
    @AppStorage("autoProxy") private var autoProxy = true
    @AppStorage("manualProxy") private var manualProxy = ""
    @State private var updateCheckStatus = ""
    @State private var updateAlertText: String?
    @State private var soundActive = false
    @State private var soundImportPresented = false
    @State private var soundError = ""
    @AppStorage("autoDemoRecord") private var autoDemoRecord = true
    @AppStorage("autoDemoMax") private var autoDemoMax = 20
    @AppStorage("gameFps") private var gameShowFps = false
    @AppStorage("gameNameplates") private var gameNameplates = true
    @AppStorage("gameClan") private var gameNameplatesClan = false
    @AppStorage("gameHookGuide") private var gameHookGuide = true
    @AppStorage("gameOtherTeams") private var gameOtherTeams = 1
    @AppStorage("gameChat") private var gameShowChat = true
    @AppStorage("gameKillFeed") private var gameShowKillfeed = true
    @AppStorage("gameScoreHud") private var gameShowScoreHud = false
    @AppStorage("gameHighDetail") private var gameHighDetail = true
    @AppStorage("gameMotd") private var gameShowMotd = true
    @AppStorage("gameMainVol") private var gameMainVolume = 30
    @AppStorage("gameAmbientVol") private var gameAmbientVolume = 100
    @AppStorage("gameEffectsVol") private var gameEffectsVolume = 100
    @AppStorage("gameUiVol") private var gameUiVolume = 100
    @AppStorage("gameDragSmooth") private var gameDragSmooth = 60
    @AppStorage("gameDragSpeed") private var gameDragSpeed = 100
    @AppStorage("gamePanelOpacity") private var gamePanelOpacity = 70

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
                  let (data, response) = await fetchLobbyReleaseList(from: url),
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

    private func fetchLobbyReleaseList(from url: URL) async -> (Data, URLResponse)? {
        let manual = parseLobbyManualProxy(manualProxy)
        if autoProxy {
            if let result = try? await URLSession.shared.data(from: url) {
                return result
            }
            if let manual, let result = try? await lobbyManualProxySession(manual).data(from: url) {
                return result
            }
            return nil
        }
        if let manual, let result = try? await lobbyManualProxySession(manual).data(from: url) {
            return result
        }
        return try? await lobbyDirectSession().data(from: url)
    }

    private func compareReleaseVersions(_ a: String, _ b: String) -> ComparisonResult {
        func isAsciiDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }
        func parseVersion(_ value: String) -> (core: [String], suffix: [String])? {
            var raw = value
            if raw.hasPrefix("v") { raw.removeFirst() }
            let dash = raw.firstIndex(of: "-")
            let coreText = dash.map { String(raw[..<$0]) } ?? raw
            let suffixText = dash.map { String(raw[raw.index(after: $0)...]) }
            let core = coreText.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !core.isEmpty, core.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isAsciiDigit) }) else { return nil }
            if let suffixText {
                let suffix = suffixText.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
                guard !suffix.isEmpty, suffix.allSatisfy({ part in
                    !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
                }) else { return nil }
                return (core, suffix)
            }
            return (core, [])
        }
        func compareNumbers(_ x: String, _ y: String) -> ComparisonResult {
            let left = x.drop(while: { $0 == "0" })
            let right = y.drop(while: { $0 == "0" })
            if left.count != right.count { return left.count < right.count ? .orderedAscending : .orderedDescending }
            if left == right { return .orderedSame }
            return left < right ? .orderedAscending : .orderedDescending
        }
        let left = parseVersion(a)
        let right = parseVersion(b)
        if left == nil || right == nil {
            if left == nil && right == nil { return .orderedSame }
            return left == nil ? .orderedAscending : .orderedDescending
        }
        guard let left, let right else { return .orderedSame }
        for index in 0..<max(left.core.count, right.core.count) {
            let result = compareNumbers(index < left.core.count ? left.core[index] : "0",
                                        index < right.core.count ? right.core[index] : "0")
            if result != .orderedSame { return result }
        }
        if left.suffix.isEmpty || right.suffix.isEmpty {
            if left.suffix.isEmpty && right.suffix.isEmpty { return .orderedSame }
            return left.suffix.isEmpty ? .orderedDescending : .orderedAscending
        }
        for index in 0..<min(left.suffix.count, right.suffix.count) {
            let l = left.suffix[index]
            let r = right.suffix[index]
            let lNumeric = l.allSatisfy(isAsciiDigit)
            let rNumeric = r.allSatisfy(isAsciiDigit)
            let result: ComparisonResult
            if lNumeric && rNumeric {
                result = compareNumbers(l, r)
            } else if lNumeric {
                result = .orderedAscending
            } else if rNumeric {
                result = .orderedDescending
            } else {
                result = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            }
            if result != .orderedSame { return result }
        }
        if left.suffix.count == right.suffix.count { return .orderedSame }
        return left.suffix.count < right.suffix.count ? .orderedAscending : .orderedDescending
    }

    private func checkForUpdates() {
        Task {
            guard let url = URL(string: "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30"),
                  let (data, response) = await fetchLobbyReleaseList(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let releases = try? JSONDecoder().decode([ReleaseNoteItem].self, from: data) else {
                await MainActor.run {
                    updateCheckStatus = "无法获取版本信息"
                    updateAlertText = "无法获取版本信息，请稍后重试"
                }
                return
            }
            let latest = releases.filter { !$0.isDraft && !$0.tag.isEmpty }
                .max { compareReleaseVersions($0.tag, $1.tag) == .orderedAscending }
            guard let latest else {
                await MainActor.run { updateCheckStatus = "尚未发布可更新版本" }
                return
            }
            await MainActor.run {
                if compareReleaseVersions(latest.tag, aboutVersion) != .orderedDescending {
                    updateCheckStatus = "当前已是最新"
                } else {
                    updateCheckStatus = "发现新版本 \(latest.tag)"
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
                        let fitted = fitGameUtf8(value, capacity: 15)
                        if fitted != value { playerName = fitted }
                    }
                TextField("战队名", text: $playerClan)
                    .onChange(of: playerClan) { _, value in
                        let fitted = fitGameUtf8(value, capacity: 11)
                        if fitted != value { playerClan = fitted }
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
                HStack {
                    Text("精细调整")
                    Slider(value: Binding(
                        get: { Double(autoDemoMax) },
                        set: {
                            autoDemoMax = Int($0.rounded())
                            applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync)
                        }
                    ), in: 0...1000, step: 1)
                    Text(autoDemoMax == 0 ? "无限" : "\(autoDemoMax) 个")
                        .frame(width: 60, alignment: .trailing)
                        .foregroundStyle(.secondary)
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
                applyLobbySettings(frameRate: frameRate, autoSpectate: autoSpectate, hideHud: hideHud, vsync: vsync)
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
                gameSliderRow("面板不透明度", $gamePanelOpacity, range: 30...100)
                Toggle("显示 FPS", isOn: $gameShowFps)
                    .onChange(of: gameShowFps) { _, _ in applyLobbyGameOptions() }
                Toggle("显示昵称", isOn: $gameNameplates)
                    .onChange(of: gameNameplates) { _, _ in applyLobbyGameOptions() }
                Toggle("显示战队", isOn: $gameNameplatesClan)
                    .onChange(of: gameNameplatesClan) { _, _ in applyLobbyGameOptions() }
                Toggle("他人钩索辅助线", isOn: $gameHookGuide)
                    .onChange(of: gameHookGuide) { _, _ in applyLobbyGameOptions() }
                Picker("非同队玩家", selection: $gameOtherTeams) {
                    Text("隐藏").tag(0)
                    Text("显示").tag(1)
                    Text("半透明").tag(2)
                }
                .onChange(of: gameOtherTeams) { _, _ in applyLobbyGameOptions() }
                Toggle("聊天框", isOn: $gameShowChat)
                    .onChange(of: gameShowChat) { _, _ in applyLobbyGameOptions() }
                Toggle("击杀提示", isOn: $gameShowKillfeed)
                    .onChange(of: gameShowKillfeed) { _, _ in applyLobbyGameOptions() }
                Toggle("显示分数 HUD", isOn: $gameShowScoreHud)
                    .onChange(of: gameShowScoreHud) { _, _ in applyLobbyGameOptions() }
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
                            if status == 0 { soundActive = false }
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
                Text("排序在服务器页的排序菜单中选择").font(.caption).foregroundStyle(.secondary)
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
                NavigationLink("系统代理") { LobbyProxySettingsView() }
                Button {
                    checkForUpdates()
                } label: {
                    HStack {
                        Text("检查更新")
                        Spacer()
                        if !updateCheckStatus.isEmpty {
                            Text(updateCheckStatus).foregroundStyle(.secondary)
                        }
                    }
                }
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

struct LobbyProxyEndpoint {
    let host: String
    let port: Int
}

func parseLobbyManualProxy(_ raw: String) -> LobbyProxyEndpoint? {
    var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.lowercased().hasPrefix("http://") {
        value = String(value.dropFirst(7))
    } else if value.lowercased().hasPrefix("https://") {
        value = String(value.dropFirst(8))
    }
    if value.hasSuffix("/") { value = String(value.dropLast()) }
    guard !value.isEmpty, !value.contains(where: { $0.isWhitespace }),
          !value.contains("/"), !value.contains("@") else { return nil }
    let host: String
    let portText: String
    if value.hasPrefix("[") {
        guard let end = value.firstIndex(of: "]"), end > value.startIndex else { return nil }
        let after = value.index(after: end)
        guard after < value.endIndex, value[after] == ":" else { return nil }
        host = String(value[value.index(after: value.startIndex)..<end])
        portText = String(value[value.index(after: after)...])
    } else {
        guard let colon = value.lastIndex(of: ":"), colon > value.startIndex else { return nil }
        guard value.firstIndex(of: ":") == colon else { return nil }
        host = String(value[..<colon])
        portText = String(value[value.index(after: colon)...])
    }
    guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let port = Int(portText), (1...65535).contains(port),
          String(port) == portText else { return nil }
    return LobbyProxyEndpoint(host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: port)
}

private func lobbyDirectSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [
        kCFNetworkProxiesHTTPEnable as String: false,
        kCFNetworkProxiesHTTPSEnable as String: false,
    ]
    return URLSession(configuration: configuration)
}

private func lobbyManualProxySession(_ endpoint: LobbyProxyEndpoint) -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [
        kCFNetworkProxiesHTTPEnable as String: true,
        kCFNetworkProxiesHTTPProxy as String: endpoint.host,
        kCFNetworkProxiesHTTPPort as String: endpoint.port,
        kCFNetworkProxiesHTTPSEnable as String: true,
        kCFNetworkProxiesHTTPSProxy as String: endpoint.host,
        kCFNetworkProxiesHTTPSPort as String: endpoint.port,
    ]
    return URLSession(configuration: configuration)
}

private func lobbySystemProxy() -> LobbyProxyEndpoint? {
    guard let unmanaged = CFNetworkCopySystemProxySettings() else { return nil }
    let settings = unmanaged.takeRetainedValue() as NSDictionary
    func endpoint(_ enableKey: CFString, _ hostKey: CFString, _ portKey: CFString) -> LobbyProxyEndpoint? {
        guard let enabled = settings[enableKey as String] as? NSNumber, enabled.boolValue,
              let host = settings[hostKey as String] as? String,
              !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let port = settings[portKey as String] as? NSNumber,
              port.intValue > 0, port.intValue <= 65535 else { return nil }
        return LobbyProxyEndpoint(host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: port.intValue)
    }
    return endpoint(kCFNetworkProxiesHTTPSEnable, kCFNetworkProxiesHTTPSProxy, kCFNetworkProxiesHTTPSPort)
        ?? endpoint(kCFNetworkProxiesHTTPEnable, kCFNetworkProxiesHTTPProxy, kCFNetworkProxiesHTTPPort)
}

private func describeLobbyProxy(autoProxy: Bool, manualRaw: String) -> String {
    let manual = parseLobbyManualProxy(manualRaw)
    if autoProxy {
        if let system = lobbySystemProxy() {
            return "已识别系统代理 \(system.host):\(system.port)"
        }
        if let manual {
            return "未检测到系统代理，手动代理 \(manual.host):\(manual.port)"
        }
        return "未检测到系统代理（直连）"
    }
    if let manual {
        return "已关闭自动识别，手动代理 \(manual.host):\(manual.port)"
    }
    return "已关闭（强制直连）"
}

private struct LobbyProxySettingsView: View {
    @AppStorage("autoProxy") private var autoProxy = true
    @AppStorage("manualProxy") private var manualProxy = ""
    @State private var draft = ""
    @State private var summary = "正在检测系统代理…"
    @State private var initialized = false

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var draftValid: Bool {
        trimmedDraft.isEmpty || parseLobbyManualProxy(trimmedDraft) != nil
    }

    var body: some View {
        Form {
            Section {
                Toggle("自动识别系统代理", isOn: $autoProxy)
                    .onChange(of: autoProxy) { _, _ in refreshSummary() }
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            Section("手动代理") {
                TextField("host:port，例如 127.0.0.1:7890", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                if !draftValid {
                    Text("格式应为 host:port，端口 1–65535")
                        .font(.caption).foregroundStyle(.red)
                } else {
                    Text("自动识别失败或关闭自动识别时使用")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if !draft.isEmpty {
                        Button("清除") {
                            draft = ""
                            if !manualProxy.isEmpty {
                                manualProxy = ""
                                refreshSummary()
                            }
                        }
                    }
                    Spacer()
                    Button("保存") {
                        manualProxy = trimmedDraft
                        draft = trimmedDraft
                        refreshSummary()
                    }
                    .disabled(!draftValid || trimmedDraft == manualProxy)
                }
            }
            Section {
                Text("系统代理仅用于检查更新与加载更新日志；自动识别失败时可填写 HTTP/HTTPS 代理 host:port。关闭自动识别后若填写手动代理则使用手动代理，否则强制直连。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("系统代理")
        .onAppear {
            if !initialized {
                initialized = true
                draft = manualProxy
                refreshSummary()
            }
        }
        .onChange(of: manualProxy) { _, _ in refreshSummary() }
    }

    private func refreshSummary() {
        summary = describeLobbyProxy(autoProxy: autoProxy, manualRaw: manualProxy)
    }
}
