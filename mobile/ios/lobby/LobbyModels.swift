import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Settings, ping and session organisation all go through the C ABI bridges
// in EngineBridge.h; Swift only renders and forwards user intent.
// Literals below mirror spectator_api.h (QM_SPECTATOR_ABI_VERSION = 6,
// PING states 0...4).
let lobbyAbiExpectedVersion: Int32 = 6
// Mirrors QM_MOBILE_MENU_ACTION_DISCONNECT in spectator/mobile_menu.h.
let lobbyMenuActionDisconnect: Int32 = 2

func readLobbySettings() -> (frameRate: Int, autoSpectate: Bool, hideHud: Bool, vsync: Bool)? {
    var frameRate: Int32 = 0
    var autoSpectate: Int32 = 0
    var hideHud: Int32 = 0
    var vsync: Int32 = 0
    var revision: UInt64 = 0
    guard DDNetLobbySettingsSnapshot(&frameRate, &autoSpectate, &hideHud, &vsync, &revision) == 0 else { return nil }
    return (Int(frameRate), autoSpectate != 0, hideHud != 0, vsync != 0)
}

// Mirrors the HarmonyOS shell: explicit picks map to engine language
// files, index 0 follows the system locale ("" = English defaults).
func lobbyLanguageFile(index: Int) -> String {
    switch index {
    case 1: return "languages/simplified_chinese.txt"
    case 2: return "languages/traditional_chinese.txt"
    case 3: return ""
    case 4: return "languages/japanese.txt"
    case 5: return "languages/korean.txt"
    default:
        let language = Locale.current.language
        let code = language.languageCode?.identifier.lowercased() ?? ""
        if code.hasPrefix("zh") {
            let region = language.region?.identifier.uppercased() ?? ""
            let script = language.script?.identifier.lowercased() ?? ""
            return (region == "TW" || region == "HK" || region == "MO" || script.contains("hant"))
                ? "languages/traditional_chinese.txt" : "languages/simplified_chinese.txt"
        }
        if code.hasPrefix("ja") { return "languages/japanese.txt" }
        if code.hasPrefix("ko") { return "languages/korean.txt" }
        return ""
    }
}

struct GameLanguageOption: Identifiable {
    let file: String
    let label: String
    var id: String { label + "|" + file }
}

// Full engine language list from the bundled data/languages/index.txt
// (same 4-lines-per-entry format Android parses); falls back to the
// previous hardcoded six when the bundle index is unavailable.
func loadLobbyLanguages() -> [GameLanguageOption] {
    let fallback: [GameLanguageOption] = [
        GameLanguageOption(file: "system", label: "跟随系统"),
        GameLanguageOption(file: "", label: "English"),
        GameLanguageOption(file: "languages/simplified_chinese.txt", label: "简体中文"),
        GameLanguageOption(file: "languages/traditional_chinese.txt", label: "繁體中文"),
        GameLanguageOption(file: "languages/japanese.txt", label: "日本語"),
        GameLanguageOption(file: "languages/korean.txt", label: "한국어"),
    ]
    var candidates: [URL] = []
    if let url = Bundle.main.url(forResource: "index", withExtension: "txt", subdirectory: "data/languages") {
        candidates.append(url)
    }
    if let url = Bundle.main.url(forResource: "index", withExtension: "txt", subdirectory: "languages") {
        candidates.append(url)
    }
    candidates.append(Bundle.main.bundleURL.appendingPathComponent("data/languages/index.txt"))
    candidates.append(Bundle.main.bundleURL.appendingPathComponent("languages/index.txt"))
    for url in candidates {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        if lines.count >= 4 {
            var options = [GameLanguageOption(file: "system", label: "跟随系统"),
                           GameLanguageOption(file: "", label: "English")]
            var index = 0
            while index + 3 < lines.count {
                let rawLabel = lines[index + 1]
                let label = rawLabel.hasPrefix("== ") ? String(rawLabel.dropFirst(3)) : rawLabel
                options.append(GameLanguageOption(file: "languages/\(lines[index]).txt", label: label))
                index += 4
            }
            if options.count > 2 {
                return options
            }
        }
    }
    return fallback
}

