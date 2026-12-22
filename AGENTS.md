# DDNet-Mobile — Agent 工作说明

## 项目定位

- DDNet 手机观战端：竖屏大厅 + 横屏观战；当前默认版本 0.4.2，0.4 系列三端统一正式版目标覆盖 Android、HarmonyOS NEXT 与 iOS，三端共享 C++ 移动观战层与 C ABI v6，各自保留原生 UI 与平台分发方式。
- 只改客户端，不改服务端协议；不打包、不启动服务端与编辑器，不引入 FFmpeg。
- 官方 DDNet 服务器必须可直接连接；不要求服务端安装任何适配。
- 三端大厅均提供服务器、好友、回放、管理和设置。社区筛选位于服务器页。观战菜单提供继续、服务器信息、RCON、设置和退出；聊天使用引擎输入框。

## 当前架构（以代码为准）

- 引擎层：`src/engine/client/client.cpp` 读取平台会话参数并连接/回放；移动端禁止唤起 `CMenus` 与 `CEditor`，断线或退出直接回大厅。
- 移动观战层：`src/mobile/spectator/`。`CQmMobileSpectator` 负责触控、返回栈、计分板、投票条；`mobile_menu.h` 定义原生菜单动作队列；`rcon_session.*` 是 RCON 客户端（连接 + 鉴权、状态机、玩家操作、`status` 解析、日志缓冲）；HUD `MENU` 只投递原生动作。
- 桥接层：`src/mobile/spectator/spectator_api.h` 提供 C ABI v6。服务器列表、社区汇总、玩家明细和好友在线匹配统一由 C++ 拉取、解析并生成快照 JSON，筛选、排序与分组等功能逻辑在 C++ 层（`lobby_view`）；Android、HarmonyOS、iOS 只做传输解码与展示，不写筛选、排序、好友匹配、游戏配置解析或 RCON 业务。官方好友精确查询、异步 Ping、设置、观战会话、资源工坊、RCON 与 `revision` 消费同样收敛至同一 ABI（决策见 `docs/ABI-演进规则与iOS冻结前字段清单.md` 第 3 节）。
- Android 壳：`LobbyActivity`（竖屏 Compose，主进程）+ `ClientActivity`（横屏 SDL，`:client_process`）。原生菜单挂载到游戏窗口，`LiveAdminProvider` 让从管理台打开的横屏会话复用大厅中的 RCON 鉴权连接。
- HarmonyOS 壳：`EntryAbility` 大厅 + `GameAbility`（`:game`，`landscape`）。`src/harmonyos/session.*` 与 `rcon_api.h` 的 NAPI 覆盖 `prepareSession`、Ping、RCON、Demo、菜单动作、游戏状态、服务器快照与好友快照；ArkTS 不再直连 `master1`。
- iOS 壳：单进程 SwiftUI 覆盖 SDL，`src/ios/ios_main.h` 回调；`src/ios/ios_rcon.cpp` 与 `EngineBridge.h` 暴露服务器 / 好友快照、在线玩家搜索、资源目录查询与 RCON。0.4 与 Android/HarmonyOS 一并纳入发布与验收。

### RCON 当前行为（三端一致）

- 连接：C ABI 接收 `address + timeout + username + password`，会话线程在 Ready 后自动鉴权，不再有单独登录步骤；状态覆盖 connecting / joining / ready / authenticating / authenticated / disconnected / auth_failed / failed / timeout。地址由 C ABI 归一化，端口缺省 8303。
- 鉴权：用户名可空但官方服务器必须填 `admin` / `mod` / `helper` 等；密码必填。鉴权成功后清空壳层密码输入；只有用户勾选保存时才写入安全存储；鉴权失败保留输入便于更正。
- 常用服务器：保存别名、地址、用户名和可选密文密码（Android Keystore AES-GCM / HarmonyOS Asset Store / iOS Keychain）；有保存密码时可一键登录，删除服务器同时删除对应密码。
- 玩家与命令：登录后按秒自动刷新 `status` 玩家列表；玩家操作经 ABI 统一构造命令并返回状态码，支持踢出、封禁（0 永久）、禁言、解除禁言、移入观战；日志自动滚动并可清空（Android / iOS 500 行、HarmonyOS 300 行）。Android 支持按需隐藏 `status` 输出行、错误行高亮、分屏 / 玩家 / 日志视图与横屏双栏；HarmonyOS 高亮错误行；iOS 在玩家列表下方展示日志。
- 命令提示：三端共享 `status`、`say`、`kick`、`ban`、`muteid`、`unmuteid`、`set_team`、`reload`、`map`、`restart` 十条提示，支持输入前缀筛选与中英文说明；控制台布局适配输入法，键盘开合不丢失当前内容或视图。
- 实时画面：三端「查看实时画面」进入横屏观战并复用已鉴权的 RCON 会话；Android 用 `LiveAdminProvider` 本机连接，HarmonyOS 通过主进程本机回环 token 转发（密码不落盘、不进 Want），iOS 共享 `RconModel`。横屏管理浮层从同服游戏快照补充玩家队伍。
- 聊天：管理台不提供聊天；需要聊天时进入游戏内使用引擎聊天框。

## 分层边界

- 原生壳只做渲染、导航、输入转发、平台生命周期与平台存储 / 代理设置；不新增拉服、筛选、Ping 排序、好友匹配、游戏配置解析或 RCON 业务。
- 新增跨端业务逻辑放到 C++，通过 `spectator_api.h` 暴露；JNI / NAPI / Swift 只做薄胶水。
- 三端共用同一套接口语义，禁止为单个平台私开业务后门。
- 平台判断留在入口 / 桥接层，不写进渲染循环或游戏逻辑。
- 现有 Kotlin / ArkTS / Swift 中的大厅业务是历史实现；迁移时同步改完所有调用方，不留兼容层。
- 皮肤设置只涉及「他人皮肤来源」（官方 / 社区 / 不下载 / 自定义 URL / DDStats）与自己的玩家名、战队；不提供「给自己换肤」页面。

## 工作树与分支

