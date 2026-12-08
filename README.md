# DDNet Mobile

[English](README_en.md)

DDNet Mobile 是面向 DDraceNetwork 的手机观战端。它不做对战，只负责浏览服务器、观战、回放与 RCON 管理。

项目目标是用**三端原生 UI** 提供一致的观战体验：Android 走 Material 3，HarmonyOS 走 HarmonyOS Design，iOS 走 Apple HIG；底层共用同一套 C++ 引擎与 C ABI。

## 项目目的

- 让手机用户无需桌面客户端即可观战官方 DDNet 服务器。
- 不改服务端协议，不要求服务器安装任何适配。
- 不做客户端对战、编辑器、桌面菜单与视频渲染导出。
- 1.0 发布 Android 与 HarmonyOS；iOS 在 C ABI 冻结后进入 1.1。

## 架构

### 分层

```text
┌──────────────────────────────────────────────┐
│ Android (Kotlin/Compose + Java/SDL)          │
│ HarmonyOS (ArkTS/ArkUI + NAPI)               │
│ iOS (SwiftUI + Objective-C++ + SDL)          │
└──────────────────────┬───────────────────────┘
                       │ 统一 C ABI (spectator_api.h)
┌──────────────────────▼───────────────────────┐
│ 移动观战层 src/mobile/spectator              │
│ HUD / 触控 / 回放 / RCON / 服务器 / 好友     │
└──────────────────────┬───────────────────────┘
                       │
┌──────────────────────▼───────────────────────┐
│ DDNet 引擎与游戏客户端（C++，上游）          │
└──────────────────────────────────────────────┘
```

- **统一 C ABI**：`src/mobile/spectator/spectator_api.h`，包含 ServerBrowser、Friends、SpectateSession、Settings、RconSession 五组接口。
- **三端原生壳**：只做渲染、导航、输入转发与平台生命周期，不重复实现业务逻辑。
- **移动端裁剪**：移动构建排除 `CMenus` 与地图编辑器，使用 `src/mobile/client_stubs/` 空桩。

### 平台

- **Android**：`LobbyActivity`（竖屏 Compose，主进程）+ `ClientActivity`（横屏 SDL，`:client_process`）。横屏菜单与设置挂载在游戏窗口内，聊天使用引擎输入框。
- **HarmonyOS**：`EntryAbility`（竖屏大厅）+ `GameAbility`（横屏游戏，`:game` 进程）；NAPI 只做薄转发，RCON 与 Ping 走统一 C ABI。
- **iOS（1.1）**：SwiftUI 大厅 + SDL 游戏视图；`src/ios/ios_main.mm`、`src/ios/ios_rcon.cpp` 与 `mobile/ios/lobby/EngineBridge.h` 负责桥接。

### 目录

```text
src/engine/             DDNet 引擎
src/game/               游戏客户端
src/mobile/spectator/   移动观战层与 C ABI
src/mobile/client_stubs/移动端菜单/编辑器空桩
src/android/            Android JNI 与存储
src/harmonyos/          HarmonyOS NAPI
src/ios/                iOS 桥接
mobile/android/         Kotlin/Compose 壳
mobile/harmonyos/       ArkTS/ArkUI 壳
mobile/ios/             SwiftUI 壳
scripts/                构建与验收脚本
```

## 功能

- 竖屏大厅：服务器、好友、回放、管理、设置五个入口（社区筛选并入服务器页）。
- 服务器：master 列表、搜索、Ping、社区/仅看有人/按 Ping 排序、收藏与最近观战。
- 观战：横屏渲染、单指拖动/双指缩放、计分板、投票、实体层、聊天、原生 ESC 菜单。
- 回放：自动录制目录、手动导入、控制条（暂停、进度、倍速、关闭）。
- RCON：`IP:Port` + 控制台密码，玩家列表、踢/封/禁言/移入观战、命令与日志、重连。
- 设置：分组进入身份、外观、语言、显示刷新率与渲染上限、垂直同步、皮肤、观战画面和自动录制。

## 路线图

以下勾选表示 Android 源码入口已接通。构建、兼容性与真机验收单列。

- [x] 信息架构：服务器、好友、回放、管理、设置五个入口；社区筛选并入服务器页；点击卡片直接观战。
- [x] 服务器：手动直连 `IP:Port`、收藏与最近观战、15 秒进服超时与「重试 / 返回大厅」。
- [ ] 好友：按名字/ID 全局搜索；无外框 Tee Hero（默认 `default` 兜底）；跟随进服、置顶、复制 ID；离线资料。
- [x] 回放：Android 自动录制与保留设置、`.demo` 导入及文件关联、±5 秒、玩家视角切换。
- [ ] 管理台：竖屏纯管理 +「查看实时画面」；待继续核对玩家皮肤和纯管理场景。
- [ ] 设置：M3 配色、全量语言、Vulkan/GLES、FPS、皮肤来源、观战画面、音量、存储清理。
- [ ] 资源：Android 已接入贴图与音效包导入、贴图 Workshop 的 WebP 预览和 PNG 校验下载。待补在线音效包和游戏内热重载。
- [ ] 横屏增强：SafeArea、拖动取景、聊天框滚动、快捷浮层（FPS/静音/聊天/禅模式）、WakeLock。
- [ ] 更新：Android 启动时检查 GitHub Releases，关于页通过官方源或配置的镜像下载整包，校验后交给系统安装。发行验收待完成。

详细 TODO、外部接口与参考实现见 `AGENTS.md`。

## 构建

### Android（Windows）

```powershell
.\scripts\android\build_apk_ps.ps1 -Abi arm64-v8a
.\scripts\android\build_apk_ps.ps1 -Abi x86_64
```

Release 签名通过 `DDNET_KEYSTORE`、`DDNET_KEYSTORE_PASSWORD`、`DDNET_KEY_ALIAS` 环境变量注入。

### HarmonyOS（Windows）

```powershell
$env:DEVECO_SDK_HOME='D:\DevEco Studio\sdk'
$env:JAVA_HOME='D:\DevEco Studio\jbr'
Set-Location 'mobile\harmonyos\lobby'
& 'D:\DevEco Studio\tools\hvigor\bin\hvigorw.bat' --mode module -p product=default -p module=entry@default assembleHap
```

### iOS（macOS，1.1）

```sh
scripts/ios/cmake_ios.sh <device|sim-arm64|sim-x86_64> <App> <bundle-id> <Debug|Release> <build-dir>
```

## 许可与致谢

本项目基于 DDNet，保留上游版权与 `license.txt`。

- 上游：<https://github.com/ddnet/ddnet>
- 子模块：`ddnet-libs` → [wuqie-xuanzhao/ddnet-mobile-libs](https://github.com/wuqie-xuanzhao/ddnet-mobile-libs)（独立公开镜像，非 fork；上游为 [ddnet/ddnet-libs](https://github.com/ddnet/ddnet-libs)）