func fitGameUtf8(_ text: String, capacity: Int) -> String {
    var bytes = 0
    var result = ""
    for scalar in text.unicodeScalars {
        if scalar.value == 0 || (0xD800...0xDFFF).contains(scalar.value) { break }
        let next = scalar.value <= 0x7F ? 1 : scalar.value <= 0x7FF ? 2 : scalar.value <= 0xFFFF ? 3 : 4
        if bytes + next > capacity { break }
        bytes += next
        result.unicodeScalars.append(scalar)
    }
    return result
}

func lobbyResolvedLanguageFile(selection: String) -> String {
    if selection == "system" {
        return lobbyLanguageFile(index: 0)
    }
    if selection == "english" {
        return ""
    }
    return selection
}

func applyLobbySettings(frameRate: Int, autoSpectate: Bool, hideHud: Bool, vsync: Bool) {
    let defaults = UserDefaults.standard
    // UserDefaults is the cold-start persistence mirror (same role as Android
    // SharedPreferences); the ABI settings snapshot stays the runtime truth.
    defaults.set(frameRate, forKey: "frameRate")
    defaults.set(autoSpectate, forKey: "autoSpectate")
    defaults.set(hideHud, forKey: "hideHud")
    defaults.set(vsync, forKey: "vsync")
    let languageSelection = defaults.string(forKey: "languageFileSel") ?? "system"
    let languageFile = lobbyResolvedLanguageFile(selection: languageSelection)
    let autoDemo = (defaults.object(forKey: "autoDemoRecord") as? NSNumber)?.boolValue ?? true
    let autoDemoMax = (defaults.object(forKey: "autoDemoMax") as? NSNumber)?.intValue ?? 20
    languageFile.withCString { language in
        _ = DDNetLobbySettingsApply(Int32(frameRate), autoSpectate ? 1 : 0, hideHud ? 1 : 0, vsync ? 1 : 0,
            language, autoDemo ? 1 : 0, Int32(autoDemoMax))
    }
}

// Game options shared with Android/HarmonyOS (wire ids mirror
// GamePreferences.kt / Index.ets). Ids 9/10/16 travel through
// applyLobbySettings instead, so they are excluded here.
func applyLobbyGameOptions() {
    let defaults = UserDefaults.standard
    func storedBool(_ key: String, _ fallback: Bool) -> Bool {
        (defaults.object(forKey: key) as? NSNumber)?.boolValue ?? fallback
    }
    func storedInt(_ key: String, _ fallback: Int) -> Int {
        (defaults.object(forKey: key) as? NSNumber)?.intValue ?? fallback
    }
    func on(_ value: Bool) -> Int32 { value ? 1 : 0 }
    let words: [Int32] = [1,
        1, on(storedBool("gameFps", false)),
        2, on(storedBool("gameNameplates", true)),
        3, on(storedBool("gameClan", false)),
        4, on(storedBool("gameHookGuide", true)),
        5, Int32(storedInt("gameOtherTeams", 1)),
        6, on(storedBool("gameChat", true)),
        7, on(storedBool("gameKillFeed", true)),
        8, on(storedBool("gameHighDetail", true)),
        11, Int32(storedInt("gameMainVol", 30)),
        12, Int32(storedInt("gameAmbientVol", 100)),
        13, Int32(storedInt("gameEffectsVol", 100)),
        14, Int32(storedInt("gameUiVol", 100)),
        15, on(storedBool("gameMotd", true)),
        17, Int32(storedInt("gameDragSmooth", 60)),
        18, Int32(storedInt("gameDragSpeed", 100)),
        19, Int32(storedInt("gamePanelOpacity", 70)),
        20, on(storedBool("gameScoreHud", false))]
    words.withUnsafeBufferPointer { buffer in
        _ = DDNetLobbyGameOptionsApply(buffer.baseAddress, Int32(buffer.count))
    }
}

func lobbyFullRevision() -> (serverRevision: UInt64, pingRevision: UInt64, loading: Bool)? {
    var serverRevision: UInt64 = 0
    var pingRevision: UInt64 = 0
    var loading: Int32 = 0
    guard DDNetLobbyFullRevision(&serverRevision, &pingRevision, &loading) == 0 else { return nil }
    return (serverRevision, pingRevision, loading != 0)
}

func setLobbyPingTargets(_ addresses: [String]) {
    let cStrings = addresses.prefix(2048).map { strdup($0) }
    defer { cStrings.forEach { free($0) } }
    let pointers: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) }
    _ = pointers.withUnsafeBufferPointer { buffer in
        DDNetLobbySetPingTargets(buffer.baseAddress, Int32(buffer.count))
    }
}

