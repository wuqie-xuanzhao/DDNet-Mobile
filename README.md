# DDNet Mobile

[English](README_en.md)

DDNet Mobile 是面向 DDraceNetwork 的手机观战端。它不做对战，只负责服务器与好友浏览、观战、回放、RCON 管理、资源与设置。

项目目标是用**三端原生 UI** 提供一致的观战体验：Android 走 Material 3，HarmonyOS 走 HarmonyOS Design，iOS 走 Apple HIG；底层共用同一套 C++ 引擎与 C ABI。

## 项目目的

- 让手机用户无需桌面客户端即可观战官方 DDNet 服务器。
- 不改服务端协议，不要求服务器安装任何适配。
- 不做客户端对战、编辑器、桌面菜单与视频渲染导出。
- 当前默认版本 `0.4.2`，面向 Android、HarmonyOS 与 iOS 统一发布；三端共享 C ABI v6，各自保留原生 UI 与平台分发方式。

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

- **统一 C ABI**：`src/mobile/spectator/spectator_api.h`（v6）包含 ServerBrowser、Friends、SpectateSession、Settings、ResourceWorkshop、RconSession 六组接口。主服务器拉取、社区汇总、玩家明细、在线好友匹配、在线玩家搜索、地址归一化、工坊目录筛选排序与校验下载、本地资源库与快照 JSON 全部在 C++ 完成，三端只做传输解码和展示。
- **三端原生壳**：只做渲染、导航、输入转发、平台生命周期、平台存储 / 代理与快照解码；不再直连 `master1` 或自行匹配好友。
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

- 竖屏大厅：服务器、好友、回放、管理、设置五个入口（社区筛选并入服务器页），分别使用 Material 3、HarmonyOS Design 与 Apple HIG。
- 服务器：master 列表、搜索、Ping、社区 / 仅看有人 / 仅按人数 / 按人数与延迟排序（默认人数与延迟）、地区 / 模式筛选、收藏与最近观战、手动直连 `IP:Port`、在线玩家搜索、地址归一化与 15 秒进服超时重试。
- 好友：在线玩家搜索、官方与 DDStats 精确 ID 离线资料、无框 0.6 Tee 头像、置顶 / 在线 / 离线分组、同名多服逐条显示、一键跟随、复制 ID 与移除。
- 观战：横屏渲染、单指拖动/双指缩放、计分板与分数 HUD（排名与用时）显隐、投票、实体层、聊天、原生 ESC 菜单、观战与回放常亮。
- 回放：自动录制开关与保留上限（默认 20 个）、手动导入 `.demo`、控制条（暂停、进度、倍速、±5 秒、玩家视角、关闭）、Android 导出与系统级 `.demo` 文件关联。
- 设置：身份（玩家名/战队）、外观与语言、显示（渲染帧率上限、垂直同步、图形后端 Vulkan/GLES、FPS、分数 HUD）、他人皮肤来源（官方 / 社区 / 不下载 / 自定义 URL / DDStats）、观战画面、音效与资源、存储清理及更新代理；Android 另提供大厅调试模式（底部显示实时 FPS、P95 帧耗时与超预算帧）。
- 资源与工坊：当前贴图预览、在线工坊目录筛选排序、槽位（游戏 / DDNet 实体层 / 实体层背景 / HUD / 粒子 / 表情 / 其他）、PNG 校验与 SHA-256 下载、本地贴图与 WavPack 音效包导入、恢复默认、会话内重载、主/环境/音效/UI 音量，以及按地图 / 皮肤 / 工坊缓存 / 自动录制清理占用。
- 横屏快捷设置：FPS、静音、聊天显隐、禅模式（保留菜单入口）、隐藏 HUD、垂直同步、准星与分数 HUD 即时切换。
- 更新：三端均检查 GitHub Releases；支持系统代理自动识别 / 关闭与手动 `host:port`，用于更新检查与更新日志请求；Android 支持镜像、应用内下载 APK、SHA-256 校验并交给系统安装，HarmonyOS/iOS 跳转发布页（系统分发限制）；更新状态内联显示。

### 管理台（RCON）