- 工作树：`E:\Coding\DDNet\DDNet-Mobile`
- 分支：`main`（默认分支；PR 必须经 `Check` 与两个 ABI 的 Android 构建）
- `origin` 是独立公开仓库（非 fork）；`upstream` 指向官方 DDNet，只读，不直接 push，也不向上游提交 PR。
- 子模块 `ddnet-libs` 指向 `https://github.com/wuqie-xuanzhao/ddnet-mobile-libs`（独立公开镜像，非 fork）；子模块内 `upstream` 保留 `https://github.com/ddnet/ddnet-libs` 只读地址。
- 不新建工作树；改动、构建、提交都留在本工作树。
- 未明确要求不要 `commit` / `push`；提交前先 `git status` + `git diff`，只按精确路径暂存。
- `build-android/`、`mobile/harmonyos/lobby/entry/build/` 和平台生成物不提交。

## 构建

### Android

环境：

- JDK 21：`C:\Android\Java\jdk-21.0.12.1+1`
- Android SDK：`C:\Android\Sdk`（NDK 取最新版本）
- Gradle：`build-android/tools/gradle-9.3.1`（脚本自动下载）；AGP 9.1.1 要求 Gradle ≥ 9.3.1，`C:\Android\gradle-8.14.3` 会直接失败。

工程版本以 `mobile/android/build.gradle` 为准：AGP `9.1.1`、compileSdk `37`、targetSdk `36`、minSdk `24`、Compose BOM `2026.12.00`。

```powershell
.\scripts\android\build_apk_ps.ps1 -Abi arm64-v8a
```

- 产物：`build-android\DDNet-mobile-arm64-v8a-debug.apk`；`-Abi armeabi-v7a` 产出独立的 32 位包，`-Abi arm` 产出 32+64 位通用包（`DDNet-mobile-debug.apk`），`all` 依次构建 `x86_64`、`armeabi-v7a`、`arm64-v8a`。
- Release 产物不带 `-release` 后缀：`DDNet-mobile.apk`（通用）、`DDNet-mobile-arm64-v8a.apk`、`DDNet-mobile-armeabi-v7a.apk`；release 名称里不拼版本号。默认版本 `0.4.2`，可由 `DDNET_VERSION_NAME` 或 tag 覆盖；`versionCode` 由语义版本派生，可由 `DDNET_VERSION_CODE` 覆盖（见 `scripts/mobile-version.ps1` / `.sh`）。
- 每个 APK 只包含自己的 ABI（脚本通过 `DDNET_ABI_FILTERS` 过滤 Compose AAR 里的原生库），armv7 包不能装到 arm64 设备上。
- Release 签名需要 `DDNET_KEYSTORE` / `DDNET_KEYSTORE_PASSWORD` / `DDNET_KEY_ALIAS`（可选 `DDNET_KEY_PASSWORD`）；缺失时脚本直接报错，不回退 debug 签名。
- 不要设置 `GRADLE_HOME` 指向 8.x；脚本默认使用自带的 9.3.1。
- 脚本固定参数：`-DSERVER=OFF -DTOOLS=OFF -DVIDEORECORDER=OFF`，只构建 `game-client`。
- APK 内会删除 `libDDNet-Server.so`、`maps/`、`maps7/`、`editor/`、`autoexec_server.cfg`，默认 `RelWithDebInfo` + `llvm-strip`。
- 只改 Kotlin 时 Gradle 增量构建；改 C++ 会重编 `game-client`。
- `build_apk_ps.ps1` 会同时执行 `testDebugUnitTest`，用 JUnit 与真实 `org.json` 覆盖大厅服务器列表解析和好友在线匹配；Release 构建也会跑这组 debug 单测。
- 脚本优先使用 `build-android/tools/cmake-py/cmake/data/bin/cmake.exe`（3.31.x）。系统 CMake 4.5.1 在全新 arm64 配置阶段会失败（`check_pie_supported` / SDL `try_compile`），不要靠改源码绕过；需要时可显式传 `-CMakePath`。
- 构建异常时先删 `build-android\arm64` 和 `build-android\project-arm64-v8a` 再重跑；不要手改 `build-android/` 下的生成文件。
- 模拟器回归用 `-Abi x86_64`；换 ABI 后必须重装对应 APK，旧包不能当作当前源码的验收证据。

### HarmonyOS

```powershell
$env:DEVECO_SDK_HOME='D:\DevEco Studio\sdk'
$env:JAVA_HOME='D:\DevEco Studio\jbr'
$env:Path="D:\DevEco Studio\jbr\bin;$env:Path"
.\scripts\harmony\build_hap_ps.ps1 -BuildMode release
```

- HAP：`build-harmony\DDNet-mobile-harmony.hap`（已签名，需配置 `HARMONY_*`）或 `build-harmony\DDNet-mobile-harmony-unsigned.hap`（未签名兜底）；文件名由签名状态决定，请求签名但 hvigor 未产出 signed HAP 时脚本直接报错。脚本从 `entry/build/default/outputs/default` 收集产物。
- 脚本默认先构建 OHOS 引擎（`build-harmony/arm64`，`PREFER_BUNDLED_LIBS=OFF` 使用 `ddnet-libs/harmonyos/arm64-v8a` 的预编译库），再交给 hvigor 打包；签名从 `HARMONY_*` 环境变量注入，构建结束会还原 `build-profile.json5` 与 `AppScope/app.json5`。
- 引擎产物由 CMake 目标 `harmony-stage-client` 复制到 `entry/libs/<arch>`；`data/` 同步到 `entry/src/main/resources/rawfile/engine/data` 并裁剪 `editor`、`maps`、`maps7`、`autoexec_server.cfg`。
- 签名配置只放本地：仓库内的 `mobile/harmonyos/lobby/build-profile.json5` 不包含证书或口令；本地与 CI 签名统一通过 `HARMONY_*` 环境变量注入。

### iOS

- 只在 macOS 上构建：`scripts/ios/cmake_ios.sh <device|sim-arm64|sim-x86_64> <App> <bundle-id> <Debug|Release> <build-dir>`。
- Windows 本地验收走 mac mini：`powershell -File .\scripts\ios\acceptance_macmini.ps1 -Simulator DDNet-iPhone [-FriendName <玩家名>]`。脚本通过 SSH 同步源码到 `macmini:ddnet-mobile-ios`，在 mac mini 上编译模拟器 App、安装启动并回传截图到 `build-ios-acceptance/`；`acceptance_remote.sh` 只在本机与 mac mini 之间使用，不接入 GitHub Actions。
- 不要把 Android / 鸿蒙结果当成 iOS 验证；没有 mac mini 实跑时，iOS 结论只能写“未执行”。

