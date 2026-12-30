import Foundation
import UIKit

enum LobbyUpdateSource: String, CaseIterable {
    case direct
    case ghProxy = "gh_proxy"
    case ghFast = "ghfast"
    case custom

    static let ordered: [LobbyUpdateSource] = [.direct, .ghProxy, .ghFast, .custom]

    var fallbackLabel: String {
        switch self {
        case .direct: return "GitHub 直连"
        case .ghProxy: return "gh-proxy.org 镜像"
        case .ghFast: return "ghfast.top 镜像"
        case .custom: return "自定义镜像"
        }
    }
}

enum LobbyUpdateInterval {
    static let options = ["launch", "6h", "24h"]

    static func label(_ value: String) -> String {
        switch value {
        case "launch": return "每次打开"
        case "6h": return "每 6 小时"
        default: return "每 24 小时"
        }
    }
}

struct LobbyUpdateConfig {
    let autoCheck: Bool
    let interval: String
    let source: LobbyUpdateSource
    let customMirror: String
}

let lobbyUpdateAPIURL = "https://api.github.com/repos/wuqie-xuanzhao/DDNet-Mobile/releases?per_page=30"

func loadLobbyUpdateConfig(_ defaults: UserDefaults = .standard) -> LobbyUpdateConfig {
    let autoCheck = defaults.object(forKey: "autoUpdateCheck") == nil ? true : defaults.bool(forKey: "autoUpdateCheck")
    let intervalRaw = defaults.string(forKey: "updateCheckInterval") ?? "24h"
    let interval = LobbyUpdateInterval.options.contains(intervalRaw) ? intervalRaw : "24h"
    let sourceRaw = defaults.string(forKey: "updateSource") ?? LobbyUpdateSource.direct.rawValue
    let source = LobbyUpdateSource(rawValue: sourceRaw) ?? .direct
    let customMirror = defaults.string(forKey: "updateCustomMirror") ?? ""
    return LobbyUpdateConfig(autoCheck: autoCheck, interval: interval, source: source, customMirror: customMirror)
}

func isValidLobbyMirrorPrefix(_ raw: String) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return true }
    guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https",
          let host = url.host, !host.isEmpty,
          url.user == nil, url.query == nil, url.fragment == nil else { return false }
    return true
}

func resolveLobbyMirrorPrefix(_ source: LobbyUpdateSource, customMirror: String) -> String? {
    switch source {
    case .direct:
        return nil
    case .ghProxy:
        return "https://gh-proxy.org"
    case .ghFast:
        return "https://ghfast.top"
    case .custom:
        let trimmed = customMirror.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return !trimmed.isEmpty && isValidLobbyMirrorPrefix(trimmed) ? trimmed : nil
    }
}

func lobbyUpdateSourceLabel(_ source: LobbyUpdateSource, customMirror: String) -> String {
    switch source {
    case .custom:
        let trimmed = customMirror.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "自定义（未填写）" : trimmed
    default:
        return source.fallbackLabel
    }
}

func rewriteLobbyUpdateURL(_ rawURL: String, mirrorPrefix: String?) -> String {
    guard let prefix = mirrorPrefix?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
          !prefix.isEmpty,
          let url = URL(string: rawURL),
          let host = url.host?.lowercased() else { return rawURL }
    if host == "github.com" || host == "api.github.com" || host == "raw.githubusercontent.com" {
        return "\(prefix)/\(rawURL)"
    }
    return rawURL
}

func shouldRunLobbyUpdateCheck(lastChecked: Double, now: Double, interval: String) -> Bool {
    if interval == "launch" { return true }
    let intervalSeconds = interval == "6h" ? 6 * 60 * 60.0 : 24 * 60 * 60.0
    let elapsed = now - lastChecked
    return elapsed < 0 || elapsed >= intervalSeconds
}

private func updateSourceOrder(_ config: LobbyUpdateConfig) -> [LobbyUpdateSource] {
    if config.source == .direct {
        return [.direct, .ghProxy, .ghFast]
    }
    var order: [LobbyUpdateSource] = [config.source, .direct]
    if config.source != .ghProxy {
        order.append(.ghProxy)
    }
    return order
}

