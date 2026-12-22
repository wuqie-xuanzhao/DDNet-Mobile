# DDNet Mobile

[中文](README.md)

DDNet Mobile is a mobile spectator client for DDraceNetwork. It does not implement gameplay; it focuses on server and friend browsing, spectating, demo playback, RCON administration, resources and settings.

The project ships **three native UIs** with one shared C++ core and C ABI: Material 3 on Android, HarmonyOS Design on HarmonyOS, and Apple HIG on iOS.

## Purpose

- Watch official DDNet servers from a phone without a desktop client.
- Keep the server protocol unchanged; official servers work as-is.
- No gameplay, editor, desktop menus or video rendering.
- The current default version is `0.4.1`, targeting Android, HarmonyOS and iOS together; all three share C ABI v6 while keeping native UI and platform distribution.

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

- **Shared C ABI**: `src/mobile/spectator/spectator_api.h` (v6) with ServerBrowser, Friends, SpectateSession, Settings, ResourceWorkshop and RconSession. Master fetching, community totals, player details, online friend matching, player search, address normalization, workshop catalog filtering/sorting and verified downloads, the local resource library and snapshot JSON are all produced in C++; the shells only decode and render.
- **Native shells**: rendering, navigation, input forwarding, platform lifecycle, platform storage / proxy and snapshot decoding only; no direct `master1` fetch or local friend matching.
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

- Portrait lobby with Servers, Friends, Demos, Admin and Settings (community filter lives on the server page), rendered with Material 3, HarmonyOS Design and Apple HIG respectively.
- Servers: master list, search, ping, community / online-only / population-only / population and latency sorting (population and latency by default), country / mode filters, favourites and recent sessions, manual `IP:Port` entry, online player search, address normalization and 15-second join timeout with retry.
- Friends: online player search, exact ID lookup in DDNet and DDStats, frameless 0.6 Tee avatars, pinned / online / offline grouping, duplicate names across servers, one-tap follow, copy ID and remove.
- Spectating: landscape rendering, drag/pinch camera, scoreboard and score HUD (rank and time) toggle, votes, entity layer, chat, native ESC menu, WakeLock for spectating and demos.
- Demos: auto-record switch and retention limit (20 by default), manual `.demo` import, control bar (pause, seek, speed, ±5 seconds, player view, close), Android export and system `.demo` file association.
- Settings: identity (player name / clan), appearance and language, display (render FPS cap, VSync, Vulkan/GLES backend, FPS, score HUD), other-player skin source (official / community / off / custom URL / DDStats), spectator visuals, audio and assets, storage cleanup and update proxy; Android additionally offers lobby debug mode (live FPS, p95 frame time and over-budget frames at the bottom of the lobby).
- Resources and Workshop: active texture preview, online Workshop catalog filtering/sorting, slots (game / DDNet entities / entity background / HUD / particles / emoticons / extras), validated PNG and SHA-256 downloads, local texture and WavPack sound pack import, restore defaults, in-session reload, master/ambient/effect/UI volume, and per-category storage cleanup for maps, skins, Workshop cache and auto-recordings.
- Landscape quick settings: FPS, mute, chat visibility, zen mode (menu stays available), hide HUD, VSync, crosshair and score HUD apply immediately.
- Updates: all three check GitHub Releases; system proxy auto-detection / disable and manual `host:port` are supported for update checks and changelog requests; Android supports mirrors, in-app APK download, SHA-256 verification and the system installer, while HarmonyOS/iOS open the release page (platform distribution constraints); update status is shown inline.

### Admin Console (RCON)

- Connection: a dedicated portrait RCON console on each platform. Addresses are normalized by the shared C ABI (`host[:port]`, `tw-0.6/0.7+udp://`, `ddnet://`, `udp://`; port defaults to 8303). Username is optional, password is required; official DDNet servers need an admin username such as `admin` / `mod` / `helper`, while community servers usually leave it empty. Connect and authentication happen in one step with connecting / joining / authenticating / authenticated / auth failed / timeout / disconnected states, plus cancel, disconnect and retry.
- Saved servers: alias, address, username and optional password. Passwords are stored in Android Keystore (AES-GCM), HarmonyOS Asset Store and iOS Keychain respectively. Saved-password entries support one-tap login; after an auth failure the password can be corrected manually; the password field is cleared after successful authentication and only persisted when the user chooses to save it.
- Online players: refreshed automatically every second after login, with manual refresh. Shows player ID, name, address, client and idle flag; in live landscape sessions, team data is merged by player ID and name from the same server snapshot. Selecting a player supports kick, ban (0 = permanent), mute, unmute and move to spectators with optional reason and duration.
- Command console: raw RCON commands plus quick hints and Chinese/English descriptions for `status`, `say`, `kick`, `ban`, `muteid`, `unmuteid`, `set_team`, `reload`, `map` and `restart`; typing a prefix filters the hints. The layout is IME-safe with the input and send button always reachable.
- Server output: logs auto-scroll and can be cleared (latest 500 lines on Android / iOS, 300 on HarmonyOS); Android supports optional show/hide of `status` output, error-line highlighting, split / players / log views and a two-pane landscape layout; HarmonyOS highlights error lines; iOS shows the log below the player list.
- Live view: "View live" opens landscape spectating and reuses the lobby's authenticated RCON connection from the admin overlay without re-entering the password. HarmonyOS passes the session through a main-process loopback token; the password is neither written to disk nor placed in a Want parameter.
- The admin console does not provide chat; use the in-game chat when needed.

