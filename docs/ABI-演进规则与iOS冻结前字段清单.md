# C ABI 演进规则与 iOS 1.1 冻结前字段清单

> 状态：只读决策文档，不改代码。依据本工作树已提交代码（基于 `main` 0dc87f0c5）：`src/mobile/spectator/spectator_api.h`、`spectator_api.cpp`、三端壳层（Android `SpectatorNative.kt`/`LobbyModels.kt`、HarmonyOS `LobbyData.ets`/`session.cpp`/`RconAdmin.ets`、iOS `EngineBridge.h`/`LobbyApp.swift`/`ios_main.mm`/`ios_rcon.cpp`）。
> 前提：`AGENTS.md:5`「iOS 留到 C ABI 冻结后的 1.1」；`AGENTS.md:14` 称三端共用同一句柄，但下文证实 iOS 并非全量对齐。

## 1. 现状基线

- 版本单点：`QM_SPECTATOR_ABI_VERSION 2u`（`spectator_api.h:10`）；测试用 `static_assert` 锁死「有意 bump」（`src/test/mobile_spectator_test.cpp:11`）。bump 时必须同步改该断言与三端壳。
- 带 `struct_size` 首字段的顶层结构（9 个）：`QmSpectatorVersion:83`、`QmSpectatorCommand:89`、`QmSpectatorPingSnapshot:99`、`QmSpectatorSettingsSnapshot:108`、`QmSpectatorServerBrowserSnapshot:161`、`QmSpectatorFriendsSnapshot:187`、`QmSpectatorSpectateSessionSnapshot:199`、`QmSpectatorRconSessionSnapshot:211`、`QmSpectatorRconPlayersSnapshot:232`。产出端校验 `struct_size >= sizeof(T)` 并回填大小与版本号（`spectator_api.cpp:62-71,368-373`）。
- 无 `struct_size` 的嵌套结构（数组元素，靠指针+计数传递）：`QmSpectatorServerClient:119`、`QmSpectatorServerInfo:133`、`QmSpectatorCommunityInfo:153`、`QmSpectatorFriendInfo:176`、`QmSpectatorRconPlayer:222`。三端壳实际不直接读这些结构体，而是读快照 JSON（`snapshot_json.cpp`）。
- `revision` 出现在 6 个快照（`spectator_api.h:112,165,191,203,215,236`）；另有多处尾部 `reserved`（`:150,173,229,241`）。
- 版本握手现状：仅 Android 有 JNI 导出 `nativeSpectatorAbiVersion`（`android_main.cpp:478-484`），但 Kotlin 侧无任何调用者（见第 4 节）；HarmonyOS、iOS 无版本导出。

## 2. 判定表：何时兼容（不 bump），何时必须 bump

| 变更 | 判定 | 理由与约束 |
|---|---|---|
| 复用尾部 `reserved` 字段（原位赋义，偏移与大小不变） | 兼容，不 bump | 大小与既有偏移不变，老 `struct_size` 仍通过校验（`spectator_api.cpp:64`）。首选做法。 |
| 结构体尾部追加新字段（`struct_size` 变大） | 兼容，不 bump（附条件） | 既有偏移不变；但 `BeginSnapshot` 拒绝 `struct_size < sizeof(T)`（`spectator_api.cpp:64`），旧版调用方分配的旧大小结构体会被拒。新字段必须给零值语义，且只能在调用方已按新头编译时才有意义。 |
| JSON 新增字段（快照 JSON 加键） | 兼容，不 bump | 三端都是按已知键解码、未知键忽略：Android `optString/optInt`（`LobbyModels.kt:137-191`）、HarmonyOS 接口声明后 `JSON.parse`（`LobbyData.ets:32,50,158,193`）、iOS `Decodable`（`LobbyApp.swift:215-246,288-296`）。新增键在老壳上自然消失。 |
| 命令组新增 COMMAND 值 / 状态码、STATE、FLAG 新增取值 | 兼容，不 bump（附条件） | 老产出端对未知命令返回 `UNSUPPORTED`（`spectator_api.cpp:441,449-450,583,616-617,673,682-683,770,792-793,823,843-844`）；新取值只能追加，不复用已分配数值（`spectator_api.h:17-81`）。 |
| 改已有字段含义、单位、取值域（如 `ping_ms` 改单位、布尔改三态） | 必须 bump | 偏移虽不变，语义已破坏；且 `abi_version` 被各壳经 `BeginSnapshot:69` 回填，版本号是唯一可区分信号。 |
| 改字段顺序、删字段、在中间插字段、改类型/大小（除尾部追加） | 必须 bump | 任何既有偏移变化都会让旧二进制读错内存；`struct_size` 校验挡不住「同大小错位」。 |
| 改状态码/状态/标志语义、重排枚举数值、改命令载荷约定 | 必须 bump | 数值不变但含义变，等于隐性破坏；三端壳（如 `SpectatorNative.kt:18-32`、`RconView.swift:4-13`）硬编码镜像枚举值，无运行时协商。 |
| 给无 `struct_size` 的嵌套结构加字段 | JSON 通道兼容；结构体通道必须 bump | 壳不直读结构体（走 JSON），加 JSON 键即可；若有人直读 `QmSpectatorServerInfo` 等数组元素，尾部追加也会改变步长，必须 bump 或先给它加 `struct_size`。 |
| 删除接口函数 / 改签名 | 必须 bump | 链接期即失败，版本握手可提前拒绝。 |