func lookupLobbyPlayer(_ name: String) async -> String? {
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

struct FriendProfileFetch: Sendable {
    let date: String
    let skinName: String
    let clan: String
    let colorBody: Int?
    let colorFeet: Int?
}

// DDStats friend profile through the C ABI; the blocking call runs on a
// global queue (same pattern as lobbyPingBatch), never
// on the main thread. Non-OK statuses (incl. NOT_FOUND / NETWORK_ERROR)
// map to nil so callers keep their retry/merge behaviour.
func fetchFriendProfile(_ name: String) async -> FriendProfileFetch? {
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
func supportedFrameRates() -> [Int] {
    let maximum = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.maximumFramesPerSecond }.max() ?? 60
    var rates = Set([30, 60, 90, 120, 144, 165, 240].filter { $0 <= maximum })
    rates.insert(maximum)
    return rates.sorted(by: >)
}

private struct LobbyStartRequest {
    var server = ""
    var followName = ""
    var followClan = ""
    var demo: URL?
}

@MainActor
final class LobbySession: ObservableObject {
    @Published var error: String?
    @Published var abiMismatch = false
    @Published private(set) var demoRevision = 0
    @Published private(set) var spectatorRevision = 0
    @Published private(set) var canRetry = false
    private var pending = false
    private var lastRequest: LobbyStartRequest?
    private var timeoutTask: Task<Void, Never>?
    private var timedOut = false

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
        let playerName = fitGameUtf8(defaults.string(forKey: "playerName") ?? "", capacity: 15)
        let playerClan = fitGameUtf8(defaults.string(forKey: "playerClan") ?? "", capacity: 11)
        let skinSource = Int32(max(0, min(4, defaults.integer(forKey: "skinSource"))))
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
        if accepted {
            error = nil
            canRetry = false
            timedOut = false
            lastRequest = LobbyStartRequest(server: server, followName: followName, followClan: followClan, demo: demo)
            timeoutTask?.cancel()
            timeoutTask = nil
            if demo == nil { startConnectionWatchdog() }
        } else {
            error = "无法启动观战或回放。"
        }
    }

    private func startConnectionWatchdog() {
        timeoutTask = Task { [weak self] in
            var lastState: Int32 = -1
            var lastDetail: Int32 = -1
            var lastAmount: Int32 = -1
            var lastProgress = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, self.pending else { return }
                var state: Int32 = 0
                var detail: Int32 = 0
                var amount: Int32 = 0
                var ready: Int32 = 0
                _ = DDNetLobbyGameStatus(&state, &detail, &amount, &ready)
                if ready != 0 { return }
                if state != lastState || detail != lastDetail || amount / 4096 != lastAmount / 4096 {
                    lastState = state
                    lastDetail = detail
                    lastAmount = amount
                    lastProgress = Date()
                }
                if Date().timeIntervalSince(lastProgress) >= 15 {
                    self.timedOut = true
                    DDNetIosMenuAction(lobbyMenuActionDisconnect)
                    return
                }
            }
        }
    }

    func retry() {
        guard let request = lastRequest else { return }
        error = nil
        start(server: request.server, followName: request.followName, followClan: request.followClan, demo: request.demo)
    }

    func didReturn(error: String?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        let wasTimedOut = timedOut
        timedOut = false
        pending = false
        demoRevision += 1
        if let request = lastRequest, request.demo == nil {
            spectatorRevision += 1
        }
        if wasTimedOut {
            self.error = "连接或加载已停滞 15 秒。请检查网络后重试。"
            canRetry = lastRequest != nil
        } else {
            self.error = error
            canRetry = error != nil && lastRequest != nil
        }
    }
}

struct CommunitySummary: Identifiable, Equatable {
    let id: String
    let name: String
    let servers: Int
    let players: Int
}

@MainActor
final class LobbyDirectoryModel: ObservableObject {
    @Published private(set) var servers: [Server] = []
    @Published private(set) var communities: [CommunitySummary] = []
    @Published private(set) var loaded = false
    @Published private(set) var loading = false
    @Published private(set) var error = false
    @Published private(set) var generation = 0
    private var lastServerRevision: UInt64?

