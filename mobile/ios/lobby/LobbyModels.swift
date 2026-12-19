import SwiftUI
import UIKit
import UniformTypeIdentifiers

import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Settings, ping and session organisation all go through the C ABI bridges
// in EngineBridge.h; Swift only renders and forwards user intent.
// Literals below mirror spectator_api.h (QM_SPECTATOR_ABI_VERSION = 5,
// PING states 0...4).
let lobbyAbiExpectedVersion: Int32 = 5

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
        18, Int32(storedInt("gameDragSpeed", 100))]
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
    return Set([30, 60, maximum].filter { $0 <= maximum }).sorted(by: >)
}

@MainActor
final class LobbySession: ObservableObject {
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
        if !accepted { error = "无法启动观战或回放。" }
    }

    func didReturn(error: String?) {
        pending = false
        demoRevision += 1
        self.error = error
    }
}

struct CommunitySummary: Identifiable {
    let id: String
    let name: String
    let servers: Int
    let players: Int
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
    // 与 Android/HarmonyOS 同口径短名：DDNet CHN 段名 + Axiom 类别-区段。
    var displayName: String { shortenServerDisplayName(name: name, gameType: mode) }
}

private let chinaServerShortNameRegex = try! NSRegularExpression(pattern: "^DDNet\\s+CHN\\s*(\\d+)\\s+(.+?)\\s+[-–—]\\s+.+$", options: [.caseInsensitive])

private func shortenChinaServerName(_ name: String) -> String {
    guard name.lowercased().hasPrefix("ddnet chn") else { return name }
    let range = NSRange(name.startIndex..., in: name)
    guard let match = chinaServerShortNameRegex.firstMatch(in: name, range: range),
          match.numberOfRanges > 2,
          let numberRange = Range(match.range(at: 1), in: name),
          let segmentRange = Range(match.range(at: 2), in: name) else { return name }
    return "CHN \(name[numberRange]) \(name[segmentRange])"
}

private func axiomDifficultyKey(_ name: String) -> String? {
    let lower = name.lowercased()
    if lower.contains("ddmax") {
        if lower.contains("easy") { return "DDmaX Easy" }
        if lower.contains("next") { return "DDmaX Next" }
        if lower.contains("pro") { return "DDmaX Pro" }
        if lower.contains("nut") { return "DDmaX Nut" }
        return "DDmaX"
    }
    if lower.contains("oldschool") || name.contains("传统") { return "Oldschool" }
    if lower.contains("novice") || name.contains("普通") || name.contains("简单") { return "Novice" }
    if lower.contains("moderate") || name.contains("中阶") { return "Moderate" }
    if lower.contains("brutal") || name.contains("高阶") || name.contains("困难") { return "Brutal" }
    if lower.contains("insane") || name.contains("疯狂") { return "Insane" }
    if lower.contains("dummy") || name.contains("分身") { return "Dummy" }
    if lower.contains("solo") || name.contains("单人") { return "Solo" }
    if lower.contains("event") || name.contains("活动") { return "活动" }
    if name.contains("极限") { return "极限" }
    if name.contains("训练") { return "训练" }
    if name.contains("娱乐") { return "娱乐" }
    return nil
}

private func axiomShortType(_ type: String) -> String {
    switch type {
    case "Novice": return "简单"
    case "Moderate": return "普通"
    case "Brutal": return "困难"
    case "Insane": return "疯狂"
    case "Solo": return "单人"
    case "Dummy": return "分身"
    default: return type
    }
}

private func axiomAxraceShortType(_ type: String) -> String {
    switch type {
    case "DDmaX Easy": return "古典 Easy"
    case "DDmaX Next": return "古典 Next"
    case "DDmaX Pro": return "古典 Pro"
    case "DDmaX Nut": return "古典 Nut"
    case "DDmaX": return "古典"
    case "Oldschool": return "传统"
    default: return axiomShortType(type)
    }
}

private func axiomLocation(_ name: String) -> String? {
    func isCjkStart(_ text: Substring) -> Bool {
        guard let scalar = text.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
    }
    if let star = name.firstIndex(of: "✦") {
        var end = star
        while end > name.startIndex && name[name.index(before: end)] == " " {
            end = name.index(before: end)
        }
        var start = end
        while start > name.startIndex && name[name.index(before: start)] != " " {
            start = name.index(before: start)
        }
        let token = name[start..<end]
        return !token.isEmpty && isCjkStart(token) ? String(token) : nil
    }
    guard let brand = name.range(of: "Axiom", options: .caseInsensitive) else { return nil }
    let candidate = name[brand.upperBound...].drop(while: { $0 == " " })
    guard isCjkStart(candidate) else { return nil }
    let token = candidate.prefix(while: { $0 != " " })
    return token.isEmpty ? nil : String(token)
}

private func shortenServerDisplayName(name: String, gameType: String) -> String {
    let lower = name.lowercased()
    guard lower.contains("axiom") else { return shortenChinaServerName(name) }
    guard var difficulty = axiomDifficultyKey(name) else { return name }
    if name.contains("普通") && !lower.contains("novice") && !name.contains("简单") {
        difficulty = "Moderate"
    }
    guard let dash = name.range(of: " - ") else { return name }
    let tail = name[dash.upperBound...].drop(while: { $0 == " " })
    guard !tail.isEmpty else { return name }
    let tailFirst = tail.prefix(while: { $0 != " " })
    let shortDifficulty = gameType.lowercased().contains("axrace") ? axiomAxraceShortType(difficulty) : axiomShortType(difficulty)
    if let location = axiomLocation(name) {
        return "\(shortDifficulty) - \(tailFirst) \(location)"
    }
    return "\(shortDifficulty) - \(tailFirst)"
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
    let scheme: String
    let authority: String
    if let range = raw.range(of: "://") {
        scheme = String(raw[..<range.lowerBound])
        authority = String(raw[range.upperBound...])
    } else {
        scheme = "tw-0.6+udp"
        authority = raw
    }
    guard scheme == "tw-0.6+udp" || scheme == "tw-0.7+udp", !authority.isEmpty,
          authority.rangeOfCharacter(from: CharacterSet(charactersIn: "/?#@ ")) == nil,
          let colon = authority.lastIndex(of: ":"), colon != authority.startIndex,
          let port = Int(authority[authority.index(after: colon)...]), (1...65535).contains(port) else {
        return nil
    }
    let host = String(authority[..<colon]).lowercased()
    return "\(scheme)://\(host):\(port)"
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
                                      location: "")
    }
}

struct CountryOption: Identifiable {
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
                      mapDifficulty: entry.mapDifficulty ?? "")
    }
}