规则总结：`abi_version` 不变的前置条件是「所有已发布字段的偏移、类型与语义永不变」；`struct_size` 只保护「调用方结构体不小于当前大小」，不保护语义。任何破坏性变更 bump 到 3 并同步 `mobile_spectator_test.cpp:11` 断言与三端镜像枚举。

## 3. iOS 1.1 冻结前必须进 ABI 的字段/接口清单（仅已知缺口）

判据：iOS 壳当前用本地存储或桥接绕过、或完全没有的功能，才算「冻结前必须进 ABI」；已有桥接通路的不列。

### 决策（2026-12-12）：功能层全收敛 ABI，原生壳只做前端 UI

> 拍板结论：好友查询、Ping、设置、观战会话、RCON、服务器/好友快照与 `revision` 消费等全部业务统一经 C ABI，三端壳只保留渲染、导航、输入转发与平台生命周期。壳内现有的筛选排序、好友匹配分组、资料获取、设置真值与会话拼参逐步退场。此结论覆盖下表原「二选一 / 承认例外」的待拍板项。

| # | 冻结口径（已定） |
|---|---|
| 1 | iOS、HarmonyOS 补桥转发 `qm_spectator_friends_lookup_player`；加好友走官方精确查询。好友离线资料（DDStats）获取同样收敛进 C++，壳内直连逐步退场。 |
| 2 | 三端统一走 ABI 异步 Ping 句柄 `ping_start/poll/cancel/destroy`；iOS 自有 `DDNetLobbyPing` 与壳内同步 Ping 循环退场。 |
| 3 | 三端补齐 `qm_spectator_get_version` 导出，壳层在创建句柄后校验 `abi_version`，不符拒绝并提示更新；Android 补 Kotlin 调用。 |
| 4 | 三端统一走设置快照/命令，帧率、自动观战、隐藏 HUD、垂直同步以 ABI 为唯一真值；iOS `UserDefaults` 只存 UI 偏好（主题、导航状态）。玩家名/战队、皮肤来源、音量、语言等现 Session 参数，冻结前盘点是否扩设置尾部字段（尾部追加兼容，不 bump）。 |
| 5 | 三端统一走观战会话快照/命令 `spectate_session_start/stop/snapshot`；11 参平台回调拼参退场，跟随目标走 ABI 参数。 |
| 6 | 三端补齐服务器 JSON 的 `flags/location` 解码（`ping_ms` 已齐）；是否用于排序筛选按产品定，但键必须齐。属传输键对齐，不新增 ABI 字段。 |
| 7 | iOS RCON 桥补 `flags` 与 `revision` 出参，桥层不得丢弃 ABI 字段。属桥层变更，不 bump C ABI。 |
| 8 | 三端接入 `revision` 短路：相等则跳过整表解析与列表重组，仍按 `loading` 退出轮询；冻结前在头文件统一写明「相等」语义。 |

保留在壳层（不进 ABI）：渲染、导航、输入转发、窗口/安全区、权限、系统集成（文件选择、安装器调用、通知）与无业务语义的最小缓存。
iOS 1.1 冻结标准：#1–#5 接口三端全通且 #8 已接入；#6、#7 为键对齐与桥层补齐，在 1.1 立项内完成。工作量主要在 iOS 桥与 HarmonyOS NAPI 补齐。