    func reload() async {
        if !loaded, let cachedData = try? lobbySnapshotData() {
            _ = apply(cachedData)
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
                guard !entries.loading else {
                    try await Task.sleep(nanoseconds: 150_000_000)
                    continue
                }
                if let revision = entries.revision, revision == lastServerRevision, !servers.isEmpty {
                    loaded = true
                    error = false
                    generation += 1
                    return
                }
                lastServerRevision = entries.revision
                guard apply(data) else { throw URLError(.zeroByteResource) }
                return
            }
            throw URLError(.timedOut)
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }

    @MainActor
    private func apply(_ data: Data) -> Bool {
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
        error = false
        loaded = true
        generation += 1
        return true
    }
}

struct LobbySnapshot: Decodable {
    let revision: UInt64?
    let loading: Bool
    let communities: [LobbyCommunity]?
    let servers: [LobbyServer]?
}

struct LobbyCommunity: Decodable {
    let id: String
    let name: String
    let servers: Int
    let players: Int
}

struct LobbyServer: Decodable {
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
    let mapDifficulty: String?
    let displayName: String?
    let regionCode: String?
    let regionLabel: String?
    let clients: [LobbyClient]?
}

struct LobbyClient: Decodable {
    let name: String
    let clan: String
    let skin: String?
    let colorBody: Int?
    let colorFeet: Int?
}

struct ServerClient: Hashable {
    let name: String
    let clan: String
    let skinName: String
    let colorBody: Int?
    let colorFeet: Int?
}

struct Server: Identifiable, Hashable {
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
    var mapDifficulty: String = ""
    let displayName: String
    let regionCode: String
    let regionLabel: String
}


// 与 Android ServerBookmarks / HarmonyOS LobbyLogic 同口径的服务器书签。
struct ServerBookmark: Codable, Hashable {
    let address: String
    let name: String
    var key: String { serverBookmarkKey(address) }
}

func serverBookmarkKey(_ address: String) -> String {
    address.contains("://") ? String(address.split(separator: "://", maxSplits: 1).last ?? "") : address
}

func normalizeServerAddress(_ input: String) -> String? {
    let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return nil }
    var buffer = [CChar](repeating: 0, count: 512)
    let status = buffer.withUnsafeMutableBufferPointer { output in
        raw.withCString { DDNetLobbyNormalizeServerAddress($0, output.baseAddress, 512) }
    }
    guard status == 0 else { return nil }
    let normalized = String(cString: buffer)
    return normalized.isEmpty ? nil : normalized
}

func parseServerBookmarks(_ raw: Data?) -> [ServerBookmark] {
    guard let raw, let items = try? JSONDecoder().decode([ServerBookmark].self, from: raw) else { return [] }
    var seen = Set<String>()
    return items.compactMap { item in
        guard let address = normalizeServerAddress(item.address), seen.insert(serverBookmarkKey(address)).inserted else { return nil }
        return ServerBookmark(address: address, name: item.name.isEmpty ? address : item.name)
    }
}

func shortcutServers(_ bookmarks: [ServerBookmark], _ servers: [Server]) -> [Server] {
    let byKey = Dictionary(uniqueKeysWithValues: servers.map { (serverBookmarkKey($0.pingAddress), $0) })
    return bookmarks.map { bookmark in
        byKey[bookmark.key] ?? Server(id: bookmark.address, name: bookmark.name, map: "", mode: "", players: 0,
                                      capacity: 0, clients: [], community: "", pingAddress: bookmark.address,
                                      location: "", displayName: bookmark.name, regionCode: "", regionLabel: "")
    }
}

struct CountryOption: Identifiable, Decodable {
    let label: String
    let codes: String
    var id: String { codes }
}

struct PinnedChipInfo: Identifiable {
    let key: String
    let label: String
    let selected: Bool
    var id: String { key }
}

struct LobbyViewFriendServer: Decodable {
    let address: String
    let clientName: String
    let clientClan: String
    let pingMs: Int?
    let clientSkin: String?
    let clientCountry: Int?
    let clientColorBody: Int?
    let clientColorFeet: Int?
}

struct LobbyViewFriend: Decodable {
    let name: String
    let clan: String
    let pinned: Int
    let online: Int
    let lastSeen: String
    let servers: [LobbyViewFriendServer]?
}

struct LobbyFriendGroup: Decodable {
    let key: String
    let friends: [LobbyViewFriend]?
}

