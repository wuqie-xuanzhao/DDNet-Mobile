# DDNet Mobile

[中文](README.md)

DDNet Mobile is a mobile spectator client for DDraceNetwork. It does not implement gameplay; it focuses on server browsing, spectating, demo playback and RCON administration.

The project ships **three native UIs** with one shared C++ core and C ABI: Material 3 on Android, HarmonyOS Design on HarmonyOS, and Apple HIG on iOS.

## Purpose

- Watch official DDNet servers from a phone without a desktop client.
- Keep the server protocol unchanged; official servers work as-is.
- No gameplay, editor, desktop menus or video rendering.
- 1.0 targets Android and HarmonyOS; iOS follows in 1.1 after the C ABI is frozen.

## Architecture

### Layers

```text
┌──────────────────────────────────────────────┐
│ Android (Kotlin/Compose + Java/SDL)          │
│ HarmonyOS (ArkTS/ArkUI + NAPI)               │
│ iOS (SwiftUI + Objective-C++ + SDL)          │
└──────────────────────┬───────────────────────┘
                       │ shared C ABI (spectator_api.h)
┌──────────────────────▼───────────────────────┐
│ Mobile spectator layer src/mobile/spectator  │
│ HUD / input / demos / RCON / servers / friends│
└──────────────────────┬───────────────────────┘
                       │
┌──────────────────────▼───────────────────────┐
│ DDNet engine and game client (C++, upstream) │
└──────────────────────────────────────────────┘
```

- **Shared C ABI**: `src/mobile/spectator/spectator_api.h` with ServerBrowser, Friends, SpectateSession, Settings and RconSession.
- **Native shells**: rendering, navigation, input forwarding and platform lifecycle only.
- **Mobile trimming**: menus and the map editor are excluded from mobile builds and replaced by `src/mobile/client_stubs/`.

### Platforms

- **Android**: `LobbyActivity` (portrait Compose, main process) + `ClientActivity` (landscape SDL, `:client_process`). The game window hosts the landscape menu, quick settings and chat.
- **HarmonyOS**: `EntryAbility` (portrait lobby) + `GameAbility` (landscape game, `:game` process); NAPI forwards RCON and Ping to the shared C ABI.
- **iOS (1.1)**: SwiftUI lobby + SDL game view; `src/ios/ios_main.mm`, `src/ios/ios_rcon.cpp` and `mobile/ios/lobby/EngineBridge.h` provide the bridge.

### Layout

```text
src/engine/             DDNet engine
src/game/               game client
src/mobile/spectator/   mobile spectator layer and C ABI
src/mobile/client_stubs/mobile menu/editor stubs
src/android/            Android JNI and storage
src/harmonyos/          HarmonyOS NAPI
src/ios/                iOS bridge
mobile/android/         Kotlin/Compose shell
mobile/harmonyos/       ArkTS/ArkUI shell
mobile/ios/             SwiftUI shell
scripts/                build and acceptance scripts
```

## Features

- Portrait lobby with Servers, Friends, Demos, Admin and Settings (community filter lives on the server page).
- Servers: master list, search, ping, community/online-only/ping sorting, favourites and recent sessions.
- Spectating: landscape rendering, drag/pinch camera, scoreboard, votes, entity layer, chat, native ESC menu.
- Demos: auto-record folder, manual import, control bar (pause, seek, speed, close).
- RCON: `IP:Port` + console password, player list, kick/ban/mute/move-to-spectators, commands and log, reconnect.
- Settings: grouped pages for identity, appearance, language, display refresh rate, render FPS cap, VSync, skins, spectator visuals and recording.

## Roadmap

Checked items have Android implementation paths. Builds, compatibility and device acceptance have separate checks.

- [x] Information architecture: Servers, Friends, Demos, Admin and Settings. Community filters live under Servers, and tapping a server joins directly.
- [x] Servers: manual `IP:Port` entry, favourites and recent sessions, 15-second join timeout with retry or back to lobby.
- [x] Friends: online player search, exact ID lookup in DDNet and DDStats, frameless 0.6 Tee avatars, follow, pin, and copy ID.
- [x] Demos: Android auto-record and retention settings, `.demo` import and file association, ±5-second controls and a player view selector.
- [ ] Admin: portrait headless admin + "view live"; player skins and chat console reuse.
- [ ] Settings: M3 colors, full language list, Vulkan/GLES, FPS, skin source, spectator visuals, volume, storage cleanup.
- [x] Assets: Android previews the active texture, filters DDNet entity textures, checks Workshop PNG downloads, imports local textures and sound packs, and reloads resources in-session.
- [ ] Landscape: SafeArea, drag camera, scrollable chat, quick panel (FPS/mute/chat/zen), WakeLock.
- [ ] Updates: Android checks GitHub Releases at startup. About can download the whole APK from GitHub or a configured mirror, verify it and open the system installer. Release acceptance remains open.

See the "Mobile 1.0 roadmap" section in `AGENTS.md` for the detailed TODO list, external APIs and reference implementations.

## Build

### Android (Windows)

```powershell
.\scripts\android\build_apk_ps.ps1 -Abi arm64-v8a
.\scripts\android\build_apk_ps.ps1 -Abi x86_64
```

Release signing reads `DDNET_KEYSTORE`, `DDNET_KEYSTORE_PASSWORD` and `DDNET_KEY_ALIAS` from the environment.

### HarmonyOS (Windows)

```powershell
$env:DEVECO_SDK_HOME='D:\DevEco Studio\sdk'
$env:JAVA_HOME='D:\DevEco Studio\jbr'
Set-Location 'mobile\harmonyos\lobby'
& 'D:\DevEco Studio\tools\hvigor\bin\hvigorw.bat' --mode module -p product=default -p module=entry@default assembleHap
```

### iOS (macOS, 1.1)

```sh
scripts/ios/cmake_ios.sh <device|sim-arm64|sim-x86_64> <App> <bundle-id> <Debug|Release> <build-dir>
```

## License

Based on DDNet. Upstream copyright and `license.txt` are preserved.

- Upstream: <https://github.com/ddnet/ddnet>
- Submodule: `ddnet-libs` → [wuqie-xuanzhao/ddnet-mobile-libs](https://github.com/wuqie-xuanzhao/ddnet-mobile-libs) (independent public mirror, not a fork; upstream is [ddnet/ddnet-libs](https://github.com/ddnet/ddnet-libs))
