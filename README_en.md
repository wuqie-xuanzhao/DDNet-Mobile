# DDNet Mobile

[中文](README.md)

DDNet Mobile is a mobile spectator client for DDraceNetwork. It does not implement gameplay; it focuses on server browsing, spectating, demo playback and RCON administration.

The project ships **three native UIs** with one shared C++ core and C ABI: Material 3 on Android, HarmonyOS Design on HarmonyOS, and Apple HIG on iOS.

## Purpose

- Watch official DDNet servers from a phone without a desktop client.
- Keep the server protocol unchanged; official servers work as-is.
- No gameplay, editor, desktop menus or video rendering.
- 0.4 is the unified three-platform release target: Android, HarmonyOS and iOS share C ABI v6 while keeping native UI and platform distribution.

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

- **Shared C ABI**: `src/mobile/spectator/spectator_api.h` (v6) with ServerBrowser, Friends, SpectateSession, Settings and RconSession. Master fetching, community totals, player details, online friend matching, player search, address normalization, workshop catalog filtering/sorting and snapshot JSON are all produced in C++; the shells only decode and render.
- **Native shells**: rendering, navigation, input forwarding, platform lifecycle and snapshot decoding only; no direct `master1` fetch or local friend matching.
- **Mobile trimming**: menus and the map editor are excluded from mobile builds and replaced by `src/mobile/client_stubs/`.

### Platforms

- **Android**: `LobbyActivity` (portrait Compose, main process) + `ClientActivity` (landscape SDL, `:client_process`). The game window hosts the landscape menu, quick settings and chat.
- **HarmonyOS**: `EntryAbility` (portrait lobby) + `GameAbility` (landscape game, `:game` process); NAPI forwards RCON, Ping, server snapshots and friend snapshots to the shared C ABI.
- **iOS**: SwiftUI lobby + SDL game view; `src/ios/ios_main.mm`, `src/ios/ios_rcon.cpp` and `mobile/ios/lobby/EngineBridge.h` provide the bridge.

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
- Servers: master list, search, ping, community/online-only/ping sorting, favourites, recent sessions, online player search and address normalization.
- Spectating: landscape rendering, drag/pinch camera, scoreboard, votes, entity layer, chat, native ESC menu.
- Demos: auto-record folder, manual import, control bar (pause, seek, speed, close).
- RCON: `IP:Port` + console password, player list, kick/ban/mute/move-to-spectators, commands and log, reconnect; all three platforms save admin servers with passwords in Android Keystore, HarmonyOS Asset Store and iOS Keychain.
- Settings: grouped pages for identity, appearance, language, display refresh rate, render FPS cap, VSync, skins, spectator visuals and recording.
- Updates: all three check GitHub Releases; Android downloads and verifies the APK in-app and hands it to the system installer, while HarmonyOS/iOS open the release page (platform distribution constraints).

## Roadmap

Checked items have implementations aligned across all three shells. Builds, signing, compatibility and device acceptance have separate checks.

- [x] Information architecture: Servers, Friends, Demos, Admin and Settings. Community filters live under Servers, and tapping a server joins directly.
- [x] Servers: manual `IP:Port` entry, favourites and recent sessions, 15-second join timeout with retry or back to lobby.
- [x] Friends: online player search, exact ID lookup in DDNet and DDStats, frameless 0.6 Tee avatars, follow, pin, and copy ID.
- [x] Demos: auto-record and retention settings, `.demo` import, ±5-second controls and a player view selector on all three platforms; system `.demo` file association is Android-only (iOS/HarmonyOS use the in-app file picker).
- [x] Admin: portrait RCON, saved servers with OS secure-storage passwords, player actions and logs, and "view live" reusing the lobby authentication on all three platforms. Headless-only chat remains undecided because RCON has no chat history.
- [x] Settings: M3 colors, full language list, Vulkan/GLES, FPS, skin source, spectator visuals, volume, storage cleanup.
- [x] Assets: Android previews the active texture, filters DDNet entity textures, checks Workshop PNG downloads, imports local textures and sound packs, and reloads resources in-session; HarmonyOS/iOS support workshop catalog filtering/sorting and local resource import.
- [x] Landscape: drag camera, pinch zoom, scrollable chat, quick panel (FPS/mute/chat/zen), WakeLock for spectating and demos.
- [ ] Full landscape SafeArea: final device checks for cutouts and the bottom gesture bar.
- [x] Updates: all three check GitHub Releases; Android downloads the whole APK in-app, verifies SHA-256 and opens the system installer, while HarmonyOS/iOS open the release page for the package.
- [ ] 0.4 release acceptance: signed Android APK, unsigned HarmonyOS/iOS packages for user-side signing, real-device upgrade install and key-path checks.
- [x] Architecture cleanup: moved server list, community totals, player details, friend matching, online player search, address normalization and workshop catalog query into shared C ABI v6 and removed duplicated shell logic.

See the "Mobile 0.4 roadmap" section in `AGENTS.md` for the detailed TODO list, external APIs and reference implementations.

## Build

### Android (Windows)

```powershell
.\scripts\android\build_apk_ps.ps1 -Abi arm64-v8a
.\scripts\android\build_apk_ps.ps1 -Abi x86_64
```

The build script also runs `testDebugUnitTest`; failing lobby parsing or friend-matching tests stop APK production.

Release signing reads `DDNET_KEYSTORE`, `DDNET_KEYSTORE_PASSWORD` and `DDNET_KEY_ALIAS` from the environment.

### HarmonyOS (Windows)

```powershell
$env:DEVECO_SDK_HOME='D:\DevEco Studio\sdk'
$env:JAVA_HOME='D:\DevEco Studio\jbr'
.\scripts\harmony\build_hap_ps.ps1 -BuildMode debug
```

No project signing is configured by default: Release builds an unsigned `build-harmony/DDNet-mobile-harmony-unsigned.hap` that must be signed with a Huawei developer certificate and profile for sideloading. When `HARMONY_STORE_FILE`, `HARMONY_STORE_PASSWORD`, `HARMONY_KEY_ALIAS`, `HARMONY_CERT_FILE` and `HARMONY_PROFILE_FILE` are provided, the build produces `build-harmony/DDNet-mobile-harmony.hap` (signed, installable only on devices listed in the profile).

### iOS (macOS)

```sh
scripts/ios/cmake_ios.sh <device|sim-arm64|sim-x86_64> <App> <bundle-id> <Debug|Release> <build-dir>
```

Without signing configuration the app is unsigned; when iOS signing secrets are absent, the Release workflow publishes `DDNet-mobile-ios-unsigned.ipa`, which must be re-signed with an Apple certificate and provisioning profile for sideloading.

## License

Based on DDNet. Upstream copyright and `license.txt` are preserved.

- Upstream: <https://github.com/ddnet/ddnet>
- Submodule: `ddnet-libs` → [wuqie-xuanzhao/ddnet-mobile-libs](https://github.com/wuqie-xuanzhao/ddnet-mobile-libs) (independent public mirror, not a fork; upstream is [ddnet/ddnet-libs](https://github.com/ddnet/ddnet-libs))