struct LobbyView: Decodable {
    let revision: UInt64?
    let loading: Bool?
    let servers: [LobbyServer]?
    let friendGroups: [LobbyFriendGroup]?
    let friendOnlineCount: Int?
    let countryOptions: [CountryOption]?
    let modeOptions: [String]?
}

func lobbyServerRevision() -> (revision: UInt64, loading: Bool)? {
    var revision: UInt64 = 0
    var loading: Int32 = 0
    guard DDNetLobbyServerRevision(&revision, &loading) == 0 else { return nil }
    return (revision, loading != 0)
}

func lobbySnapshotData() throws -> Data {
    for _ in 0..<3 {
        var length: Int32 = 0
        guard DDNetLobbyServerSnapshot(nil, 0, &length) == 0, length > 0 else {
            throw URLError(.cannotParseResponse)
        }
        // 预留余量并在长度变化时重试，避免刷新瞬间快照变大导致读取失败。
        let capacity = Int(length) + 65536
        var buffer = [CChar](repeating: 0, count: capacity)
        let status = buffer.withUnsafeMutableBufferPointer { pointer in
            DDNetLobbyServerSnapshot(pointer.baseAddress, Int32(capacity), &length)
        }
        if status == 0 {
            return Data(bytes: buffer, count: Int(length))
        }
    }
    throw URLError(.cannotParseResponse)
}

func lobbyViewData() throws -> Data {
    for _ in 0..<3 {
        var length: Int32 = 0
        guard DDNetLobbyView(nil, 0, &length) == 0, length > 0 else {
            throw URLError(.cannotParseResponse)
        }
        let capacity = Int(length) + 65536
        var buffer = [CChar](repeating: 0, count: capacity)
        let status = buffer.withUnsafeMutableBufferPointer { pointer in
            DDNetLobbyView(pointer.baseAddress, Int32(capacity), &length)
        }
        if status == 0 {
            return Data(bytes: buffer, count: Int(length))
        }
    }
    throw URLError(.cannotParseResponse)
}

func lobbyPlayerSearchData(_ query: String) throws -> Data {
    for _ in 0..<3 {
        var length: Int32 = 0
        guard query.withCString({ DDNetLobbyPlayerSearchJson($0, nil, 0, &length) }) == 0, length > 0 else {
            throw URLError(.cannotParseResponse)
        }
        let capacity = Int(length) + 65536
        var buffer = [CChar](repeating: 0, count: capacity)
        let status = query.withCString { queryPointer in
            buffer.withUnsafeMutableBufferPointer { pointer in
                DDNetLobbyPlayerSearchJson(queryPointer, pointer.baseAddress, Int32(capacity), &length)
            }
        }
        if status == 0 {
            return Data(bytes: buffer, count: Int(length))
        }
    }
    throw URLError(.cannotParseResponse)
}

func searchLobbyPlayers(_ query: String) -> [Server] {
    guard let data = try? lobbyPlayerSearchData(query) else { return [] }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard let view = try? decoder.decode(LobbyView.self, from: data) else { return [] }
    return lobbyViewServers(view)
}

func setLobbyQuery(_ fields: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: fields),
          let json = String(data: data, encoding: .utf8) else { return }
    _ = json.withCString { DDNetLobbyQuerySet($0) }
}

func replaceLobbyFriends(_ friends: [String], pinned: Set<String>) {
    let query = friends.map { ["name": $0, "clan": "", "pinned": pinned.contains($0)] as [String: Any] }
    guard let data = try? JSONSerialization.data(withJSONObject: query),
          let json = String(data: data, encoding: .utf8) else { return }
    _ = json.withCString { DDNetLobbyFriendsReplace($0) }
}

func fetchLobbyView() -> LobbyView? {
    guard let data = try? lobbyViewData() else { return nil }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try? decoder.decode(LobbyView.self, from: data)
}

func lobbyViewServers(_ view: LobbyView) -> [Server] {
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
                      flags: entry.flags ?? 0, location: entry.location ?? "",
                      mapDifficulty: entry.mapDifficulty ?? "",
                      displayName: ((entry.displayName ?? "").isEmpty ? entry.name : (entry.displayName ?? entry.name)),
                      regionCode: entry.regionCode ?? "",
                      regionLabel: entry.regionLabel ?? "")
    }
}