| # | 缺口 | 证据 | 冻结前动作 |
|---|---|---|---|
| 1 | 官方精确好友查询 `qm_spectator_friends_lookup_player`（`spectator_api.h:261`）未暴露给 iOS | iOS 无对应桥接；加好友只存玩家名字符串（`LobbyApp.swift:671-680`），离线资料直连 DDStats（`LobbyApp.swift:685-724`）。Android 有 `lookupPlayer`（`SpectatorNative.kt:52-58`→`android_main.cpp:651-656`）；HarmonyOS 同样未接（`LobbyData.ets` 只有 DDStats `loadFriendProfile:309-331`） | 在 `EngineBridge.h` 增 `DDNetLobbyLookupPlayer` 薄包装转发该函数；iOS 产品确认是否要官方精确 ID 查询。HarmonyOS 同步补（同为 1.0 缺口，非 iOS 独有） |
| 2 | 异步 Ping 句柄 `ping_start/poll/cancel/destroy`（`spectator_api.h:254-257`）未进 iOS 桥 | iOS 用自有 `DDNetLobbyPing`→`MobileLobbyPing` 同步函数（`ios_main.mm:35-38`、`LobbyApp.swift:8-9,484-505`），不走 ABI 句柄。HarmonyOS 已在 NAPI 内封成同步 `pingServer`（`session.cpp:444-475,865`），Android 全裸暴露（`SpectatorNative.kt:117-134`） | 二选一冻结：要么把 iOS 改走 ABI 异步句柄（需新桥接面），要么明确承认 `DDNetLobbyPing` 为 iOS 例外并写入 AGENTS 分层边界。不要默认「同一句柄」（`AGENTS.md:14`） |
| 3 | 版本握手 `qm_spectator_get_version`（`spectator_api.h:244`）iOS 无导出 | 仅 Android JNI 有导出且 Kotlin 无调用者（`android_main.cpp:478-484`）；HarmonyOS 无；iOS 无 | 冻结前三端补齐版本导出并让壳层在创建句柄后校验 `abi_version`，否则 bump 时 iOS 静默错配。属于接口而非字段 |
| 4 | 设置快照/命令（`spectator_api.h:286-287`）iOS 未走 ABI | iOS 帧率/自动观战/隐藏HUD/垂直同步存 `UserDefaults` 并在进服时拼参数（`LobbyApp.swift:28-49,965-972,1010-1020`）；`ios_main.mm`/`ios_rcon.cpp` 无 `settings_snapshot/command` 调用，`grep` 三端仅 Android 壳消费（`android_main.cpp:424,534`）。且 Android 的 JNI 快照丢弃 `frame_rate` 与 `revision`（`android_main.cpp:539-544`→`SpectatorNative.kt:107-115` 只用 [1..3]） | 决策点：若 1.1 要求「与 1.0 同一设置来源」，需把 `QmSpectatorSettingsSnapshot` 的 `frame_rate/revision`（`:112-113`）透传到各桥；iOS 现走 Session 参数也可视为已接受的例外，二选一写死 |
| 5 | 观战会话快照/命令（`spectator_api.h:278-281`）iOS 未走 ABI | iOS 用 `DDNetCreateLobby` 11 参回调拼会话（`ios_main.mm:98-105`、`LobbyApp.swift:40-49`）；ABI 的 `spectate_session_start/stop/snapshot` 无壳层调用者（三端 `grep` 仅定义） | 同上：决定 1.1 是收敛到 ABI 会话接口，还是接受「会话参数走平台回调、ABI 只管大厅与 RCON」。后者需在头文件注释写明，免得下一个人以为 ABI 会话快照在生效 |
| 6 | 服务器快照 JSON 的 `ping_ms/flags/location` 等键 iOS 未解码 | iOS `LobbySnapshot/LobbyServer`（`LobbyApp.swift:215-238`）无 `pingMs/flags/location`，Ping 改为客户端自测（`:484-505`）；Android 解码 `location`（`LobbyModels.kt:163`）但也不读 `ping_ms/flags` | 若 1.1 要用服务端 ping/密码标志排序，`snapshot_json.cpp:147-155` 已产出，只需 iOS+Harmany 补解码（HarmonyOS `AbiServer:12-24` 同样无此三键）。不进 ABI 字段新增，属传输键对齐 |
| 7 | RCON 玩家 `flags` 与快照 `revision` iOS 桥丢弃 | `DDNetRconPlayerAt` 签名无 flags 出参（`EngineBridge.h:20-21`、`ios_rcon.cpp:131-141` 只拷 id/name/address/client）；`DDNetRconSnapshot` 无 revision 出参（`EngineBridge.h:17-18`、`ios_rcon.cpp:72-87`） | `flags` 含 AFK 等语义（`:225`），1.1 管理台若要显示需补出参（扩 C 函数签名属桥层变更，不必 bump C ABI）。`revision` 见第 4 节 |

明确不列（已通或故意例外）：服务器/社区/好友 JSON 快照三端已通；RCON 连接/鉴权/执行/日志/玩家列表 iOS 已有桥（`EngineBridge.h:12-21`）；皮肤来源、玩家名/战队属 Session 参数（`ios_main.mm:98-100`），按 AGENTS 分层留平台层，不塞 ABI。

## 4. `revision` 三端消费现状（文件+行号）

