# DDNet 手机端 UI 框架选型

**Date**: December 6, 2026 at 01:48 PM
**Turns**: 5
**Source**: [Gemini Chat](https://gemini.google.com/app/858357304f03718a)

---

## Turn 1

### 👤 天

我想给 ddnet 重写手机端 UI 界面，用什么框架好？原生？服务器、设置等等界面 UI + 内部游戏界面（走游戏内 UI）。有 AI 在手，原生开发也是可以的，要适配苹果 安卓，鸿蒙

### 🤖 哈基米

既然你已经明确把架构切分为 **「大厅/外围界面（服务器、设置、皮肤/地图管理）」** 和 **「游戏内界面（走游戏引擎自绘）」**，且有 AI 辅助、目标覆盖 **iOS + Android + 鸿蒙（HarmonyOS NEXT）**，最推荐的路线是 **「极薄三端原生外壳（SwiftUI + Jetpack Compose + ArkUI）+ 统一 C++ 核心状态层」**；如果你更想省去三套平台桥接与生命周期维护，次选是 **Flutter（+ FlutterOH）**。

### 核心方案对比

| 维度 | 方案 A：三端纯原生（SwiftUI / Compose / ArkUI） | 方案 B：Flutter（含 FlutterOH 鸿蒙版） | 方案 C：Kuikly（Kotlin 跨端原生渲染） | 方案 D：全游戏内自绘（C++ UI 框架） |
| --- | --- | --- | --- | --- |
| **鸿蒙 NEXT 适配** | **官方一等公民**，ArkUI + `XComponent` 直接对接渲染面 | 社区版 `FlutterOH` 已可生产落地，但版本略滞后官方 | 正式支持 ArkUI 原生渲染，产物极轻量 | 依赖底层 SDL3 的鸿蒙移植（已支持 API 16+） |
| **移动端手感** | **天花板**（惯性滚动、输入法、触感反馈、异形屏） | 接近原生，但部分系统细节需调优 | 原生组件渲染，手感与原生持平 | 最难打磨（需自己解决惯性滚动、IME 候选框等） |
| **与 DDNet C++ 桥接** | 需写 3 套胶水（Swift C++ 互操作 / JNI / 鸿蒙 NAPI） | 只需 1 套 `dart:ffi` 对接 C ABI | 需对接 Kotlin/Native 与三端宿主 | **零桥接**，直接读写引擎内存 |
| **运行时与内存开销** | **极低**，无额外 VM，不与游戏抢占显存 | 较高（Dart VM + 独立渲染管线与游戏并存） | 极低（无 JS/Dart 引擎，纯原生二进制） | 最低，单渲染上下文 |
| **AI 辅助开发效率** | **极高**（三者均为声明式 UI，模型语料最丰富） | 极高（单套代码，语料丰富） | 中等（新框架，AI 语料相对较少） | 中高（C++ 复杂布局迭代比声明式 UI 慢） |

### 为什么「三端纯原生」在有 AI 时反而最香？

1. **三端声明式心智高度同构**：SwiftUI、Jetpack Compose、ArkUI 都是「状态驱动 + 声明式布局 + 单向数据流」。只要先定好一份 UI 状态契约，让 AI 把一份设计稿/原型同步翻译成三端 View 代码，工作量远没有传统认知中那么大。
2. **彻底规避「双渲染引擎打架」**：DDNet 本身已经带着完整的图形管线（Vulkan / OpenGL ES / Metal）和纹理资源。如果外围再套一个自绘跨端框架（如 Flutter），在「大厅 ↔ 游戏画面」切换、或大厅叠加在实时背景上时，容易遇到 Surface 生命周期冲突、内存翻倍和帧率掉帧问题。
3. **重度列表与输入体验白嫖系统能力**：DDNet 手机端最痛的点就是**上千条服务器列表的高速滚动筛选**、**中文输入法（IME）与键盘顶起**、以及**复杂的设置项表单**。三端原生开箱即得 120Hz 丝滑滚动和完美输入法支持，不需要自己造轮子。

### 落地时的 3 个关键架构决策
无论选 **方案 A（三端原生）** 还是 **方案 B（Flutter）**，成败不在 UI 框架本身，而在**边界怎么切**：

- **严守「薄视图 + 统一 C++ 逻辑层」**： 绝对不要把服务器拉取、Ping 排序、筛选过滤、配置读写（`CConfig`）、皮肤/地图解析写进 Swift/Kotlin/ArkTS。全部下沉到 C++ 层，向外只暴露一层极简的 **C ABI 接口**（输入：用户 Action/Command；输出：序列化后的只读 State 快照，如 JSON/FlatBuffers 或细粒度回调）。三端 UI 只做纯渲染和事件转发，这样 AI 维护三端几乎不会出现逻辑分叉。
- **页面切换与游戏渲染面（Surface）解耦**：
  - **进入游戏前（大厅态）**：只运行轻量级网络/配置模块，甚至不需要拉起完整的游戏高帧率渲染循环，省电且冷启动极快。
  - **进入游戏后（游玩态）**：全屏切到游戏渲染面（iOS `CAMetalLayer` / Android `SurfaceView` / 鸿蒙 `XComponent`），此时触控摇杆、快捷键、HUD、计分板全部走游戏内 UI，保证零输入延迟。
  - **游戏内呼出设置/聊天**：如果设置页也想复用原生 UI，可以直接以半透明原生 Sheet/Modal 覆盖在游戏 Surface 之上，游戏后台继续跑帧，体验非常接近现代手游。
- **提前确认鸿蒙层的引擎底座**： 适配纯血鸿蒙（HarmonyOS NEXT）时，外壳用 ArkUI 只是第一步，**底层游戏引擎本身也要能跑在 OHOS 上**。目前 SDL3 已经完成了 HarmonyOS / OpenHarmony 的官方移植（支持 HarmonyOS 5.0.4 / API 16 及以上）。如果基于新版 DDNet 或迁移到 SDL3，可以直接用 `XComponent` 挂载游戏渲染上下文，再通过 NAPI 把外围状态暴露给 ArkUI。
如果你追求**极致手游质感、最低内存占用，且愿意维护三套轻量 FFI 胶水**，直接上 **SwiftUI + Compose + ArkUI**；如果你想**最快出三端 MVP、只维护一套 UI 和一套 FFI**，选 **Flutter + FlutterOH**（把游戏封装为独立全屏页面/原生宿主，避免用 `PlatformView` 嵌套游戏画面）。

## Turn 2

### 👤 天

所以非游戏画面用竖屏还是原生横屏？我感觉横屏虽然看起来更舒服，但是操作和 UI 设计更难，竖屏反而有优势。
然后，你能帮我写一份比如安卓的 界面来吗？参考？或者说界面 UI 的设计，主要是，服务器列表、好友列表、社区选择，我们手机端的定位是纯观战端，所以设置里面很多东西不太需要，当然也可以保留 毕竟设置还是比较好做 UI 的。使用原生开发哦

### 🤖 哈基米

**坚定选「大厅竖屏 + 进服观战切横屏」**，你的直觉完全正确。既然定位是**纯观战端**，这套组合几乎是移动端的最优解。

### 为什么观战端必须「大厅竖屏」？
纯观战端的使用场景本质上更接近 **B站 / Twitch / 虎牙**，而不是传统手游：

- **单手高频浏览**：找服、搜好友、切社区都是典型的垂直列表信息流。竖屏一屏能展示 7 到 9 条服务器信息，单手大拇指就能完成筛选和点击；横屏一屏只能塞 3 到 4 条，左右留白尴尬，单手根本够不到顶部搜索框。
- **输入法不遮挡**：搜地图名或好友 ID 时，横屏键盘会直接吞掉 70% 的屏幕，几乎盲打；竖屏能一边打字一边实时看到底下的筛选结果。
- **顺滑的旋转心智**：用户已经习惯了「竖屏挑内容 → 点进去自动横屏全屏看画面 → 退出回到竖屏」的交互闭环。
- **平板例外**：在平板或折叠屏展开态上，用 Compose 的 `WindowSizeClass` 自动切为「左侧导航栏 + 右侧列表与详情双栏」即可，手机端锁死竖屏。

### 纯观战端的信息架构设计
因为砍掉了「操作游玩」的包袱，UI 可以极其克制，所有路径都指向一件事：**用最少点击进入观战画面**。

| 底部导航 | 核心职责 | 观战端专属交互细节 |
| --- | --- | --- |
| **服务器** | 选服、搜图、看 Ping | 顶部常驻搜索 + 社区快捷胶囊；卡片展示地图名、人数、延迟色标；点击卡片可展开当前在线玩家，或直接点右侧胶囊「观战」。 |
| **好友** | 追随熟人进度 | **观战端的核心入口**。置顶「正在游玩」分组，直接显示好友所在地图与服务器，右侧放**一键观战**按钮，一步到位。 |
| **社区** | 切换生态圈 | 展示 DDNet、KoG、BlockWorlds 等社区的实时在线人数与服务器数；点击某社区后自动筛好服务器并跳回列表页。 |
| **设置** | 观战画面与功耗 | 剔除键位、摇杆等操作项，只保留观战视角偏好（默认缩放、显示钩子线/名称、帧率上限省电、地图缓存清理）。 |

### Android 原生参考实现（Jetpack Compose + Material 3）
下面是一份**单文件可直接运行和预览**的 Jetpack Compose 参考代码。数据结构（`SpectatorUiState`）已经按「C++ 核心层单向推送只读快照」的思路做了隔离，后续接入 JNI/C ABI 时，只需要把 Mock 数据源换成 `StateFlow` 即可，同时这份结构也非常方便直接让 AI 翻译成 SwiftUI 和 ArkUI。

```kotlin
package com.ddnet.spectator.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// ============================================================================
// 1. 状态契约（未来直接由 C++ 核心层通过 JNI/C ABI 同步）
// ============================================================================

data class ServerItem(
    val address: String,
    val name: String,
    val mapName: String,
    val gameType: String,
    val communityId: String,
    val pingMs: Int,
    val players: Int,
    val maxPlayers: Int,
    val isFavorite: Boolean = false,
    val onlinePlayerNames: List<String> = emptyList()
)

data class FriendItem(
    val name: String,
    val clan: String,
    val isOnline: Boolean,
    val serverAddress: String? = null,
    val serverName: String? = null,
    val mapName: String? = null
)

data class CommunityItem(
    val id: String,
    val name: String,
    val description: String,
    val onlinePlayers: Int,
    val serverCount: Int
)

data class SpectatorSettings(
    val highRefreshRate: Boolean = false, // 默认 60Hz 省电，可开 120Hz
    val showPlayerNames: Boolean = true,
    val showHookLines: Boolean = true,
    val autoFollowActivePlayer: Boolean = true,
    val mapCacheSizeMb: Int = 142
)

enum class MainTab(val label: String, val icon: ImageVector) {
    Servers("服务器", Icons.Rounded.Dns),
    Friends("好友", Icons.Rounded.People),
    Communities("社区", Icons.Rounded.Public),
    Settings("设置", Icons.Rounded.Tune)
}

// ============================================================================
// 2. 克制的深色主题 Token
// ============================================================================

private val SpectatorDarkColors = darkColorScheme(
    primary = Color(0xFF7FA6C9),        // 低饱和灰蓝主色
    onPrimary = Color(0xFF0E1B26),
    primaryContainer = Color(0xFF233445),
    onPrimaryContainer = Color(0xFFD5E6F7),
    background = Color(0xFF111316),     // 深炭灰底色
    surface = Color(0xFF181B20),        // 卡片底色
    surfaceVariant = Color(0xFF22262E), // 次级容器
    onBackground = Color(0xFFE6E8EC),
    onSurface = Color(0xFFE6E8EC),
    onSurfaceVariant = Color(0xFF9AA1AE),
    outlineVariant = Color(0xFF2A2F38)
)

private val PingGood = Color(0xFF6BBF8A)
private val PingMedium = Color(0xFFD9A760)
private val PingBad = Color(0xFFC96B6B)

// ============================================================================
// 3. 主框架入口
// ============================================================================

@Composable
fun DDNetSpectatorApp(
    onEnterSpectate: (serverAddress: String, followPlayer: String?) -> Unit = { _, _ -> }
) {
    // 模拟从 C++ 层拉取的数据
    val communities = remember { mockCommunities() }
    val servers = remember { mockServers() }
    val friends = remember { mockFriends() }

    var currentTab by remember { mutableStateOf(MainTab.Servers) }
    var selectedCommunityId by remember { mutableStateOf("all") }
    var settings by remember { mutableStateOf(SpectatorSettings()) }

    MaterialTheme(colorScheme = SpectatorDarkColors) {
        Scaffold(
            containerColor = MaterialTheme.colorScheme.background,
            bottomBar = {
                NavigationBar(
                    containerColor = MaterialTheme.colorScheme.surface,
                    tonalElevation = 0.dp
                ) {
                    MainTab.entries.forEach { tab ->
                        NavigationBarItem(
                            selected = currentTab == tab,
                            onClick = { currentTab = tab },
                            icon = { Icon(tab.icon, contentDescription = tab.label) },
                            label = { Text(tab.label, fontSize = 11.sp) }
                        )
                    }
                }
            }
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(innerPadding)
            ) {
                when (currentTab) {
                    MainTab.Servers -> ServerListScreen(
                        servers = servers,
                        communities = communities,
                        selectedCommunityId = selectedCommunityId,
                        onSelectCommunity = { selectedCommunityId = it },
                        onSpectate = { addr -> onEnterSpectate(addr, null) }
                    )
                    MainTab.Friends -> FriendsScreen(
                        friends = friends,
                        onSpectateFriend = { addr, name -> onEnterSpectate(addr, name) }
                    )
                    MainTab.Communities -> CommunityScreen(
                        communities = communities,
                        selectedCommunityId = selectedCommunityId,
                        onPickCommunity = { id ->
                            selectedCommunityId = id
                            currentTab = MainTab.Servers
                        }
                    )
                    MainTab.Settings -> SettingsScreen(
                        settings = settings,
                        onUpdate = { settings = it }
                    )
                }
            }
        }
    }
}

// ============================================================================
// 4. 服务器列表页（竖屏单手高频浏览）
// ============================================================================

@Composable
private fun ServerListScreen(
    servers: List<ServerItem>,
    communities: List<CommunityItem>,
    selectedCommunityId: String,
    onSelectCommunity: (String) -> Unit,
    onSpectate: (String) -> Unit
) {
    var query by remember { mutableStateOf("") }
    var onlyNonEmpty by remember { mutableStateOf(true) }
    var expandedAddress by remember { mutableStateOf<String?>(null) }

    val filtered = remember(servers, selectedCommunityId, query, onlyNonEmpty) {
        servers.filter { s ->
            (selectedCommunityId == "all" || s.communityId == selectedCommunityId) &&
            (!onlyNonEmpty || s.players > 0) &&
            (query.isBlank() ||
                s.name.contains(query, ignoreCase = true) ||
                s.mapName.contains(query, ignoreCase = true))
        }.sortedBy { it.pingMs }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        // 顶部紧凑搜索栏
        OutlinedTextField(
            value = query,
            onValueChange = { query = it },
            placeholder = { Text("搜索服务器或地图名…", fontSize = 14.sp) },
            leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
            trailingIcon = {
                if (query.isNotEmpty()) {
                    IconButton(onClick = { query = "" }) {
                        Icon(Icons.Rounded.Close, contentDescription = "清除")
                    }
                }
            },
            singleLine = true,
            shape = CircleShape,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp)
        )

        // 横向社区切换胶囊 + 快捷过滤
        LazyRow(
            contentPadding = PaddingValues(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(bottom = 8.dp)
        ) {
            item {
                FilterChip(
                    selected = onlyNonEmpty,
                    onClick = { onlyNonEmpty = !onlyNonEmpty },
                    label = { Text("仅看有人") },
                    leadingIcon = if (onlyNonEmpty) {
                        { Icon(Icons.Rounded.Check, null, Modifier.size(16.dp)) }
                    } else null
                )
            }
            item {
                FilterChip(
                    selected = selectedCommunityId == "all",
                    onClick = { onSelectCommunity("all") },
                    label = { Text("全部社区") }
                )
            }
            items(communities) { c ->
                FilterChip(
                    selected = selectedCommunityId == c.id,
                    onClick = { onSelectCommunity(c.id) },
                    label = { Text(c.name) }
                )
            }
        }

        // 服务器列表
        LazyColumn(
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            items(filtered, key = { it.address }) { server ->
                ServerCard(
                    server = server,
                    expanded = expandedAddress == server.address,
                    onToggleExpand = {
                        expandedAddress = if (expandedAddress == server.address) null else server.address
                    },
                    onSpectate = { onSpectate(server.address) }
                )
            }
        }
    }
}

@Composable
private fun ServerCard(
    server: ServerItem,
    expanded: Boolean,
    onToggleExpand: () -> Unit,
    onSpectate: () -> Unit
) {
    val pingColor = when {
        server.pingMs < 60 -> PingGood
        server.pingMs < 150 -> PingMedium
        else -> PingBad
    }

    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .clickable(onClick = onToggleExpand)
    ) {
        Column(modifier = Modifier.padding(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = server.name,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Spacer(Modifier.height(4.dp))
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        TagPill(server.mapName)
                        Text(
                            text = "${server.players}/${server.maxPlayers}",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Text(
                            text = "${server.pingMs}ms",
                            style = MaterialTheme.typography.labelMedium,
                            color = pingColor,
                            fontWeight = FontWeight.Medium
                        )
                    }
                }

                Spacer(Modifier.width(10.dp))

                FilledTonalButton(
                    onClick = onSpectate,
                    shape = CircleShape,
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 0.dp),
                    modifier = Modifier.height(34.dp)
                ) {
                    Icon(Icons.Rounded.Visibility, null, Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("观战", fontSize = 13.sp)
                }
            }

            // 点击卡片展开在线玩家预览（免进服即可确认想看的人在不在）
            AnimatedVisibility(visible = expanded && server.onlinePlayerNames.isNotEmpty()) {
                Column(modifier = Modifier.padding(top = 10.dp)) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    Spacer(Modifier.height(8.dp))
                    Text(
                        text = "在线玩家：${server.onlinePlayerNames.joinToString(" · ")}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
}

// ============================================================================
// 5. 好友列表页（一键追随观战）
// ============================================================================

@Composable
private fun FriendsScreen(
    friends: List<FriendItem>,
    onSpectateFriend: (serverAddress: String, playerName: String) -> Unit
) {
    val online = remember(friends) { friends.filter { it.isOnline } }
    val offline = remember(friends) { friends.filterNot { it.isOnline } }

    LazyColumn(
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        item {
            SectionHeader("正在游玩 (${online.size})")
        }
        items(online, key = { it.name }) { friend ->
            Surface(
                shape = RoundedCornerShape(16.dp),
                color = MaterialTheme.colorScheme.surface
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    // 在线状态点
                    Box(
                        modifier = Modifier
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(PingGood)
                    )
                    Spacer(Modifier.width(12.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = friend.name,
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold
                            )
                            if (friend.clan.isNotEmpty()) {
                                Spacer(Modifier.width(6.dp))
                                Text(
                                    text = friend.clan,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = "${friend.mapName ?: "-"} · ${friend.serverName ?: ""}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    if (friend.serverAddress != null) {
                        Button(
                            onClick = { onSpectateFriend(friend.serverAddress, friend.name) },
                            shape = CircleShape,
                            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 0.dp),
                            modifier = Modifier.height(34.dp)
                        ) {
                            Text("观战", fontSize = 13.sp)
                        }
                    }
                }
            }
        }

        if (offline.isNotEmpty()) {
            item {
                Spacer(Modifier.height(6.dp))
                SectionHeader("离线 (${offline.size})")
            }
            items(offline, key = { it.name }) { friend ->
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = MaterialTheme.colorScheme.surface.copy(alpha = 0.6f)
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .clip(CircleShape)
                                .background(MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.4f))
                        )
                        Spacer(Modifier.width(12.dp))
                        Text(
                            text = friend.name,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }
        }
    }
}

// ============================================================================
// 6. 社区选择页
// ============================================================================

@Composable
private fun CommunityScreen(
    communities: List<CommunityItem>,
    selectedCommunityId: String,
    onPickCommunity: (String) -> Unit
) {
    LazyColumn(
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        item { SectionHeader("选择社区") }
        items(communities, key = { it.id }) { item ->
            val isSelected = item.id == selectedCommunityId
            Surface(
                shape = RoundedCornerShape(16.dp),
                color = if (isSelected) MaterialTheme.colorScheme.primaryContainer
                        else MaterialTheme.colorScheme.surface,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .clickable { onPickCommunity(item.id) }
            ) {
                Row(
                    modifier = Modifier.padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = item.name,
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.SemiBold
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = item.description,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Spacer(Modifier.height(8.dp))
                        Text(
                            text = "${item.onlinePlayers} 人在线 · ${item.serverCount} 台服务器",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }
                    Icon(
                        Icons.Rounded.ChevronRight,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        }
    }
}

// ============================================================================
// 7. 精简设置页（聚焦观战体验与能耗）
// ============================================================================

@Composable
private fun SettingsScreen(
    settings: SpectatorSettings,
    onUpdate: (SpectatorSettings) -> Unit
) {
    LazyColumn(
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        item { SectionHeader("观战画面") }
        item {
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surface) {
                Column {
                    SettingSwitchRow(
                        title = "高帧率渲染 (120Hz)",
                        subtitle = "关闭可显著降低发热与耗电",
                        checked = settings.highRefreshRate,
                        onCheckedChange = { onUpdate(settings.copy(highRefreshRate = it)) }
                    )
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    SettingSwitchRow(
                        title = "显示玩家昵称",
                        subtitle = "在角色头顶显示 ID 与战队",
                        checked = settings.showPlayerNames,
                        onCheckedChange = { onUpdate(settings.copy(showPlayerNames = it)) }
                    )
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    SettingSwitchRow(
                        title = "显示钩子辅助线",
                        subtitle = "观战高难度图时更易看清出钩角度",
                        checked = settings.showHookLines,
                        onCheckedChange = { onUpdate(settings.copy(showHookLines = it)) }
                    )
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    SettingSwitchRow(
                        title = "进服自动跟随活跃玩家",
                        subtitle = "若从好友页进入则优先锁定该好友",
                        checked = settings.autoFollowActivePlayer,
                        onCheckedChange = { onUpdate(settings.copy(autoFollowActivePlayer = it)) }
                    )
                }
            }
        }

        item { SectionHeader("存储与引擎") }
        item {
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surface) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onUpdate(settings.copy(mapCacheSizeMb = 0)) }
                        .padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("清理地图缓存", style = MaterialTheme.typography.bodyLarge)
                        Text(
                            "当前已占用 ${settings.mapCacheSizeMb} MB",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Text(
                        "清理",
                        color = MaterialTheme.colorScheme.primary,
                        style = MaterialTheme.typography.labelLarge
                    )
                }
            }
        }
    }
}

// ============================================================================
// 8. 通用小组件与 Mock 数据
// ============================================================================

@Composable
private fun SectionHeader(title: String) {
    Text(
        text = title,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 4.dp, bottom = 2.dp)
    )
}

@Composable
private fun TagPill(text: String) {
    Text(
        text = text,
        fontSize = 11.sp,
        color = MaterialTheme.colorScheme.onSurface,
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .padding(horizontal = 6.dp, vertical = 2.dp)
    )
}

@Composable
private fun SettingSwitchRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onCheckedChange(!checked) }
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            Text(
                subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

private fun mockCommunities() = listOf(
    CommunityItem("ddnet", "DDNet", "官方合作跑图主社区，涵盖 Novice 到 Insane 全难度", 4280, 312),
    CommunityItem("kog", "KoG (Gores)", "极限钩子与防冻图专精社区", 620, 48),
    CommunityItem("block", "BlockWorlds", "经典对抗与挡路娱乐玩法", 190, 24)
)

private fun mockServers() = listOf(
    ServerItem("cn1.ddnet.org:8303", "DDNet CHN - Brutal #1", "Adrenaline 4", "DDraceNetwork", "ddnet", 28, 18, 64, true, listOf("Nameless", "Kuro", "Sora", "Mika")),
    ServerItem("cn2.ddnet.org:8305", "DDNet CHN - Moderate #3", "Multeasymap", "DDraceNetwork", "ddnet", 34, 42, 64, false, listOf("Tee01", "Fox", "Lumen")),
    ServerItem("sg1.kog.tw:8301", "KoG Singapore - Hard", "Gores_Pro_2", "Gores", "kog", 72, 11, 32, false, listOf("Zero", "Vex")),
    ServerItem("eu1.ddnet.org:8310", "DDNet GER - Insane", "Aip-Gores", "DDraceNetwork", "ddnet", 185, 6, 64, false, listOf("Hans", "Otto"))
)

private fun mockFriends() = listOf(
    FriendItem("Kuro", "Qm", true, "cn1.ddnet.org:8303", "DDNet CHN - Brutal #1", "Adrenaline 4"),
    FriendItem("Sora", "", true, "sg1.kog.tw:8301", "KoG Singapore - Hard", "Gores_Pro_2"),
    FriendItem("Lumen", "DD", false)
)

@Preview(showBackground = true, widthDp = 390, heightDp = 844)
@Composable
private fun PreviewDDNetSpectatorApp() {
    DDNetSpectatorApp()
}

```

### 落地时的两个关键细节

1. **`onEnterSpectate(serverAddress, followPlayer)` 的旋转切换**：点击「观战」后，不要在同一个竖屏 Activity 里强行旋转，直接跳转到一个声明了 `android:screenOrientation="sensorLandscape"` 的独立 `GameSpectateActivity`（内部挂载游戏渲染 Surface）。退出观战时 `finish()` 回来，大厅天然保持竖屏状态和滚动位置，不会触发配置变更重绘。
2. **好友页的「一键锁定视角」**：传给底层 C++ 的不只是 `serverAddress`，还可以附带 `followPlayer` 参数；进服连接成功、收到第一帧玩家列表后，客户端自动把观战视角切到该好友身上，体验会非常顺手。

## Turn 3

### 👤 天

详细梳理把 DDNet 的 C++ 游戏画面接入鸿蒙 NEXT（ArkUI + XComponent + SDL3 + NAPI）的工程集成方案和主要坑点。

### 🤖 哈基米

把 DDNet 接入鸿蒙 NEXT（HarmonyOS 5+ / OpenHarmony API 16+）的「ArkUI 竖屏大厅 + XComponent 横屏观战」混合架构，核心难点不在画图，而在**解耦 SDL3 默认的全应用接管模式**，以及打通 **musl 工具链、NAPI 跨线程同步与 Vulkan Surface 生命周期**。

### 一、 架构拓扑：打破 SDL3 的默认接管
SDL3 官方的 HarmonyOS 移植默认面向纯游戏单页应用：启动时 `libSDL3.so` 会通过 NAPI 对 `EntryAbility` 进行方法劫持（monkey-patch），强制加载仅包含单个 `XComponent` 的 `pages/Index`，随后在 `OnSurfaceCreated` 中加载 `libmain.so` 并拉起 `SDL_main` 线程。
这种默认模式会直接吞掉你的 ArkUI 大厅。在「竖屏大厅 + 横屏观战」定位下，推荐采用**双 `UIAbility` 隔离架构**：

- **`LobbyAbility`（竖屏，纯 ArkUI + 轻量 C++ 核心）**：
  - 在 `module.json5` 中锁定 `orientation: "portrait"`。
  - 只加载你拆分出的无渲染核心库 `libddnet_core.so`（负责拉取服务器列表、测 Ping、好友状态与 `CConfig` 读写），通过 NAPI 向 ArkUI 推送数据。
  - 冷启动不初始化图形上下文、不拉起高帧率循环，省电且秒开。
- **`SpectateAbility`（横屏，SDL3 + XComponent + DDNet 渲染引擎）**：
  - 在 `module.json5` 中设置 `orientation: "auto_rotation_landscape"`，由 `LobbyAbility` 通过 `context.startAbility(want)` 拉起，并将 `serverAddress` 和 `followPlayer` 放进 `want.parameters`。
  - 内部挂载全屏 `XComponent`（`type: XComponentType.SURFACE`），并在 `onWindowStageCreate` 中调用 `setWindowSystemBarEnable([])` 进入沉浸式全屏。
  - 只有进入此 Ability 时才激活 SDL3 与 DDNet 渲染管线；退出观战直接 `terminateSelf()` 返回竖屏大厅，避免单页内旋转触发 ArkUI 布局重建。

> 如果坚持单 `UIAbility` + `Navigation` 路由切换，就必须裁剪 SDL3 源码中的 `SDL_openharmony.c`，移除其对 `onWindowStageCreate` 的劫持，改为手动把观战页的 `OH_NativeXComponent` 句柄注入给 SDL3。

### 二、 工程结构与 CMake / NDK 构建流水线
鸿蒙原生工程由 DevEco Studio（Hvigor + CMake）驱动，底层是 **LLVM Clang + `musl` libc**（而非 Android 的 Bionic 或桌面 Linux 的 glibc）。

```plaintext
entry/src/main/
├── ets/
│   ├── entryability/
│   │   ├── LobbyAbility.ets        # 竖屏大厅入口
│   │   └── SpectateAbility.ets     # 横屏观战入口（传参 + 沉浸式全屏）
│   └── pages/
│       ├── LobbyPage.ets           # ArkUI 服务器/好友/社区/设置
│       └── SpectatePage.ets        # XComponent 渲染面 + 极简观战浮层
└── cpp/
    ├── CMakeLists.txt              # 顶层构建脚本
    ├── napi_lobby_bridge.cpp       # 大厅态 NAPI 接口 + tsfn 异步回调
    ├── napi_spectate_bridge.cpp    # XComponent 回调注册 + 进服参数传递
    └── third_party/                # DDNet 源码 + SDL3 + 交叉编译依赖

```
**CMake 关键配置点**：

1. **产物必须是动态库**：鸿蒙原生入口不能编译为可执行文件，DDNet 主引擎必须通过 `add_library(main SHARED ...)` 编译为 `libmain.so`（或自定义名称由 NAPI 显式加载）。
2. **裁剪无关图形后端**：编译 SDL3 和 DDNet 时关闭 X11、Wayland 等桌面后端，仅保留 OpenGL ES 3.0 与 Vulkan 后端。
3. **Vulkan 平台宏与防符号冲突**：启用 Vulkan 时需在 CMake 中定义 `-DVK_USE_PLATFORM_OHOS=1` 并链接 `libace_ndk.z.so`、`libnative_window.so`。**注意**：如果 DDNet/SDL3 在运行时通过 `dlopen("libvulkan.so")` 动态加载 Vulkan 函数指针，**不要**在 `target_link_libraries` 中静态/直接链接 `libvulkan.so`，否则会触发符号冲突。

### 三、 核心桥接链路（ArkUI ↔ NAPI ↔ XComponent）

#### 1. 大厅层：NAPI 跨线程状态推送（`napi_threadsafe_function`）
DDNet 的服务器列表刷新与 Ping 探测运行在 C++ 后台网络线程，而 **NAPI 严禁在非 JS 主线程调用 `napi_*` 接口**。正确做法是：

- ArkUI 启动时调用 `lobbyNative.subscribeState(callback)`，C++ 层用 `napi_create_threadsafe_function` 把该 JS 回调包装成线程安全函数（`tsfn`）。
- C++ 侧每当服务器列表变更（建议节流到 200ms 一次），将只读快照序列化为紧凑 JSON 或 `ArrayBuffer`，通过 `napi_call_threadsafe_function` 投递回 ArkTS 主线程，触发 `@State` / `@ObservedV2` 局部刷新。

#### 2. 观战层：XComponent 与渲染面绑定
在 `SpectatePage.ets` 中挂载 `XComponent`：

```typescript
Stack() {
  XComponent({
    id: 'ddnet_spectate_surface',
    type: XComponentType.SURFACE,
    libraryname: 'ddnet_spectate'
  })
    .width('100%')
    .height('100%')
    .onLoad(() => {
      // 通知 C++ 层开始连接 want 传入的服务器与目标好友
    })

  // 顶部极简透明浮层：退出按钮、当前跟随玩家名、切换观战对象
  SpectateOverlayHud()
}

```
C++ 侧在模块 `Init` 中从 `exports` 取出 `OH_NATIVE_XCOMPONENT_OBJ`，注册 `OnSurfaceCreated`、`OnSurfaceChanged`、`OnSurfaceDestroyed` 和 `DispatchTouchEvent` 四个核心回调。在 `OnSurfaceCreated` 中拿到 `OHNativeWindow*` 后，即可直接交给 SDL3 窗口系统，或直接通过 `vkCreateSurfaceOHOS` 创建 `VkSurfaceKHR`。

### 四、 实战五大核心坑点与解法

| 坑点 | 根因说明 | 工程解法 |
| --- | --- | --- |
| **1. 退出观战导致整个 App 闪退** | SDL3 在鸿蒙的传统 `SDL_main` 模式下，只要 `SDL_main()` 函数返回，SDL 就会直接调用 `exit()` 终止进程，系统会判定为崩溃。 | **方案 A**：将 DDNet 主循环改造为 SDL3 的 **Main Callbacks 模式**（`SDL_AppInit` / `SDL_AppIterate` / `SDL_AppQuit`），由 `XComponent` 的 `OnFrame` 驱动帧更新。 **方案 B**：保持独立线程，但退出观战时只做 `Disconnect()` 并挂起渲染线程、销毁 Surface，绝不从 `SDL_main` 返回。 |
| **2. `fopen()` 读不到内置 `data/` 资源** | 鸿蒙应用打包后，资源位于 HAP 包的 `rawfile` 中。SDL3 在鸿蒙上 `SDL_GetBasePath()` 返回的是虚拟协议 `"assets://"`，标准 C 的 `fopen()` 完全不认这个路径。 | **推荐解法**：App 首次启动（或版本号变更）时，由 ArkTS/C++ 通过 `OH_ResourceManager` 将 `rawfile/data` 解压同步到应用沙箱目录 `context.filesDir`，然后把该真实路径传给 DDNet 的 `CStorage`，零侵入兼容现有资源加载代码；或者把 `io_open` 底层替换为 `SDL_IOFromFile`。 |
| **3. 第三方 C/C++ 与 Rust 依赖交叉编译踩坑** | OpenHarmony NDK 使用 `musl libc`，部分 Linux 宏判断（如 `defined(__linux__) && !defined(__ANDROID__)`）会误把鸿蒙当成桌面 glibc 环境。 | 在 CMake 中显式识别 `OHOS` 宏（`__OHOS__`）。纯 C 库（`zlib`/`libpng`/`freetype`/`sqlite3`/`curl`/`openssl`）优先用鸿蒙社区维护的 `lycium` 或统一传入 `ohos.toolchain.cmake` 编译静态库 `.a`。若 DDNet 启用了 Rust 组件，需配置 `aarch64-unknown-linux-ohos` target 并指定鸿蒙 NDK linker。 |
| **4. 折叠屏展开 / 异形屏切换触发 Vulkan 报错** | 横竖屏切换、分屏或折叠屏展开会触发 `OnSurfaceChanged`，此时底层 `OHNativeWindow` 分辨率变化，旧 Swapchain 立即失效。 | 在 `OnSurfaceChanged` 回调中加锁通知渲染线程标记 Swapchain 脏状态（或捕获 `VK_ERROR_OUT_OF_DATE_KHR`），执行 `vkDeviceWaitIdle` 后重建 Swapchain，并同步更新 `OH_NativeXComponent` 的避让区（挖孔屏 SafeArea）给游戏内 HUD。 |
| **5. 切后台被冻结导致断线与黑屏** | 鸿蒙对后台进程的资源回收比 Android 更严格，切后台后 Surface 可能被回收，且 UDP 心跳中断。 | 在 `OnSurfaceDestroyed` 中**必须同步等待渲染线程停止提交帧**后再返回（否则 GPU 访问已销毁的 `OHNativeWindow` 会直接 native crash）；在 `onForeground` 恢复 Surface 后，检查客户端网络状态，若已超时则自动触发静默重连并重新锁定原观战目标。 |

## Turn 4

### 👤 天

是否将 ddnet 直接做单独的仓库？手机端。并且提炼出精简的仅手机端需要的功能？

### 🤖 哈基米

**强烈建议建独立的移动端仓库，但不要直接把 DDNet 源码删改成「硬魔改分支」。**
最佳实践是 **「独立移动端主仓 + DDNet 引擎 Submodule + CMake 编译级裁剪」**：手机端外壳、桥接层和精简构建脚本放在独立新仓，DDNet 本身只作为只读（或极少补丁的）子模块引入，通过自定义 CMake Target 只编入观战所需文件。

### 为什么不建议直接删文件做「精简硬分叉」？
DDNet 上游迭代非常活跃，哪怕是纯观战端，也强依赖上游的**网络协议变更、新地图实体/图块渲染（Entities/Tiles）、社区列表 API 变动和安全修复**。

- 如果直接在硬分叉里删掉一半目录、大改引擎内部结构，半年后拉一次 `upstream/master` 就会满屏冲突，基本丧失同步能力。
- 而把三端原生代码与 C++ 桥接层放在独立主仓、通过 CMake 裁剪 DDNet 子模块，既能享受到**极小的包体积、极快的编译速度和干净的 AI 上下文**，又能低成本跟进上游更新。

### 推荐的独立仓库目录结构

```plaintext
ddnet-mobile-spectator/
├── apps/
│   ├── android/                 # Kotlin + Jetpack Compose + JNI
│   ├── ios/                     # Swift + SwiftUI + C++ Interop
│   └── harmony/                 # ArkTS + ArkUI + NAPI + XComponent
├── bridge/                      # 唯一面向三端的稳定 C ABI 边界
│   ├── include/spectator_api.h  # 纯 C 头文件（状态快照、进服、切视角、配置）
│   └── src/                     # 包装 DDNet 内部对象，隔离上游 API 变动
├── cmake/
│   └── ddnet_spectator.cmake    # 裁剪规则：只编译观战必需的 .cpp，产出静态/动态库
├── patches/                     # 极少量必须侵入 DDNet 源码的补丁（如鸿蒙宏、CMenus 桩）
└── third_party/
    └── ddnet/                   # Git Submodule（指向官方或你的轻量 fork）

```
这种结构对 AI 辅助开发也非常友好：日常迭代 UI 和桥接逻辑时，AI 只需要看 `apps/` 和 `bridge/`，完全不会被 DDNet 几十万行桌面端历史代码污染上下文。

### 纯观战端裁剪清单：能砍什么 vs 必须留什么

| 分类 | 模块 / 目录 | 处理建议 | 原因说明 |
| --- | --- | --- | --- |
| **直接砍掉** | `src/game/server/` & `src/engine/server/` | **完全剔除** | 纯观战端不需要本地开服或内嵌服务端。 |
| **直接砍掉** | `src/game/editor/` | **完全剔除** | 地图编辑器代码量极大且强依赖桌面交互，砍掉可大幅缩减体积与编译时间。 |
| **直接砍掉** | `src/tools/` & `src/test/` | **完全剔除** | 命令行工具与单元测试，移动端构建不需要。 |
| **直接砍掉** | 视频录制（`FFmpeg` / `libav` 依赖） | **编译选项关闭** | 移动端集成 FFmpeg 体积暴涨且交叉编译极痛，直接用系统录屏即可。 |
| **直接砍掉** | 桌面端大厅 UI（`menus_browser.cpp`、`menus_settings.cpp` 等） | **替换为极简 Stub（空桩）** | 大厅和设置已交由三端原生 UI 实现；注意 `CGameClient` 内多处会查询 `m_Menus.IsActive()`，保留一个极简接口桩比到处改业务代码干净得多。 |
| **按需裁剪** | `demo` 录制与回放 UI、Dummy 控制、本地 Bot/输入绑定 | **精简或关闭** | 观战端不需要发操作指令，仅保留视角缩放、自由拖拽、切换跟随玩家（`spectate <id>`）与聊天/计分板读取。 |
| **必须保留** | `src/engine/client/serverbrowser*`、`friends`、`http`、`storage` | **完整保留** | 拉取社区/服务器列表、测 Ping、好友在线匹配、自动下载社区地图全靠它们。 |
| **必须保留** | `src/game/client/render*`、`maplayers`、`skins`、`particles`、`graphics` | **完整保留** | 观战必须完整渲染任意地图图层、皮肤、钩子、激光和粒子特效。 |
| **必须保留** | `src/game/collision` 与快照插值（`prediction` 部分） | **谨慎保留** | 即使不操作，平滑插值、钩子/激光碰撞表现和实体图层仍依赖碰撞与基础世界状态，强行删减极易引发观战画面瞬移或花屏。 |

### 推进顺序建议

1. **先跑通无头核心库（`libddnet_spectator_core`）**：在独立仓里写好 `cmake/ddnet_spectator.cmake`，先在桌面端（Windows/macOS）把「拉取社区 + 服务器列表 + 测 Ping + 好友状态」编译成一个独立的静态库并通过一个 50 行的命令行测试程序跑通。
2. **再接渲染面与 `CMenus` 替换**：把 `game/client` 渲染链路编进去，用空桩替换桌面菜单，验证「给定一个 `serverAddress` 和 `followPlayer`，直接进服全屏观战」的最小闭环。
3. **最后分别挂载三端原生外壳**：此时 `bridge/include/spectator_api.h` 已经稳定，Android、iOS、鸿蒙三端可以完全并行推进。

## Turn 5

### 👤 天

现在问题是，我想从 ddnet 官方仓库 fork 但是 其 sdl3 没有升级到 3 还是 2 。我自己的 QmClient 项目 倒是 sdl3

### 🤖 哈基米

**首选「官方 DDNet Fork + 抽取 `QmClient` 的 SDL3 迁移层」作为独立基础分支**；如果 `QmClient` 本身在引擎核心层与桌面端 UI 耦合很低，次选才是直接以 `QmClient` 做 Submodule。**不建议在鸿蒙场景下用 `sdl2-compat` 套壳硬撑。**

### 三条路线的核心权衡

| 方案 | 同步官方上游难度 | 鸿蒙 NEXT 适配度 | 额外工作量 | 核心利弊 |
| --- | --- | --- | --- | --- |
| **A. 官方 Fork + 抽离 `QmClient` 的 SDL3 补丁（推荐）** | **最低** | **极佳**（原生 SDL3） | 低（一次性抽取） | 底座最干净，不含任何桌面端自定义 UI/编辑器包袱，后续跟进官方协议与新地图实体几乎无冲突。 |
| **B. 直接 Submodule `QmClient` + CMake 裁剪** | 中（受桌面端特性拖累） | **极佳**（原生 SDL3） | **最低**（开箱即用） | 能顺手白嫖 `QmClient` 已做好的 Vulkan/渲染管线与字体缓存优化，但若 `CGameClient` 里混入了桌面端自定义组件状态，裁剪和升级会变重。 |
| **C. 官方 SDL2 + `sdl2-compat` 桥接 SDL3** | 最低 | **较差** | 极低 | 零侵入上游代码，但鸿蒙 `XComponent` 生命周期与 SDL3 Main Callbacks 隔了一层兼容壳，处理 Surface 重建和退后台极易踩坑。 |

### 如何判断是否该直接用 `QmClient` 还是抽补丁？
做一个快速边界检查就能定下来：看 `QmClient` 里 **SDL3 改动** 和 **自定义 UI/功能改动** 的交集有多大。

- **选方案 A（抽补丁到官方 Fork）**：如果 `QmClient` 的桌面端改版深入动过 `CGameClient`、`CRenderTools` 或 `CConfig` 变量表，直接拿它做手机端会背上大量用不到的历史状态。此时从官方 `ddnet/master` 拉一个干净分支（例如 `ddnet-sdl3-base`），把 `QmClient` 里仅涉及 SDL3 的文件抽过去即可。
- **选方案 B（直接复用 `QmClient`）**：如果 `QmClient` 的底层引擎优化（如 Vulkan 呈现、文本/图层渲染、帧率稳定）本身就是你手机观战端也想要的能力，且桌面 UI 已经隔离在独立目录里，那直接让手机主仓以 Submodule 指向 `QmClient`，再用 `ddnet_spectator.cmake` 剔除桌面 UI 目录，反而省去两套引擎各修一遍 Bug 的成本。

### 方案 A 的无痛抽取路径（10 分钟理清边界）
DDNet 对 SDL 的依赖高度集中在引擎层，纯观战端真正需要从 `QmClient` 迁到官方 Fork 的 SDL3 改动通常只落在以下几处：

1. **构建与依赖层**：`CMakeLists.txt` 及 `cmake/` 下的 SDL3 查找与链接配置。
2. **图形与窗口后端**：`src/engine/client/backend_sdl.cpp`（窗口创建、Surface/Vulkan/GLES 上下文、DPI 缩放与高刷适配）。
3. **事件与输入层**：`src/engine/client/input.cpp`（SDL3 事件结构、触控/手势事件映射；观战端不需要复杂键盘绑定和桌面 IME 候选框）。
4. **音频子系统**：`src/engine/client/sound.cpp`（SDL2 回调切到 SDL3 `SDL_AudioStream` 的部分）。
操作上可以在官方 Fork 中建一条长期维护的 `sdl3-core` 分支，只放上述引擎层迁移代码，**绝不混入移动端 UI 或业务裁剪逻辑**；上游 `ddnet/master` 更新时，只需定期 `rebase` 或 `merge` 这条纯引擎分支，手机主仓的 Submodule 指针跟着前移即可。

---

*Exported from [Voyager](https://github.com/voyager-crew/voyager)*
*Generated on December 6, 2026 at 01:48 PM*