### 发布与 CI

- 只有三个 workflow：`.github/workflows/check.yml`（`Check`）跑子模块守卫、clang-format、C++ 约定、语言、Python、shell、Rust 与拼写检查；`.github/workflows/build.yml`（`Build`）在 PR 与 `main` 推送时跑两个 ABI 的 debug APK，PR 改到 iOS 相关路径时额外跑 `ios-simulator`，`main` 推送总是跑；`.github/workflows/release.yml`（`Release`）在 tag 推送时跑签名 APK、`HarmonyOS`、`iOS` 与 `Publish`。通用包只在 Release 构建。0.4 系列正式版目标为三端统一发布；Android APK 由 CI 项目 release keystore 签名，HarmonyOS / iOS 采用第三方侧载分发，项目未提供签名 secrets 时产出未签名 HAP / IPA，由用户自签后安装。
- `Build` 与 `Release` 各自维护 Android 矩阵，具体构建逻辑共用 `scripts/android/build_apk_ps.ps1`；不要为共享 job 再拆第四个 workflow。
- Android 环境安装（JDK、SDK/NDK、Vulkan、Rust target、Gradle 缓存）收在 `.github/actions/android-setup` 复合 action 里，Build 与 Release 共用，改环境只改这一处。
- 每个 APK 在上传前都会跑 `scripts/android/verify_apk_ps.ps1`：断言 `native-code` 只含预期 ABI（通用包必须同时含 v7+v8）、`versionName` 等于 tag、签名可验证。新增 ABI 或改打包逻辑时必须同步这个断言。
- `Publish` 先建 draft release，上传并核对远程资产齐全后才 `--draft=false`；失败不会留下半成品 release。
- `HarmonyOS` job 仅在仓库变量 `HARMONY_CI=true` 且注册了带 `harmony` 标签的自托管 Windows runner 时运行。
- `Android device gate` job 仅在 `ANDROID_CI=true` 且注册了带 `android` 标签的自托管 Windows runner 时运行；需设置 `ANDROID_DEVICE_SERIAL`，首行点击坐标可用 `ANDROID_GATE_ENTER_X/Y` 覆盖。它执行 `scripts/mobile/Invoke-AndroidSpectatorGate.ps1` 并上传证据。
- `Check` 的 `Test` job 会编译 `testrunner`，其中 `src/test/mobile_spectator_test.cpp` 覆盖 C ABI 常量、地址归一化、RCON `status` 解析、服务器列表 / 社区 / 玩家明细解析、快照 JSON 和好友快照匹配；Android 壳层只测传输解码。
- Android release/tag 构建必须提供 release 签名：`DDNET_KEYSTORE_BASE64` / `DDNET_KEYSTORE_PASSWORD` / `DDNET_KEY_ALIAS`（可选 `DDNET_KEY_PASSWORD`），缺失直接失败，不会回退 debug 签名。
- 鸿蒙签名 `HARMONY_STORE_BASE64` / `HARMONY_STORE_PASSWORD` / `HARMONY_KEY_ALIAS` / `HARMONY_CERT_BASE64` / `HARMONY_PROFILE_BASE64`（可选 `HARMONY_KEY_PASSWORD`）与 iOS 签名 `IOS_CERT_BASE64` / `IOS_CERT_PASSWORD` / `IOS_PROVISIONING_PROFILE_BASE64` / `IOS_DEVELOPMENT_TEAM` 均为可选发行签名，默认不配置，走第三方侧载自签。缺失时构建未签名产物（HarmonyOS 输出 `DDNet-mobile-harmony-unsigned.hap`，iOS 输出 `DDNet-mobile-ios-unsigned.ipa`）；配置后输出已签名 `DDNet-mobile-harmony.hap` / `DDNet-mobile-ios.ipa`。
- release 资产固定包含通用 APK 与两个 ABI 的 APK（`DDNet-mobile.apk` / `DDNet-mobile-arm64-v8a.apk` / `DDNet-mobile-armeabi-v7a.apk`），并在存在时附带 `DDNet-mobile-harmony.hap`（已签名）/ `DDNet-mobile-harmony-unsigned.hap`（需自行签名）/ `DDNet-mobile-ios.ipa`（已签名）/ `DDNet-mobile-ios-unsigned.ipa`（需自行签名）与 `SHA256SUMS.txt`；0.4+ 正式 tag 要求三端产物齐全（HarmonyOS job 必须成功，iOS 至少产出未签名或已签名 IPA）；正文下载表由 `release.yml` 生成（平台 / 下载 / 如何选择下载），并按上一个 tag 到当前 tag 的提交类型自动生成分组更新日志。
- HarmonyOS 已签名 HAP（仅在配置项目 secrets 时产出）的本地可安装范围由 Profile 决定：设备列表为空的发布 Profile 只能走 AppGallery；本地侧载需「指定设备发布 Profile」（release 证书 + 设备 UDID 列表，版本 90 天后失效）或「调试 Profile」（调试证书 180 天 / 未实名 14 天）。默认不启用项目签名，用户用未签名 HAP 自签；如确需启用，签名材料用 `scripts/harmony/export_signing_secrets.ps1` 写入 GitHub Secrets，`p12` 与密码不入库、不发给用户。
- workflow 改动后跑 `go run github.com/rhysd/actionlint/cmd/actionlint@latest .github/workflows/check.yml .github/workflows/build.yml .github/workflows/release.yml`；自定义 runner 标签写在 `.github/actionlint.yaml`。

## 验证环境

- Android：模拟器 `emulator-5554`（x86_64），用 `-Abi x86_64` 构建与安装；模拟器结果不能等同于真实设备的手感与性能结论。
- Android 本地开发和模拟器回归使用 Debug，真机验收使用 Release。
- HarmonyOS：MatePad 平板 `39HUN24612G02832`，无锁屏密码；hdc 在 `D:\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe`。
- 构建与自动化测试由 Agent 完成；视觉、触控手感、真机生命周期最终由用户确认。
- 验证完必须 `force-stop`，不要让游戏在后台长时间亮屏耗电。
- 截图与录屏只作证据，不作为「已修复」结论；结论必须落在代码路径或实测交互上。

## 代码地图

引擎与桥接：