- 连接：三端独立竖屏 RCON 管理台，地址由统一 C ABI 归一化（裸 `host[:port]`、`tw-0.6/0.7+udp://`、`ddnet://`、`udp://`，省略端口补 8303）。用户名可空、密码必填；官方 DDNet 服务器需填写 `admin` / `mod` / `helper` 等管理员用户名，社区服务器通常用户名留空。连接与鉴权一步完成，显示连接中 / 加入中 / 鉴权中 / 已登录 / 鉴权失败 / 超时 / 已断开等状态，支持取消、断开与重试。
- 常用服务器：保存别名、地址、用户名和可选密码；密码分别写入 Android Keystore（AES-GCM）、HarmonyOS Asset Store 与 iOS Keychain。已保存密码的服务器可一键登录；鉴权失败后可手工更正密码；鉴权成功后自动清空密码输入，只有选择保存时才落盘。
- 在线玩家：登录后按秒自动刷新玩家列表，也可手动刷新；展示玩家 ID、名字、地址、客户端与挂机标记，横屏会话内按玩家 ID 和名字补充同服队伍信息。点击玩家可执行踢出、封禁（0 为永久）、禁言、解除禁言和移入观战，可填写原因与时长。
- 命令控制台：支持原始 RCON 命令，内置 `status`、`say`、`kick`、`ban`、`muteid`、`unmuteid`、`set_team`、`reload`、`map`、`restart` 快捷提示与中英文说明，可输入前缀筛选命令；控制台适配输入法，输入框与按钮固定可见。
- 服务器输出：日志自动滚动并可清空（Android / iOS 保留最近 500 行，HarmonyOS 300 行）；Android 支持按需显示或隐藏 `status` 输出、错误行高亮、分屏 / 玩家 / 日志视图和横屏双栏，HarmonyOS 高亮错误行，iOS 在玩家列表下方展示日志。
- 实时画面：从管理台执行「查看实时画面」进入横屏观战，管理浮层复用大厅已鉴权的 RCON 连接，不需要重复输入密码；HarmonyOS 通过主进程本机回环 token 传递会话，密码不落盘、不放进 Want 参数。
- 管理台不提供聊天；需要聊天时进入游戏内使用引擎聊天框。

## 路线图

以下仅记录三端功能实现状态。

- [x] 信息架构：服务器、好友、回放、管理、设置五个入口；社区筛选并入服务器页；点击卡片直接观战。
- [x] 三端基线：C ABI v6 六组接口、五页原生大厅、统一默认版本 `0.4.2` 与语义化 `versionCode`（含迁移基数与 `DDNET_VERSION_CODE` 覆盖）。
- [x] 服务器：手动直连 `IP:Port`、收藏与最近观战、默认按人数与延迟排序、15 秒进服超时与「重试 / 返回大厅」。
- [x] 好友：在线玩家搜索、官方与 DDStats 离线精确 ID 查询、无框 0.6 Tee 头像、一键跟随、置顶 / 在线 / 离线分组及复制 ID。
- [x] 回放：三端自动录制与保留设置、`.demo` 导入、±5 秒、玩家视角切换；系统级 `.demo` 文件关联与导出仅 Android（iOS/HarmonyOS 使用应用内文件选择导入）。
- [x] 管理台：三端竖屏 RCON，用户名 + 密码一步连接鉴权、常用服务器与系统安全存储密码、一键登录、玩家自动刷新与踢/封/禁言/解除禁言/移入观战、命令提示与中英文说明、日志自动滚动与清空、错误行高亮、「查看实时画面」复用大厅鉴权连接。
- [x] 设置：三端分组设置，覆盖身份、外观与语言、显示与图形后端、分数 HUD、皮肤来源（官方 / 社区 / 不下载 / 自定义 URL / DDStats）、观战画面、音效与资源、存储清理与更新代理；Android 另提供大厅调试模式。
- [x] 资源与工坊：三端支持当前贴图预览、工坊目录筛选排序、PNG 校验下载与 SHA-256 校验、本地贴图与 WavPack 音效包导入、恢复默认、会话内重载及存储清理。
- [x] 横屏增强：横屏画布避让系统栏、挖孔与底部手势条，单指拖动、双指缩放、聊天框滚动、快捷设置浮层（FPS / 静音 / 聊天 / 禅模式 / 隐藏 HUD / 垂直同步 / 准星 / 分数 HUD）、观战与回放常亮。
- [x] 更新：三端均检查 GitHub Releases，支持系统代理与手动代理地址；Android 应用内下载整包、SHA-256 校验并交给系统安装，HarmonyOS/iOS 打开发布页获取安装包。
- [x] 架构收尾：服务器列表、社区汇总、玩家明细、好友匹配、在线玩家搜索、地址归一化、工坊目录与本地资源库迁入统一 C ABI v6，删除三端重复业务代码。
- [x] 皮肤下载缓存上限与 LRU 淘汰：引擎下载目录与三端大厅头像缓存均为 5000 张 2K 贴图容量（按低细节云层样板 `data/mapres/bg_cloud1.png` 2048×1024、58,124 B 计，约 277 MiB），按最近使用时间淘汰。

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

需要 DevEco Studio SDK、JDK 21 与已拉取的 `ddnet-libs` 子模块。将 `DEVECO_SDK_HOME` 指向 DevEco Studio 安装目录下的 `sdk`，`JAVA_HOME` 指向 JDK 21；脚本会从 `DEVECO_SDK_HOME` 的上一级目录查找 `tools/hvigor/bin/hvigorw.bat`。如果安装布局不同，再设置 `HVIGORW` 指向 `hvigorw.bat`。

```powershell
$env:DEVECO_SDK_HOME = '<DevEco Studio>/sdk'
$env:JAVA_HOME = '<JDK 21>'
# 仅在 hvigor 不在 DevEco Studio 标准安装布局时需要：
# $env:HVIGORW = '<hvigorw.bat>'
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
