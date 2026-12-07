# DDNet Mobile

DDNet Mobile 是面向 DDraceNetwork 的手机观战端。1.0 以 Android 为首发平台，HarmonyOS 跟随对齐，iOS 放到 1.1。

- 不做客户端对战，只做观战与回放。
- 不改服务端协议，官方 DDNet 服务器可直接连接。
- 原生 UI 规范：Android Material 3、HarmonyOS Design、iOS Apple HIG。
- 作者：DYL。

## 当前能力

- 竖屏大厅：服务器、好友、回放、管理、设置五个入口（社区筛选并入服务器页）。
- 服务器：master 列表、搜索、Ping、社区/仅看有人/按 Ping 排序、收藏与最近观战。
- 观战：横屏 SDL 渲染、单指拖动/双指缩放、计分板、投票、实体层、聊天、原生 ESC 菜单。
- 回放：自动录制目录、手动导入、控制条（暂停、进度、倍速、关闭）。
- RCON：IP:Port + 控制台密码，玩家列表、踢/封/禁言/移入观战、命令与日志、重连。
- 设置：身份、主题、帧率/垂直同步、语言、皮肤来源、观战画面开关、自动录制。

## 1.0 路线图

- [ ] 信息架构：删除独立社区 Tab，社区筛选并入服务器页；服务器卡片点击直接进服；新增独立管理 Tab。
- [ ] 服务器：手动直连 `IP:Port`、收藏/最近观战；12–15 秒连接硬超时与「重试 / 返回大厅」。
- [ ] 好友：按名字/ID 全局搜索；无外框 Tee Hero（默认 `default` 兜底）；跟随进服、置顶、复制 ID；离线走 ddstats.tw。
- [ ] 回放：自动录制开关与保留上限；`.demo` 文件关联；控制条补齐方向键、前后 N 秒、切换视角。
- [ ] 管理台：竖屏纯管理 + 「查看实时画面」；玩家皮肤、聊天台复用。
- [ ] 设置：M3 配色、全量语言、Vulkan/GLES、FPS、皮肤来源（含 ddstats.tw，0.6 优先）、观战画面、音量、存储清理。
- [ ] 资源：贴图/音效导入 + ddrace.cn Workshop（WebP 预览、PNG/音效按需下载、哈希校验）。
- [ ] 横屏增强：SafeArea、拖动取景、聊天框滚动、快捷浮层（FPS/静音/聊天/禅模式）、WakeLock。
- [ ] 更新：GitHub Releases + 镜像源 + 系统代理，整包更新（不做 `.so` 分离热更）。

详细 TODO、配置映射与参考实现见 `AGENTS.md` 的「移动端 1.0 路线图」。

## 参考

- 客户端参考：`E:\Coding\DDNet\QmClient`、<https://github.com/wxj881027/QmClient>
- 资源商店：<https://ddrace.cn/developers>、<https://ddrace.cn/llm.txt>
- 资料与皮肤：<https://ddstats.tw>
- 更新参考：<https://github.com/predidit/kazumi>
  - `lib/services/update/update_download_source.dart`
  - `lib/services/update/update_downloader.dart`
  - `lib/services/update/auto_updater.dart`

## 构建

Android（Windows）：

```powershell
.\scripts\android\build_apk_ps.ps1 -Abi arm64-v8a
.\scripts\android\build_apk_ps.ps1 -Abi x86_64
```

产物在 `build-android/`。Release 签名通过 `DDNET_KEYSTORE`、`DDNET_KEYSTORE_PASSWORD`、`DDNET_KEY_ALIAS` 环境变量注入。

HarmonyOS：

```powershell
$env:DEVECO_SDK_HOME='D:\DevEco Studio\sdk'
$env:JAVA_HOME='D:\DevEco Studio\jbr'
Set-Location 'mobile\harmonyos\lobby'
& 'D:\DevEco Studio\tools\hvigor\bin\hvigorw.bat' --mode module -p product=default -p module=entry@default assembleHap
```

## 说明

- 本项目基于 DDNet，保留上游版权与 `license.txt`。
- 不做服务端、编辑器、桌面菜单与视频渲染导出。
- `mobile/harmonyos/lobby/build-profile.json5` 含本地签名配置，禁止提交。