- `src/mobile/spectator/spectator_api.h` / `.cpp`：C ABI v6、状态码与显式函数接口（六组：ServerBrowser / Friends / SpectateSession / Settings / ResourceWorkshop / RconSession）、快照 JSON 入口。
- `src/mobile/spectator/server_list_parser.cpp` / `snapshot_json.cpp`、`lobby_view.*`、`friends_service.*`、`ping_cache.*`：主服务器列表语义解析、社区汇总、筛选排序、好友匹配、Ping 缓存与快照序列化。
- `src/mobile/spectator/mobile_spectator.cpp` / `.h`、`mobile_spectator_controls.h`、`mobile_menu.h`：观战 HUD、触控、返回栈、镜头、原生菜单动作与三端快捷设置位掩码（含分数 HUD）。
- `src/mobile/spectator/rcon_session.h` / `.cpp`、`rcon_status.*`：RCON 连接、鉴权、命令、`status` 解析、玩家操作与日志缓冲。
- `src/mobile/spectator/resource_library.*`、`resource_snapshot.cpp`、`sound_pack.cpp`：工坊目录 / 下载校验、本地贴图资源库与 WavPack 音效包。
- `src/mobile/client_stubs/menus_stub.cpp`、`editor_stub.cpp`：移动端菜单 / 编辑器最小空桩。
- `src/android/android_main.cpp` / `.h`：Android JNI、存储初始化、Surface、`finishWithMessage`、`SpectatorNative`。
- `src/harmonyos/session.cpp` / `.h`、`rcon_api.h`：HarmonyOS NAPI、会话参数、Ping、退出请求；服务器 / 好友快照与 RCON 全部转发到同一套 C ABI。
- `src/ios/ios_main.h` / `.mm`、`ios_rcon.cpp`：iOS 大厅回调、窗口切换、会话队列、Ping、服务器 / 好友快照与 RCON 桥接。
- `src/engine/client/client.cpp`：平台会话接入、断线回大厅、移动端强制关闭编辑器。

Android：

- `mobile/android/java/org/ddnet/client/LobbyActivity.kt`：Compose 入口、主题、导航。
- `LobbyScreens.kt` / `LobbySettingsComponents.kt` / `DemoScreen.kt` / `ResourceScreen.kt` / `StorageScreen.kt`：服务器 / 好友 / 设置 / 回放 / 资源工坊 / 存储页面；`TeeAvatar` 按 0.6 图集绘制。
- `LobbyModels.kt`：服务器 / 好友模型、DDStats、`SkinRepository`；`SpectatorNative.kt` 独立承载 JNI 句柄与快照解码。
- `LobbyStores.kt`：SharedPreferences 持久化（好友、玩家名 / 战队、皮肤来源、帧率等）。
- `ClientActivity.java` / `ClientSession.java`：SDL 游戏 Activity 与 JNI 会话参数。
- `SpectatorOverlay.kt`：游戏窗口上的横屏菜单、服务器信息与快捷设置。
- `AdminConnectComponents.kt` / `AdminPlayerComponents.kt` / `AdminWorkspace.kt`：竖屏 RCON 连接、常用服务器、玩家列表、玩家操作、命令提示与日志。
- `SavedAdminServers.kt`：常用管理服务器与 Android Keystore 密码存取。
- `LiveAdminProvider.kt`：大厅已鉴权 RCON 会话到横屏管理的本机转发。
- `AboutScreen.kt`：关于、更新日志、更新镜像与代理设置。
- `LobbyFrameMetrics.kt`：大厅调试模式的帧耗采样。

HarmonyOS：

- `EntryAbility.ets`：大厅入口，启动时安装引擎资源。
- `EngineAssets.ets`：按 `versionCode + ASSET_SCHEMA` 与哨兵文件同步 `rawfile/engine` 到 `filesDir/engine`。
- `GameAbility.ets`：横屏游戏 Ability、会话准备。
- `LobbyData.ets`：主服务器、DDStats、`LobbyClient` 皮肤字段。
- `pages/Index.ets`：大厅 UI、响应式布局、好友、社区、设置、Ping。
- `components/TeeAvatar.ets`：0.6 图集头像（沙箱 → rawfile → 官方远程 → `default`），按 body / feet 分区做颜色调制。
- `components/RconAdmin.ets`：竖屏 RCON 页面（地址归一化、用户名 + 密码登录、保存常用服务器、玩家操作、命令提示、服务器输出）。
- `RconSavedStore.ets`：常用 RCON 服务器偏好持久化与 Asset Store 密码存取。
- `components/LobbyWorkshopPage.ets` / `LobbyStorageAboutPage.ets`：工坊目录与资源应用、存储清理、关于 / 更新日志 / 代理设置。
- `LobbyProxy.ets`：系统代理 / 手动 `host:port` 解析与持久化。
- `pages/Game.ets`：`XComponent` 渲染面与横屏快捷设置。
- `module.json5`：Ability、方向、进程声明。

iOS：

- `mobile/ios/lobby/LobbyApp.swift` / `LobbyPages.swift`：SwiftUI 大厅、服务器 / 好友 / 回放 / 设置 / 工坊、存储清理、关于与代理、原生 Ping。
- `mobile/ios/lobby/RconView.swift` / `RconSavedServers.swift`：RCON 管理台、命令提示与 Keychain 密码存取。
- `mobile/ios/lobby/SpectatorOverlay.swift` / `TeeAvatar.swift` / `LobbyWorkshopLive.swift`：横屏菜单与快捷设置、0.6 Tee 头像、工坊实时更新。
- `mobile/ios/resources/Info.plist.in`：方向、状态栏、文件共享、移动版本号（默认 `0.4.2`）等配置。

构建与清单：

- `scripts/android/build_apk_ps.ps1`
- `mobile/android/build.gradle`
- `mobile/android/AndroidManifest.xml`
- `mobile/harmonyos/StageClient.cmake`
- `mobile/harmonyos/lobby/build-profile.json5`
- `scripts/ios/cmake_ios.sh`
- `CMakeLists.txt`

## 关键不变量

