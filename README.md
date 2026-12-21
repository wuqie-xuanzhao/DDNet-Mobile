# DDNet Mobile

[English](README_en.md)

DDNet Mobile 是面向 DDraceNetwork 的手机观战端。它不做对战，只负责浏览服务器、观战、回放与 RCON 管理。

项目目标是用**三端原生 UI** 提供一致的观战体验：Android 走 Material 3，HarmonyOS 走 HarmonyOS Design，iOS 走 Apple HIG；底层共用同一套 C++ 引擎与 C ABI。

## 项目目的

- 让手机用户无需桌面客户端即可观战官方 DDNet 服务器。
- 不改服务端协议，不要求服务器安装任何适配。
- 不做客户端对战、编辑器、桌面菜单与视频渲染导出。
- 0.4 为三端统一正式版目标：Android、HarmonyOS 与 iOS 共享 C ABI v6，各自保留原生 UI 与平台分发方式。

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

- **统一 C ABI**：`src/mobile/spectator/spectator_api.h`（v6）包含 ServerBrowser、Friends、SpectateSession、Settings、RconSession 五组接口。主服务器拉取、社区汇总、玩家明细、在线好友匹配、在线玩家搜索、地址归一化、工坊目录筛选排序与快照 JSON 全部在 C++ 完成，三端只做传输解码和展示。
- **三端原生壳**：只做渲染、导航、输入转发、平台生命周期与快照解码；不再直连 `master1` 或自行匹配好友。
- **移动端裁剪**：移动构建排除 `CMenus` 与地图编辑器，使用 `src/mobile/client_stubs/` 空桩。

### 平台

- **Android**：`LobbyActivity`（竖屏 Compose，主进程）+ `ClientActivity`（横屏 SDL，`:client_process`）。横屏菜单与设置挂载在游戏窗口内，聊天使用引擎输入框。
- **HarmonyOS**：`EntryAbility`（竖屏大厅）+ `GameAbility`（横屏游戏，`:game` 进程）；NAPI 转发会话、Ping、RCON、Demo、菜单、游戏状态、服务器快照与好友快照。
- **iOS**：SwiftUI 大厅 + SDL 游戏视图；`src/ios/ios_main.mm`、`src/ios/ios_rcon.cpp` 与 `mobile/ios/lobby/EngineBridge.h` 负责桥接。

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
- 服务器：master 列表、搜索、Ping、社区/仅看有人/按 Ping 排序、收藏与最近观战、在线玩家搜索与地址归一化。
- 观战：横屏渲染、单指拖动/双指缩放、计分板、投票、实体层、聊天、原生 ESC 菜单。
- 回放：自动录制目录、手动导入、控制条（暂停、进度、倍速、关闭）。
- RCON：`IP:Port` + 控制台密码，玩家列表、踢/封/禁言/移入观战、命令与日志、重连；三端均可保存常用管理服务器，密码分别写入 Android Keystore、HarmonyOS Asset Store 与 iOS Keychain。
- 设置：分组进入身份、外观、语言、显示刷新率与渲染上限、垂直同步、皮肤、观战画面和自动录制。
- 更新：三端均检查 GitHub Releases；Android 应用内下载 APK、SHA-256 校验并交给系统安装，HarmonyOS/iOS 跳转发布页（系统分发限制）。

## 路线图

以下勾选表示三端源码入口已对齐；构建、签名、兼容性与真机验收单列。