private func lobbyFetchWithProxy(_ url: URL, manualProxy: String, autoProxy: Bool) async -> (Data, URLResponse)? {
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

func lobbyFetchUpdateData(
    urlString: String,
    manualProxy: String,
    autoProxy: Bool,
    config: LobbyUpdateConfig = loadLobbyUpdateConfig()
) async -> (data: Data, response: URLResponse, source: String)? {
    for source in updateSourceOrder(config) {
        let prefix = resolveLobbyMirrorPrefix(source, customMirror: config.customMirror)
        if source == .custom && prefix == nil { continue }
        let rewritten = rewriteLobbyUpdateURL(urlString, mirrorPrefix: prefix)
        guard let url = URL(string: rewritten),
              let result = await lobbyFetchWithProxy(url, manualProxy: manualProxy, autoProxy: autoProxy) else {
            continue
        }
        let label = prefix == nil ? "GitHub 直连" : lobbyUpdateSourceLabel(source, customMirror: config.customMirror)
        return (result.0, result.1, label)
    }
    return nil
}

func compareLobbyReleaseVersions(_ a: String, _ b: String) -> ComparisonResult {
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

func lobbyReleasePageURL(tag: String = "") -> URL? {
    if tag.isEmpty {
        return URL(string: "https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases")
    }
    return URL(string: "https://github.com/wuqie-xuanzhao/DDNet-Mobile/releases/tag/\(tag)")
}

func openLobbyReleasePage(tag: String = "", source: LobbyUpdateSource, customMirror: String) {
    guard var raw = lobbyReleasePageURL(tag: tag)?.absoluteString else { return }
    if let prefix = resolveLobbyMirrorPrefix(source, customMirror: customMirror) {
        raw = rewriteLobbyUpdateURL(raw, mirrorPrefix: prefix)
    }
    if let url = URL(string: raw) {
        DispatchQueue.main.async {
            UIApplication.shared.open(url)
        }
    }
}

func lobbyIgnoreVersion(_ tag: String) {
    UserDefaults.standard.set(tag, forKey: "updateIgnoredVersion")
}

func lobbyCheckUpdate() async -> (release: ReleaseNoteItem, source: String)? {
    let defaults = UserDefaults.standard
    let autoProxy = defaults.object(forKey: "autoProxy") == nil ? true : defaults.bool(forKey: "autoProxy")
    let manualProxy = defaults.string(forKey: "manualProxy") ?? ""
    guard let fetched = await lobbyFetchUpdateData(urlString: lobbyUpdateAPIURL,
                                                   manualProxy: manualProxy,
                                                   autoProxy: autoProxy),
          (fetched.response as? HTTPURLResponse)?.statusCode == 200,
          let items = try? JSONDecoder().decode([ReleaseNoteItem].self, from: fetched.data) else {
        return nil
    }
    let latest = items.filter { !$0.isDraft && !$0.tag.isEmpty }
        .max { compareLobbyReleaseVersions($0.tag, $1.tag) == .orderedAscending }
    guard let latest else { return nil }
    return (latest, fetched.source)
}

struct LobbyUpdateAnnouncement: Identifiable {
    let id = UUID()
    let tag: String
    let date: String
    let notes: String
    let source: String
}

func stripLobbyArtifactTable(_ markdown: String) -> String {
    let lines = markdown.components(separatedBy: "\n")
    var result: [String] = []
    var i = 0
    while i < lines.count {
        let line = lines[i]
        if i + 1 < lines.count {
            let next = lines[i + 1]
            let headerCells = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let separator = next.trimmingCharacters(in: .whitespaces)
            let isSeparator = separator.contains("|") && separator.contains("-") &&
                separator.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0 == " " }
            if line.contains("|") && isSeparator {
                let header = headerCells.joined(separator: " ")
                let lower = header.lowercased()
                let artifact = (header.contains("平台") || lower.contains("platform")) &&
                    (header.contains("构建产物") || header.contains("产物") || lower.contains("artifact"))
                if artifact {
                    i += 2
                    while i < lines.count && lines[i].contains("|") && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        i += 1
                    }
                    continue
                }
            }
        }
        result.append(line)
        i += 1
    }
    return result.joined(separator: "\n")
}

func lobbyCheckStartupUpdate() async -> (release: ReleaseNoteItem, source: String)? {
    let config = loadLobbyUpdateConfig()
    if !config.autoCheck { return nil }
    let defaults = UserDefaults.standard
    let lastChecked = defaults.double(forKey: "updateLastCheck")
    let now = Date().timeIntervalSince1970
    if !shouldRunLobbyUpdateCheck(lastChecked: lastChecked, now: now, interval: config.interval) {
        return nil
    }
    guard let result = await lobbyCheckUpdate() else { return nil }
    defaults.set(now, forKey: "updateLastCheck")
    let ignored = defaults.string(forKey: "updateIgnoredVersion") ?? ""
    if result.release.tag == ignored { return nil }
    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    if !current.isEmpty && compareLobbyReleaseVersions(result.release.tag, current) != .orderedDescending {
        return nil
    }
    return result
}