- 观战端不打包服务端：保持 `SERVER=OFF`，不恢复 `ServerService`。
- Android 屏幕刷新率：`ClientActivity` 按设置向系统投票——设了渲染帧率上限时申请该档位、开垂直同步且无上限时申请设备最高档，两者都关才撤销申请交给系统省电选档；`gfx_refresh_rate` 是独立渲染上限（0 表示不限帧），垂直同步单独配置。
- Android 保持 `LobbyActivity` + `ClientActivity` 两个 Activity、两个进程，不合并。
- HarmonyOS 0.4 保持 `EntryAbility` + `GameAbility` 两个 Ability：SDL3 OHOS 后端在 `SDL_main` 返回后直接 `exit(rc)`，单 Ability 会导致退出游戏即杀大厅。
- 断线或主动退出必须回到大厅；HUD `MENU`、返回键、游戏内菜单按钮只能走原生浮层，禁止 `CMenus` / `CEditor`。
- RCON 鉴权使用用户名（可空）+ 必填密码：官方服务器需要 `admin` / `mod` / `helper` 等用户名，社区服务器通常用户名留空；三端壳必须把用户名与密码一起传给 C ABI，保存服务器时一并保存用户名。空密码或缺失的用户名输入必须在壳层/ABI 拒绝。
- RCON 地址经统一 C ABI 归一化：接受裸 `host[:port]`、`tw-0.6/0.7+udp://`、`ddnet://`、`udp://`，省略端口补 8303；连接前去掉 scheme。`LobbyServer.pingAddress` 仍优先 0.6 地址。
- RCON 玩家操作与命令必须走 C ABI（`rconExecute` / `rconPlayerAction`），壳层只提交动作、时长和原因；命令提示固定为 `status` / `say` / `kick` / `ban` / `muteid` / `unmuteid` / `set_team` / `reload` / `map` / `restart` 十条，中英文文案与三端保持一致；日志上限 Android / iOS 500 行、HarmonyOS 300 行。
- 观战分数 HUD 由 `ShowScoreHud`（`GamePreference` 20 / 快捷设置位 `1 shl 7`）控制，三端共用；禅模式期间隐藏显示但保留用户设置。
- 更新代理设置只作用于 GitHub Releases / 镜像与更新日志请求，不接管游戏或大厅拉服流量；系统代理自动识别失败时可回退手动 `host:port` 或直连。
- 好友同名多服逐条显示；置顶 / 在线 / 离线分组；头像按好友当前所在服务器的 0.6 皮肤解析，离线回退 `default`。
- 自定义颜色：灰度化 + `BlendMode.Modulate` 着色，必须保留 alpha；`Color.hsl` 的 saturation/lightness 是 `0..1`。
- Android 好友头像按 6.x 皮肤图集 + `RenderTee6` 几何绘制：body 96×96 画进 64×64 四边形；左右眼各 25.6，右侧镜像；双脚中心 `(-7,10)` / `(7,10)`，先描边后填充；不加背景、不加边框。
- HarmonyOS 引擎资源必须从 `rawfile/engine` 落到沙箱真实目录后再交给引擎；不能依赖 `assets://` 直接 `fopen`。
- 资源精简：`maps/maps7/editor`、server 配置、`libDDNet-Server.so` 不打包。

## 已知坑

- 移动端 `CMenus` 已物理锁死：`menus.cpp` 移动分支初始 `m_MenuActive=false`，`SetActive(true)` no-op；`client.cpp` 每帧强制 `cl_editor=0`。不要重新打开这些入口。
- `CMakeLists.txt` 在 Android / HarmonyOS / iOS 下已排除全部 `menus*.cpp` 与 `src/game/editor`，改用 `src/mobile/client_stubs/` 空桩；桌面端仍用原始 `CLIENT_SRC`。
- HarmonyOS 单 Ability 受 SDL3 `SDL_sysmain_runapp.c` 的 `exit(rc)` 与一次性 `booted` 标记阻断；改成单 Ability 会「退出即杀大厅」，不要假装完成。
- ArkUI V1 的 `@Builder` 按值参数不参与状态依赖：不要把 `this.friends`、`this.recordings` 这类数组按值传进 builder 再 `ForEach`，否则数据已落盘但列表不刷新。`ForEach` 的数据表达式必须在页面 builder 内直接读 `this.*`。
- 设备 API 16 没有 `TabBarSymbol`；底部 Tab 用自定义 `@Builder` + `SymbolGlyph`。
- 平板在「电脑模式」下系统会忽略应用旋转策略；横竖屏结论必须在普通手机 / 平板模式下验证。
- `EngineAssets.ets` 的热更新需要递增 `ASSET_SCHEMA`，只改 `versionCode` 也可触发；哨兵已包含 `data/game.png`、`data/mapres`、`data/skins/default.png`、`data/skins7`。
- `CPacker` 构造函数不会调用 `Reset()`；栈上新建后必须显式 `Reset()`。RCON 曾在鸿蒙因未初始化 `m_pCurrent` 直接 SIGTRAP。
- 移动端 Debug 不启用 `_GLIBCXX_DEBUG` / `_LIBCPP_DEBUG=1`：Android NDK 与 OHOS 的预编译 libc++ 没有开启 debug mode，`CMakeLists.txt` 在 `TARGET_OS_MOBILE` 下退回 release 级断言。不要为单个平台重新打开。
- Android RCON 使用已注册的 `g_UuidManager` 发送 `NETMSG_CLIENTVER`，沿用官方客户端的识别流程。其他平台当前保持原握手路径。
- 大厅头像产品范围为 0.6 图集 `data/skins/*.png`，按 body / feet 分区调制颜色。游戏引擎继续负责会话内皮肤绘制。
- 三端大厅头像统一按 0.6 图集解析；离线好友档案的 DDStats 皮肤优先走 `skins.ddstats.tw`，随后回退官方 `skins.ddnet.org`，两侧都没有时使用 `default`；设置里的「他人皮肤来源」只影响引擎内下载。
- Android `SkinRepository` 的远程皮肤名需要先清洗再编码，空格要转 `%20` 而不是 `+`。
- Compose `LazyColumn` 预取 + 复杂 item 曾触发 reuse 崩溃；修掉 HSL 崩溃后未复现。若再现，优先给该列表禁用 prefetch。
- DevEco 可能把本机签名证书与口令写进 `mobile/harmonyos/lobby/build-profile.json5`；绝对不要提交该文件的签名段，构建统一使用 `HARMONY_*` 环境变量注入。
- `docs/archive/DDNet-手机端-UI-框架选型.md` 是外部对话导出，属于参考资料，不是规范；与代码或本文件冲突时以代码和本文件为准。