- [x] 信息架构：服务器、好友、回放、管理、设置五个入口；社区筛选并入服务器页；点击卡片直接观战。
- [x] 服务器：手动直连 `IP:Port`、收藏与最近观战、15 秒进服超时与「重试 / 返回大厅」。
- [x] 好友：在线玩家搜索、官方与 DDStats 离线精确 ID 查询、无框 0.6 Tee 头像、一键跟随、置顶及复制 ID。
- [x] 回放：三端自动录制与保留设置、`.demo` 导入、±5 秒、玩家视角切换；系统级 `.demo` 文件关联仅 Android（iOS/HarmonyOS 使用应用内文件选择导入）。
- [x] 管理台：三端竖屏 RCON、常用服务器保存与系统安全存储密码、玩家操作与日志、「查看实时画面」复用大厅鉴权连接。纯管理态聊天仍待定（RCON 不提供聊天历史）。
- [x] 设置：M3 配色、全量语言、Vulkan/GLES、FPS、皮肤来源、观战画面、音量、存储清理。
- [x] 资源：Android 支持当前贴图预览、DDNet 实体层筛选、工坊 PNG 校验下载、本地贴图与音效包导入，以及横屏会话内重载；HarmonyOS/iOS 支持工坊目录筛选排序与本地资源导入。
- [x] 横屏增强：单指拖动、双指缩放、聊天框滚动、快捷浮层（FPS/静音/聊天/禅模式）、观战与回放常亮。
- [ ] 全横屏 SafeArea：挖孔与底部手势条的最终真机验收。
- [x] 更新：三端均检查 GitHub Releases；Android 应用内下载整包、SHA-256 校验并交给系统安装，HarmonyOS/iOS 打开发布页获取安装包。
- [ ] 0.4 正式发布验收：Android 签名 APK、HarmonyOS/iOS 未签名包（用户自行签名）、真机覆盖安装与三端关键路径验收。
- [x] 架构收尾：服务器列表、社区汇总、玩家明细、好友匹配、在线玩家搜索、地址归一化与工坊目录查询迁入统一 C ABI v6，删除三端重复业务代码。

详细 TODO、外部接口与参考实现见 `AGENTS.md`。

## 构建

### Android（Windows）

```powershell
.\scripts\android\build_apk_ps.ps1 -Abi arm64-v8a
.\scripts\android\build_apk_ps.ps1 -Abi x86_64
```

构建脚本会同时运行 `testDebugUnitTest`；快照解码单测失败会直接中止 APK 产出。C++ 侧由 `testrunner` 覆盖列表解析、社区汇总、快照 JSON 与好友匹配。

Release 签名通过 `DDNET_KEYSTORE`、`DDNET_KEYSTORE_PASSWORD`、`DDNET_KEY_ALIAS` 环境变量注入。

### HarmonyOS（Windows）

```powershell
$env:DEVECO_SDK_HOME='D:\DevEco Studio\sdk'
$env:JAVA_HOME='D:\DevEco Studio\jbr'
.\scripts\harmony\build_hap_ps.ps1 -BuildMode debug
```

默认不配置项目签名，Release 构建未签名 `build-harmony/DDNet-mobile-harmony-unsigned.hap`，第三方侧载需自行用华为开发者证书与 profile 签名后安装；配置 `HARMONY_STORE_FILE`、`HARMONY_STORE_PASSWORD`、`HARMONY_KEY_ALIAS`、`HARMONY_CERT_FILE`、`HARMONY_PROFILE_FILE` 时产出已签名 `build-harmony/DDNet-mobile-harmony.hap`（仅 Profile 设备列表内设备可装）。

### iOS（macOS）

```sh
scripts/ios/cmake_ios.sh <device|sim-arm64|sim-x86_64> <App> <bundle-id> <Debug|Release> <build-dir>
```

未提供签名配置时产出未签名 App；Release workflow 未配置 iOS 签名 secrets 时发布 `DDNet-mobile-ios-unsigned.ipa`，第三方侧载需自行用 Apple 证书与 provisioning profile 重签。

## 许可与致谢

本项目基于 DDNet，保留上游版权与 `license.txt`。

- 上游：<https://github.com/ddnet/ddnet>
- 子模块：`ddnet-libs` → [wuqie-xuanzhao/ddnet-mobile-libs](https://github.com/wuqie-xuanzhao/ddnet-mobile-libs)（独立公开镜像，非 fork；上游为 [ddnet/ddnet-libs](https://github.com/ddnet/ddnet-libs)）