## Roadmap

The roadmap tracks three-platform feature implementation only.

- [x] Information architecture: Servers, Friends, Demos, Admin and Settings. Community filters live under Servers, and tapping a server joins directly.
- [x] Three-platform baseline: six C ABI v6 function groups, five-tab native lobbies, unified default version `0.4.1` and semantic `versionCode` (with migration base and `DDNET_VERSION_CODE` override).
- [x] Servers: manual `IP:Port` entry, favourites and recent sessions, population and latency sorting by default, 15-second join timeout with retry or back to lobby.
- [x] Friends: online player search, exact ID lookup in DDNet and DDStats, frameless 0.6 Tee avatars, follow, pin / online / offline grouping, and copy ID.
- [x] Demos: auto-record and retention settings, `.demo` import, ±5-second controls and a player view selector on all three platforms; system `.demo` file association and export are Android-only (iOS/HarmonyOS use the in-app file picker).
- [x] Admin: portrait RCON on all three platforms with username + password one-step authentication, saved servers and OS secure-storage passwords, one-tap login, auto-refreshing players with kick/ban/mute/unmute/move-to-spectators, command hints with Chinese/English descriptions, auto-scrolling clearable logs, error highlighting, and "view live" reusing the lobby authentication.
- [x] Settings: three-platform grouped settings for identity, appearance and language, display and graphics backend, score HUD, skin source (official / community / off / custom URL / DDStats), spectator visuals, audio and assets, storage cleanup and update proxy; Android additionally offers lobby debug mode.
- [x] Resources and Workshop: three-platform active texture preview, Workshop catalog filtering/sorting, validated PNG downloads with SHA-256 verification, local texture and WavPack sound pack import, restore defaults, in-session reload and storage cleanup.
- [x] Landscape: canvas avoids system bars, cutouts and the bottom gesture bar; drag camera, pinch zoom, scrollable chat, quick settings panel (FPS / mute / chat / zen / hide HUD / VSync / crosshair / score HUD), WakeLock for spectating and demos.
- [x] Updates: all three check GitHub Releases and support system proxy and manual proxy address; Android downloads the whole APK in-app, verifies SHA-256 and opens the system installer, while HarmonyOS/iOS open the release page for the package.
- [x] Architecture cleanup: moved server list, community totals, player details, friend matching, online player search, address normalization, workshop catalog and local resource library into shared C ABI v6 and removed duplicated shell logic.
- [x] Skin download cache cap with LRU eviction: the engine download directory and all three lobby avatar caches hold 5000 2K textures (sized from the low-entropy cloud sample `data/mapres/bg_cloud1.png`: 2048×1024, 58,124 B, ~277 MiB total) and evict least recently used files.

See the mobile 0.4-series roadmap in `AGENTS.md` for the detailed TODO list, external APIs and reference implementations.

## Build

### Android (Windows)

```powershell
.\scripts\android\build_apk_ps.ps1 -Abi arm64-v8a
.\scripts\android\build_apk_ps.ps1 -Abi x86_64
```

The build script also runs `testDebugUnitTest`; failing lobby parsing or friend-matching tests stop APK production.

Release signing reads `DDNET_KEYSTORE`, `DDNET_KEYSTORE_PASSWORD` and `DDNET_KEY_ALIAS` from the environment.

### HarmonyOS (Windows)

Requires the DevEco Studio SDK, JDK 21 and the fetched `ddnet-libs` submodule. Point `DEVECO_SDK_HOME` at the `sdk` directory under your DevEco Studio installation and `JAVA_HOME` at JDK 21; the script looks for `tools/hvigor/bin/hvigorw.bat` under the parent of `DEVECO_SDK_HOME`. If your installation layout differs, set `HVIGORW` to `hvigorw.bat`.

```powershell
$env:DEVECO_SDK_HOME = '<DevEco Studio>/sdk'
$env:JAVA_HOME = '<JDK 21>'
# Only when hvigor is not under the standard DevEco Studio layout:
# $env:HVIGORW = '<hvigorw.bat>'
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