## 协作约定

- 先看代码再下结论；涉及视觉问题直接改渲染逻辑，不要用截图反复「核对」代替修复。
- 修改接口或重构时同步迁移所有调用方，不留兼容层。
- 移动端自有源码单文件上限 1500 行；`scripts/check_file_length.py` 在 `Check` 中执行。不保留超线基线，任何文件超过 1500 行直接失败。
- 不修与本任务无关的 Bug；发现时在汇报里说明。
- 汇报按全局 `AGENTS.md` 的双轨制：状态 / 变更 / 验证，再补解释与遗留。
- 调用 `spawn_agent` 时默认显式传 `fork_turns: "none"`，任务范围与输入写在 `message` 里。
- 验证结论必须区分：编译通过、单元/集成测试通过、真机交互通过；三者不能互相代替。
- README 只写项目目的、架构、功能、路线图与构建；参考客户端、外部接口与实现参考只放 `AGENTS.md`。README 中英双版：`README.md`（中文）、`README_en.md`（English）。

## 移动端 0.4 系列路线图（三端对齐，TODO）

> 产品：DDNet Mobile 0.4 系列（当前默认版本 `0.4.2`，三端统一正式版目标），作者 DYL。原生规范：Android Material 3、HarmonyOS Design、iOS Apple HIG。
>
> 三端对齐基线：五页大厅（服务器/好友/回放/管理/设置）、C ABI v6 共享业务与解码、在线玩家搜索、地址归一化、工坊目录筛选排序与校验下载、本地资源库、三端自动录制/Demo 导入、三端 RCON（用户名 + 密码一步鉴权、命令提示、玩家自动刷新）与常用服务器安全存储（Android Keystore / HarmonyOS Asset Store / iOS Keychain）、三端皮肤来源 / 分数 HUD / 更新代理、三端检查 GitHub Releases。
> 参考客户端：`E:\Coding\DDNet\QmClient`（公开仓库 `https://github.com/wxj881027/QmClient`）。更新参考 Kazumi。资源商店 ddrace.cn（有公开 API）。
> 平台分发差异（有意保留，不算未对齐）：Android 应用内下载/校验/安装 APK，HarmonyOS/iOS 跳转发布页；系统级 `.demo` 文件关联仅 Android，另外两端使用应用内文件选择器。HarmonyOS/iOS 发行包按第三方侧载自签名处理。
>
> 本路线图只记录功能实现状态；构建与发布流程记录见 `docs/0.4-正式发布清单.md`。

### 三端对齐状态（0.4）

- [x] 三端共用 C ABI v6（六组接口）：服务器列表、社区汇总、玩家明细、好友匹配、在线玩家搜索、地址归一化、工坊目录与下载、本地资源库、本地音效包、RCON、设置快照与游戏选项。
- [x] 三端五页原生大厅；Android / HarmonyOS / iOS 壳只做传输解码、导航、输入转发、平台生命周期、平台存储 / 代理与快照解码。
- [x] 三端设置对齐：玩家名 / 战队、外观与语言、显示与图形后端、分数 HUD、皮肤来源（官方 / 社区 / 不下载 / 自定义 URL / DDStats）、观战画面、音量、存储清理与更新代理；Android 另提供大厅调试模式。
- [x] 三端 RCON 流程对齐：用户名 + 密码一步连接鉴权、十条命令提示与中英文说明、玩家操作、日志滚动 / 清空、常用服务器一键登录与「查看实时画面」复用会话。
- [x] 三端常用管理服务器保存与系统安全存储密码；HarmonyOS 使用 Asset Store（`RconSavedStore.ets`），iOS 使用 Keychain（`RconSavedServers.swift`），Android 使用 AndroidKeyStore（`SavedAdminServers.kt`）。
- [x] 三端检查 GitHub Releases；Android 应用内下载校验安装，HarmonyOS/iOS 打开发布页；系统 / 手动代理应用于更新检查与更新日志。
- [x] 版本默认统一为 `0.4.2`：Android/HarmonyOS 构建脚本、HarmonyOS `app.json5` 与 iOS `CFBundleShortVersionString`（CMake `DDNET_MOBILE_VERSION`）使用同一默认值，tag 构建覆盖为 tag 版本；`versionCode` 由语义版本派生（`1_000_000_000` 迁移基数，预发布序号 `0..499`、正式版 `500`），保留 `DDNET_VERSION_CODE` 覆盖。

### Android 真机反馈后续

- [x] 服务器列表内切换收藏、最近观战、仅按人数、按延迟及按人数与延迟排序，默认人数与延迟。底部筛选面板、国服短名、官方地图星级缓存与回顶已接入。
- [x] 大厅设置分组与二级页面，语言及图形后端使用下拉。设置 > 观战帧率提供「调试模式」开关（release 构建也可开启），在大厅底部显示切页后一秒内的窗口帧数、P95 和超预算帧。
- [x] Android ESC 界面复用大厅 M3 主题，支持点击外部继续观战。引擎聊天保留；快捷设置可独立调整渲染上限和垂直同步。

反馈记录见 `docs/archive/Android-真机反馈与改版.md`。

### 0. 参考与外部接口

- [x] 参考客户端固定为 `E:\Coding\DDNet\QmClient`（`https://github.com/wxj881027/QmClient`）；皮肤/工坊重点看 `src/game/client/components/menus_settings_assets.cpp`、`settings_resource_jobs.*`、`assets_resource_registry.*`。
- [x] Android 参照 QmClient 接入官方精确 ID 查询、无外框 Tee Hero、DDStats 皮肤源、工坊贴图和本地音效包会话内重载。
- Kazumi 参考（自带 GitHub / 镜像双源 + SHA-256 校验 + 临时文件落盘）：
  - `https://github.com/predidit/kazumi`
  - `https://github.com/predidit/kazumi/blob/main/lib/services/update/auto_updater.dart`
  - `https://github.com/predidit/kazumi/blob/main/lib/services/update/update_download_source.dart`
  - `https://github.com/predidit/kazumi/blob/main/lib/services/update/update_downloader.dart`
  - `https://github.com/predidit/kazumi/blob/main/lib/services/update/startup_update_check.dart`
  - `https://github.com/predidit/kazumi/blob/main/lib/pages/settings/update_settings.dart`
  - `https://github.com/predidit/kazumi/blob/main/lib/bean/settings/network_mirror_settings.dart`
  - `https://github.com/predidit/kazumi/blob/main/.github/workflows/release.yaml`
