import SwiftUI

extension LobbyWorkshop {
    func reloadAction(for folder: String) -> Int32 {
        switch folder {
        case "game": return 9
        case "entities": return 10
        case "entity_bg": return 16
        case "hud": return 11
        case "particles": return 12
        case "emoticons": return 13
        case "extras": return 14
        default: return 0
        }
    }

    func requestLiveReload(action: Int32) {
        guard liveSession, action > 0 else { return }
        let request = DDNetIosRequestResourceReload(action)
        guard request != 0 else {
            errorText = "引擎未能排队应用资源"
            return
        }
        Task { @MainActor in
            var status: Int32 = 0
            for _ in 0..<200 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                status = DDNetIosResourceReloadResult(request)
                if status != 0 { break }
            }
            if status == 0 {
                _ = DDNetIosCancelResourceReload(request)
                status = -1
            }
            if status != 1 {
                errorText = "引擎未能应用资源（\(status)）"
            }
        }
    }

    func requestLiveReload() {
        requestLiveReload(action: reloadAction(for: currentFolder))
    }

    func applySoundStatus(_ status: Int32) {
        var active: Int32 = 0
        if DDNetLobbySoundPackActive(&active) == 0 {
            soundActive = active != 0
        }
        soundError = status == 0 ? "" : "操作失败（\(status)）"
        if status == 0 && liveSession {
            requestLiveReload(action: 15)
        }
    }

    func handleSoundImport(_ result: Result<URL, Error>) {
        guard case let .success(url) = result else {
            soundError = "无法打开所选文件"
            return
        }
        guard url.startAccessingSecurityScopedResource() else {
            soundError = "无法读取所选文件"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("sound-pack-import.zip")
        try? FileManager.default.removeItem(at: staged)
        do {
            try FileManager.default.copyItem(at: url, to: staged)
            applySoundStatus(DDNetLobbySoundPackImport(staged.path))
        } catch {
            soundError = "无法导入音效包"
        }
    }
}
