import SwiftUI
import UIKit

// 主题强调色：0 为系统蓝，1-8 与 Android / HarmonyOS 共用同一组莫奈 / 莫兰迪色值。
struct LobbyAccentPreset: Identifiable {
    let id: Int
    let name: String
    let hex: UInt?

    var color: Color {
        guard let hex else { return Color(uiColor: .systemBlue) }
        return Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1
        )
    }
}

enum LobbyTheme {
    static let presets: [LobbyAccentPreset] = [
        LobbyAccentPreset(id: 0, name: "系统蓝", hex: nil),
        LobbyAccentPreset(id: 1, name: "莫奈蓝", hex: 0x5B7FA6),
        LobbyAccentPreset(id: 2, name: "莫奈绿", hex: 0x6A8F6B),
        LobbyAccentPreset(id: 3, name: "莫兰迪橙", hex: 0xB07A5A),
        LobbyAccentPreset(id: 4, name: "莫兰迪紫", hex: 0x8B7A9B),
        LobbyAccentPreset(id: 5, name: "莫奈粉", hex: 0xC98C99),
        LobbyAccentPreset(id: 6, name: "莫奈青", hex: 0x5A9A96),
        LobbyAccentPreset(id: 7, name: "莫兰迪琥珀", hex: 0xB08E5C),
        LobbyAccentPreset(id: 8, name: "莫兰迪红", hex: 0xA65F5A),
    ]

    static func color(at index: Int) -> Color {
        let preset = presets.first { $0.id == index } ?? presets[0]
        return preset.color
    }
}

private struct LobbyAccentEnvironmentKey: EnvironmentKey {
    static let defaultValue = LobbyTheme.color(at: 0)
}

extension EnvironmentValues {
    var lobbyAccent: Color {
        get { self[LobbyAccentEnvironmentKey.self] }
        set { self[LobbyAccentEnvironmentKey.self] = newValue }
    }
}