- ddrace.cn 资源 API（只读、免鉴权）：
  - 文档：`https://ddrace.cn/developers`、`https://ddrace.cn/llm.txt`、`https://ddrace.cn/assets/llms.txt`
  - Base：`https://ddrace.cn/api/community`
  - `GET /v1/meta`（版本/数量/URL 前缀，先轮询它）、`GET /v1/textures`（客户端贴图 feed）、`GET /v1/assets`、`GET /v1/assets/{id}`、`GET /v1/binds`
  - 静态 JSON：`https://ddrace.cn/data/assets.json`、`assets-all.json`、`assets-community.json`、`full-packages.json`
  - 返回包封：`{ "code": 0, "message": "ok", "data": {...} }`；`category` 过滤用中文分类名。
  - URL 规则：`file = base + h + "." + (x or "png")`；`image = file + "!/format/webp"`；有 `w` 时预览图用 `w + ".png" + suffix`；有 `u`/`i` 时直接用完整 URL。
  - `h` 是 SHA-256 前 12 位十六进制，下载后必须校验；列表只缓存 WebP，应用时才下载 PNG。音效包不提供在线下载，只支持本地 WavPack ZIP 导入。

### A. 信息架构

以下勾选标记三端源码已接通的子项。

- [x] 三端删除独立「社区」Tab；社区筛选在服务器页底部面板（Android/HarmonyOS/iOS 信息架构统一为服务器/好友/回放/管理/设置五页，各端保留原生视觉风格）。
- [x] Android 服务器卡片点击直接进服，行内操作保留收藏。
- [x] Android 底部 Tab 为服务器 / 好友 / 回放 / 管理 / 设置。
- [x] Android 观战内的 HUD 菜单按钮和返回键打开原生 ESC 菜单，菜单内提供管理台入口。

### B. 服务器

- [x] Android 搜索服名/地图，集中提供社区、仅看有人、按 Ping 排序。
- [x] Android 顶部 `+` 手动直连 `IP:Port`，提供收藏与最近观战快捷入口。
- [x] Android 进服超过 15 秒返回大厅，显示重试和返回选项。
- [x] Android 连接/下载/加载状态绘制在避让系统栏和挖孔后的游戏画布内。

### C. 好友

- [x] Android 好友页搜索公开列表中的在线玩家，DDStats 与官方档案提供离线精确 ID 查询。结果显示已添加状态并提供一键添加。
- [x] Android 好友头像无外框，绘制时先使用内置 `default`。
- [x] Android 好友离线资料走 DDStats，在线时保存皮肤和配色。
- [x] Android 一键进入好友所在服务器，连续查找目标并跟随，手动切换视角取消自动跟随。支持置顶与复制 ID。
- [x] Android 清除好友入口位于好友页。

### D. 回放

- [x] Android 回放列表展示自动录制与已导入的 demo，右上角提供 `+`。
- [x] 三端支持应用内 `.demo` 导入与回放；Android 注册系统级 `.demo` 文件关联（HarmonyOS/iOS 使用系统文件选择器导入）。
- [x] Android 支持回放及原始 `.demo` 文件导出，回放态隐藏投票与管理台入口。
- [x] Android 回放控制条提供方向键显隐、倍速、±5 秒、暂停、进度、关闭与玩家视角选择。
- [x] 三端自动录制开关和保留上限，默认 20 个（ABI 默认值与三端壳回退一致）。

### E. 管理台

- [x] 三端独立竖屏 RCON 页使用归一化地址、可选用户名（官方服务器必填）和必填密码，沿用 C ABI `RconSession`；连接与鉴权一步完成，状态机覆盖连接中/加入中/鉴权中/已登录/鉴权失败/超时/已断开，支持取消、断开与重试。
- [x] 三端保存常用管理服务器的别名、地址、用户名和可选密码：/READY 本地 AES-GCM/Keystore，HarmonyOS Asset Store，iOS Keychain；已保存密码的项目可一键登录，删除服务器时同步删除密码。
- [x] 三端内置 `status` / `say` / `kick` / `ban` / `muteid` / `unmuteid` / `set_team` / `reload` / `map` / `restart` 命令提示与中英文说明，支持前缀筛选；控制台布局适配 IME，键盘开关不切换页签或重置日志滚动。
- [x] 三端纯管理态提供玩家 ID 和名字、踢出/封禁/禁言/解除禁言/移入观战、原始命令、服务器输出及手动重试；玩家列表登录后按秒自动刷新。
- [x] 日志自动滚动并可清空（Android / iOS 保留最近 500 行，HarmonyOS 300 行）；Android 支持按需显示/隐藏 `status` 输出行、错误行高亮、分屏 / 玩家 / 日志视图与横屏双栏，HarmonyOS 高亮错误行，iOS 在玩家列表下方展示日志。
- [x] 三端断线后可直接重试，匹配的已保存密码在点击时解密；鉴权失败时支持手工更正密码。临时连接重试需重新输入密码。
- [x] Android 横屏 RCON 从同服游戏快照按玩家 ID 和名字补充队伍。纯管理态沿用官方 `status` 提供的字段。
- [x] Android 管理列表从 RCON `status` 取玩家 ID 和姓名，头像走 DDStats 和皮肤缓存。
- [x] 三端「查看实时画面」进入横屏观战，管理浮层复用大厅已鉴权的 RCON 连接；HarmonyOS 通过主进程本机回环 token 代理复用，不把密码落盘或放在 Want 参数中。
- [x] 管理台不提供聊天；需要聊天时进入游戏内使用引擎聊天框。
- [x] 三端鉴权成功后清除密码输入，只有用户选择保存时才写入密文。

### F. 设置