产出端（已确认在递增）：服务器 `server_browser_service.cpp:108,139-164,181,218,231` → `spectator_api.cpp:409` 并写入 JSON `snapshot_json.cpp:100-101`；好友 `friends_service.cpp:39,51,68,90,101,156,167-189` → JSON `snapshot_json.cpp:204-205`（经 `spectator_api.cpp:550`）；观战会话 `spectator_api.cpp:656,717,741`；设置 `:754,795`；RCON 会话与玩家 `:807,953`。

| 快照 | Android | HarmonyOS | iOS |
|---|---|---|---|
| 服务器浏览器 | 未消费：JSON 含 `revision`（`snapshot_json.cpp:100`），但 `LobbyModels.kt:71-74,91,129-191` 的 `LobbySnapshot/decode` 从不读 `revision`，只读 `loading` 与各服务器键 | 未消费：`AbiSnapshot` 无 `revision` 字段（`LobbyData.ets:32-36`），`loadServers:157-179` 只看 `loading` 与 `servers/communities` | 未消费：`LobbySnapshot` 无 `revision`（`LobbyApp.swift:215-219`），轮询只看 `loading`（`:441-476`） |
| 好友 | 未消费：`friendsSnapshot` 只返回原始 JSON 字符串（`SpectatorNative.kt:77-78`），调用方解析时不读 `revision` | 未消费：`AbiFriendsSnapshot` 无 `revision`（`LobbyData.ets:50-53`） | 未消费：`FriendSnapshot` 只有 `friends`（`LobbyApp.swift:288-290`） |
| RCON 会话 | 仅透传未使用：JNI 第 4 元传出（`android_main.cpp:797-802`），Kotlin 存入 `RconSnapshot.revision`（`SpectatorNative.kt:136-140,168-174`），但 `AdminWorkspace.kt:443,457,528,542,609,623` 与 `LiveAdminProvider.kt:30` 只读 `state`，全仓无 `.revision` 读取 | 仅透传未使用：NAPI 写出 `revision`（`session.cpp:257-258`，类型声明 `Index.d.ts:30-37`、镜像接口 `RconAdmin.ets:11-16`），但 `poll()` 只读 `state/connected/lastError`（`RconAdmin.ets:247-275`） | 桥层丢弃：`DDNetRconSnapshot` 无 revision 出参（`EngineBridge.h:17-18`、`ios_rcon.cpp:72-87`），`RconView.swift:124` 只收 state/connected/address/error |
| 设置 / 观战会话 / RCON 玩家 | 未消费：设置 JNI 只传 4 元且丢 `revision/frame_rate`（`android_main.cpp:539-544`→`SpectatorNative.kt:107-115`）；观战会话与 RCON 玩家快照无壳消费者（`grep` 无调用） | 未消费：无对应 NAPI 导出（`session.cpp:863-892` 清单无 settings/spectate） | 未消费：无对应桥接（第 3 节第 4、5 项） |

结论：三端均未真正消费 `revision` 做去重/跳过渲染/缓存失效；Android 与 HarmonyOS 仅在 RCON 会话快照上「透传到结构体/对象但无人读」，iOS 在桥层直接丢弃。服务器/好友轮询实际靠 `loading` 布尔 + 固定延时（Android 150ms `LobbyModels.kt:108`、HarmonyOS 150ms `LobbyData.ets:180`、iOS 150ms `LobbyApp.swift:447`）重复整表解码。

风险与建议：

1. 风险一（重复渲染开销）：revision 本可让壳层用单次比较跳过无变化快照的整表解析与列表重组，现三端每 150ms 全量解码，低端机与大服务器数下是持续 CPU/内存抖动。
2. 风险二（误判等价）：`revision` 相等被默认「无变化」，但服务器快照的 `Revision` 来自状态机计数（`server_browser_service.cpp:218` 的数据代号与 `:108` 的状态代号是两个来源），且好友快照 `revision` 是「(struct, loading) 变化才递增」（`friends_service.cpp:167-189`）。若未来有人拿它做 HTTP 缓存键或离线快照校验，必须三端统一定义「相等」语义，先写注释再用。
3. 建议（冻结前）：在三端最小接入——Android/HarmonyOS 解析快照时保存上次 `revision`，相等则跳过 `decode`/列表重组（仍按 `loading` 退出轮询）；iOS 在 `LobbySnapshot/FriendSnapshot` 补 `revision` 字段并以同样方式短路。RCON 会话的 `revision` 先保留透传但标注「暂未用」，是否纳入轮询短路单独立项。接入前需回归 `LobbyModels.kt` 的离线缓存（`:94-119` 把整段 JSON 落盘，revision 不相等才重写可省 IO）。

## 5. 附记

主树另有未提交 lobby_query 相关改动待收口，本清单未覆盖（不在本工作树基线内）。