- [x] Android 可设置玩家名和战队。
- [x] Android 外观与语言：M3 动态取色、手动选色、随包游戏语言，默认跟随系统。
- [x] Android 显示：渲染帧率上限、垂直同步、图形后端 Vulkan/GLES（下次进入会话生效）及 FPS 显示；屏幕刷新率跟随系统。
- [x] 三端皮肤来源：官方 / 社区 / 不下载 / 自定义 URL / DDStats，经 C ABI `skin_source` / `skin_url` 应用到引擎；大厅头像统一走 0.6 图集，皮肤缓存可在存储清理中清除。
- [x] 皮肤下载缓存容量上限与 LRU 淘汰：引擎 `downloadedskins` 由共享 C++ 维护 5000 张 2K 贴图容量（按低细节云层样板 `data/mapres/bg_cloud1.png` 2048×1024、58,124 B 计，约 277 MiB）并按访问时间淘汰；三端大厅头像缓存（Android / HarmonyOS / iOS）同样按该容量 + 修改时间 LRU 管理，存储清理可按目录清除。
- [x] Android 资源与声音：当前贴图预览、分类工坊、PNG 导入与校验下载、DDNet 实体层、本地 WavPack ZIP、恢复默认、横屏会话内重载及主/环境/音效/UI 音量。
- [x] 音效包支持本地 ZIP 导入与恢复默认。工坊提供贴图。
- [x] Android 可设置昵称、战队、他人钩索辅助线、非同队玩家、聊天框、击杀提示和地图高细节。
- [x] Android 提供触控 HUD 显隐、单指拖动、双指缩放和自动录制设置。
- [x] Android 分项显示地图、皮肤、Workshop 缓存和自动录制占用，可逐项清理或全部清理。
- [x] 三端可切换观战分数 HUD（`ShowScoreHud`，右下角排名与用时）；快捷设置同样提供开关，禅模式期间隐藏但保留设置。
- [x] 三端关于/更新页提供二级代理设置：系统代理自动识别开关与手动 `host:port`，应用于更新检查与更新日志请求，更新状态内联显示。
- [x] Android 关于页：版本、作者 DYL、说明、更新日志及更新入口。更新支持 GitHub Releases 与镜像。
- [x] Android 普通进服默认进入自由视角，好友跟随入口携带玩家目标。

### G. 横屏观战与系统增强

- [x] 全横屏 SafeArea：绘制与触控避让挖孔、系统栏与底部手势条。
- [x] Android 移除视角轮盘，单指滑动自由视角，双指捏合缩放。
- [x] Android 聊天框识别从消息区域开始的滚动手势。
- [x] 三端横屏 ESC 菜单内的观战设置提供 FPS、静音、聊天显隐、分数 HUD 显隐及禅模式（共用引擎快捷设置位掩码）。禅模式保留菜单入口。
- [x] Android 原生 ESC 菜单提供继续观战、返回大厅、服务器信息、快捷设置和管理台。
- [x] Android 保留引擎内聊天与发送输入框，键盘收起后可在同一聊天状态再次呼出。
- [x] 三端横屏快捷设置：FPS、静音、聊天、禅模式、隐藏 HUD、垂直同步、准星、分数 HUD 位掩码经引擎即时生效；图形后端在设置页选择、下次进入会话生效。
- [x] Android 横屏观战和回放常亮，返回大厅释放。
- [x] Android 观战中的管理台从 ESC 菜单进入。

### H. 0.4 红线

- [x] 移除独立社区 Tab、进服二次选择、视角轮盘、Demo 视频导出、桌面 CMenus/编辑器入口（物理封死并从 CMake 剔除）。
- [x] 不做自己的皮肤/配色、本地控制台快捷键、菜单背景地图、全套键位/鼠标灵敏度/Dummy/`cl_predict`/`cl_antiping`。
- [x] Android 切后台静音，普通进服默认自由视角。

### I. 更新策略

- [x] 三端检查 GitHub Releases；Android 支持 GitHub Releases 和镜像通过系统网络下载整包更新，HarmonyOS/iOS 打开发布页获取安装包。
- [x] 三端更新检查与更新日志请求支持系统代理自动识别、关闭与手动 `host:port`；iOS 使用 iOS 可用的 HTTP 代理字典键。
- [x] Android 支持 `mirror_download_url`、SHA-256 校验、临时文件原子替换和校验后复用缓存。
- [x] 工坊贴图按需下载与 SHA-256 校验，本地贴图 / 音效包导入；地图、皮肤、工坊缓存和自动录制可分类清理。
- [x] 皮肤下载缓存上限与 LRU 淘汰（引擎 `downloadedskins` 与三端大厅头像缓存均为 5000 张 2K 贴图容量，按低细节云层样板约 277 MiB）。
- [x] 音效包仅支持本地 WavPack ZIP 导入与恢复默认，不提供在线下载。

### J. 配置映射（实现时核对）

- 显示：`gfx_refresh_rate`、`gfx_vsync`、`gfx_backend`、`cl_showfps`。
- 观战画面：`cl_nameplates`、`cl_nameplates_clan`、`cl_show_guide`、`cl_show_others`（0/1/2）、`cl_show_chat`、`cl_show_killfeed`、`gfx_high_detail`。
- 回放：`cl_auto_demo_record`、`cl_auto_demo_max`。
- 声音：`snd_volume_global`、`snd_volume_ambient`、`snd_volume_effect`、`snd_volume_ui`；`snd_nonactive_mute` 写死 1。
- 语言：`cl_languagefile`。

### K. 里程碑

- [x] Android M1 信息架构：五个大厅入口、直进观战、独立管理台与设置重组。
- [x] Android M2 服务器：直连、收藏、超时与重试。
- [x] Android M3 回放：自动录制、导入、文件关联、控制条。
- [x] Android M4 好友：公开服务器玩家搜索、官方与 DDStats 精确 ID 查询、Hero 卡、默认皮肤、复制 ID。
- [x] Android M5 设置、贴图工坊、本地音效包和存储清理。
- [x] Android M5 资源校验与应用回执：正确 PNG 导入、损坏 PNG 与 WavPack 拒绝保留原资源、回放内应用与恢复默认。
- [x] Android M6 引擎聊天、横屏快捷设置、观战与回放禅模式、常亮策略。
- [x] M6 Android 计分板与旁观选人重排：沿用引擎状态与绘制，参考 QmClient 的固定表头与紧凑多列布局。按安全区和人数调整列数、行高，单面板完整展示名单；旁观选人的绘制与点击共用行矩形。
- [x] Android M7 更新通道、镜像、完整 APK 校验与安装入口。
- [x] HarmonyOS / iOS 0.4 架构对齐：五页大厅、C ABI v6 六组接口、在线玩家搜索、地址归一化、工坊目录与本地资源库、RCON 安全存储、皮肤来源、分数 HUD、更新代理与更新检查入口。
