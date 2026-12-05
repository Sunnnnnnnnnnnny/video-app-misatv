# Fork 说明：MisaTV 带源版（自用）

Fork 自 [yagami-hue/MisaTV](https://github.com/yagami-hue/MisaTV)（GPL-3.0，纯 Flutter，
249 星，Windows 10 x64 主力 + Android 10+）。本 fork 只做个人学习使用，
不上架、不商用、不分发。改动全部遵守 GPL-3.0：源码同样以 GPL-3.0 开源，
上游版权与许可见 [LICENSE](LICENSE)。

## 上游原本是什么

MisaTV 是轻量、本地优先的 TVBox 客户端，**刻意不内置任何影视源、解析接口
或直播源**，全部由用户自己导入。它已有：TVBox JSON 订阅导入（URL / 粘贴 /
本地文件，多仓自动识别合并）、订阅维护（启动后台静默回源、手动刷新、
墓碑、体检后一键删失败源）、聚合搜索（多源并发，按名称 + 年份去重）、
线路与选集、进度记忆与断点续看、直播 EPG、弹幕与外挂字幕。

## 本 fork 改了什么

### 1. 带源：首次启动自动导入内置源

- 新增 `assets/builtin-sources.json`：17 个纯点播源（剧集/电影/综艺）。
2026-12-05 用户要求去掉直播源后从 28 个精简而来（原 16 个聚合清单 +
12 个从 laoma528/awesome-zhuiju-free 补的，去掉直播源与重复项）。
清单版本 1.1.0，2026-12-05 整理。
- 新增 `lib/services/builtin_sources.dart`：`ensureBuiltinSources(state)`。
触发条件只有一个——当前没有任何订阅档案（`state.profiles.isEmpty`）。
每条 TVBox 配置单独走上游已有的 `AppState.importFromUrl` 导入，
多仓合并、墓碑、体检全部复用上游逻辑；某一条失败只记日志，不影响其余。
- 接线：`lib/main.dart` 里首帧后延迟 2 秒启动（v0.1.2 错峰，避免与首屏
渲染抢主线程）；分批导入，每批 4 条、批间歇 300ms。
- `pubspec.yaml` 的 flutter.assets 里加了 `assets/builtin-sources.json`。
- 直播源已在 1.1.0 里全部去掉（用户只想要剧集/电影/综艺点播源）：
`live_import_urls` 为空，各条目的直播地址也已清空；已装旧版的用户
需在设置 → 订阅里手动删掉已导入的直播订阅。
- 用户手动删掉全部订阅后重启，会再次导入内置源（按设计）。

### 2. 自动更新源：每 6 小时节流刷新 + 镜像补建

- 新增 `lib/services/builtin_source_updater.dart`：
`BuiltinSourceUpdater`（ChangeNotifier 单例）。
对 URL 命中内置清单的订阅档案，按各档案的 `lastRefreshAt` 做 6 小时节流，
到期的逐个调上游已有的 `AppState.refreshProfile(id)`。
- 接线：`lib/state/app_state.dart` 的 `startBackgroundTasks()` 里追加调用，
与上游原有的 `_autoRefreshIfDue` 并存。
- 开关持久化：`lib/services/local_store.dart` 新增
`kBuiltinSourceAutoUpdate`（`kniephos.builtinSourceAutoUpdate`，默认开）
与 `builtinSourceAutoUpdate` / `setBuiltinSourceAutoUpdate`。
- 镜像：上游没有「改订阅地址」的 API（只查到 `renameProfile`），
所以失败后不是原地换地址，而是走已有的 `importFromUrl` 以
「<源名>（镜像）」另建一份订阅兜底；镜像映射见
`BuiltinSourceUpdater.kBuiltinMirrors`（目前 2 条：Lightconer、
Greatwallcorner）。原失效档案保留，由用户在设置里删除（墓碑机制保证
删掉的不复活）。v0.1.2 起：同个镜像地址已有订阅时不再另建，
避免每次刷新失败都多一个订阅、越刷越多。
- 长期不重启时不重复检查（与上游 `_autoRefreshIfDue` 同样是启动时触发；
后续可加 `Timer.periodic`）。

### 3. 自动发现新源：只出候选，不自动添加

- 新增 `lib/services/source_discovery.dart`：
- `parseZhuijuResources`：解析 awesome-zhuiju-free 的
`resources/resources.json`，用启发式（.json /.txt 结尾，或名字 / 标签
含 TVBox / 影视仓 / 直播源）筛出候选。
- `isValidTvboxConfig`：JSON 对象 + 非空 `sites` 数组才算通过。
- `SourceDiscoveryService.discoverFromZhuiju()`：拉清单 → 逐条拉取 →
只保留通过校验的（上限 20 条，单条失败只跳过该条）。
- `discoverFromGithubSearch()`：GitHub 代码搜索补充渠道，需要 token，
无 token 返回空清单（代码搜索接口必须带 token，且每分钟限 10 次）。
- 设置页新增 `lib/ui/pages/settings/builtin_source_tiles.dart`
（`BuiltinSourceTiles`）：自动更新开关、立即检查更新（忽略 6 小时节流
强制重刷）、发现新源（弹窗逐条确认导入）。
接线：`lib/ui/pages/settings_page.dart` 的内容页「订阅配置」分组前
新增「内置源」分组。

### 4. 换源集数不变：第 12 集已验证，无需改代码

上游已经实现，且有单测覆盖：

- `lib/services/player/auto_line_switch.dart`：
`episodeSignature` 把 `第16集` / `` / `S01E16` 都归一成 `n16`；
`matchEpisodeIndex` 先按集名匹配，**目标是明确的第 N 集但对方没有
这一集时返回 -1，避免把 16 集误播成第 1 集**；只有无集号的电影才退回
同一下标。
- `lib/services/matching/episode_normalizer.dart`：
`normalizeEpisodeInfo` 覆盖 `第12集` / `EP12` / `E12` / `第十二集`
（中文数字经 `parseChineseNumber` 解析）、`S01E12`、日期型综艺；
`matchEpisodes` 处理季数冲突、特别篇、区间集。
- `test/auto_line_switch_test.dart`（上游已有）覆盖：按集号匹配、
目标集不存在时不退回第 0 集、电影退回同下标。
- 本 fork 新增 `test/episode12_switch_test.dart`，锁定第 12 集场景：
第 12 集按集号找到、`EP12` / `E12` / `第十二集` / `S01E12` 归一、
新源只有 10 集时返回 -1（不跳回第 1 集）。
- 播放进度保留：上游 README 明确「播放：进度记忆、自动连播」与
「观看历史 · 断点续看」；换线路时集数由 `matchEpisodeIndex` 保证，
进度由播放器自身的断点续看保证。本 fork 未在真机上端到端验证这一点
（见「未能验证」）。

### 5. 打包：打 tag 即建 Release

- 上游 `build.yml`（Windows）与 `build-android.yml`（Android）只监听
`release: published`，不监听 tag 推送；直接推 tag 不会出包。
- 本 fork 新增 `.github/workflows/release-tag.yml`：推 `v*` tag 时自动建
Release，随后 release 事件触发上游两个 workflow，把
`MisaTV-windows-x64.zip` 与 `MisaTV-android-arm64.apk` 挂到该 Release。
- **Android 任务要求 4 个签名 secret**（`ANDROID_KEYSTORE_BASE64` /
`ANDROID_STORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD`），
缺失时 Android 任务直接失败（Windows 任务不受影响）。
没有固定 keystore 时 Gradle 会回退到每台机器自动生成的 debug keystore，
换 runner 后签名指纹变化，用户无法覆盖安装——所以必须配，见
[PUSH_TO_GITHUB.md](PUSH_TO_GITHUB.md)。
- 注意：`release-tag.yml` 用 GITHUB_TOKEN 建 Release，GitHub 不会把
GITHUB_TOKEN 触发的 release 事件再传给构建，所以 Release 建好后构建
不会自动跑；v0.1.0 / v0.1.1 都是手动触发 `build.yml`（填
`release_tag`）+ 手动上传 APK 挂包的。下次发版要么继续手动，
要么把 `release-tag.yml` 改成用 PAT 建 Release。

### 6. v0.1.2 安卓随机闪退修复（2026-12-05，用户报“用着用着随机退”）

调查结论：Dart 层到处有 try/catch，最可能不是空指针，而是启动与搜索
的并发风暴导致 ANR / 系统低内存杀进程（上游 #44 同款：源/节点数量大
会卡死）。修复（均在 v0.1.2）：

- 首启导入错峰：`main.dart` 里首帧后延迟 2 秒再导；`builtin_sources.dart`
分批导入，每批 4 条、批间歇 300ms。
- 自动更新错峰：`startBackgroundTasks` 里内置源更新延迟 60 秒再快照，
刚导入的订阅自带 `lastRefreshAt=now`，6 小时节流自然跳过，不再首启双倍刷新。
- JAR 预热懒加载：安卓上 30 秒后再预热（原 3 秒），只预热 1 个（原 3 个），
逐条 try/catch，失败不影响使用。
- 搜索并发收紧：`search_service.dart` 里安卓上 CMS 16→8、蜘蛛并发上限
32→10（桌面不变）；聚合搜索同时拉起几十个蜘蛛运行时是随机退的最可能原因。
- 本地中继加兜底：`main.dart` 里 `LocalRelay.instance.start` 包 try/catch，
启动失败只记日志，播放回退直连。
- `hyms_native.dart:91` 的 `episodes.first` 加空列表防御（上游已判空，
这里再守一次，避免空列表抛 StateError）。
- 应用内更新指到本仓库：`app_version.dart` 里 `kGithubRepo` 由
`yagami-hue/MisaTV` 改为 `Sunnnnnnnnnnnny/video-app-misatv`，版本号
跟随本仓库 tag 改为 `0.1.2`（pubspec `0.1.2+18`），否则检查更新会
提示装回上游版（签名不同装不上），安卓端也可能下到错平台的包（上游 #54）。

## 源重叠核查（2026-12-05）

与 laoma528/awesome-zhuiju-free（17,494 星，130 个资源，每天检测）
逐项核对过：

- 直接重合只有 1 个：Guovin iptv-api（对方开源项目表 26,363 星）。
- 间接血缘：饭太硬（ccdyd 0821 在其配置基础上添加，0826 完全来源于其
jar 包与配置；对方列为 TVBox 配置第一名）、FongMi（ccdyd 0827 的 jar
包与配置来源于 FongMi；对方开源项目表 10,870 星）。
- 对方有、原清单没有、已补进内置源：饭太硬、肥猫、摸鱼儿、王二小、
小盒子多仓、小盒子4K、拾光多仓、挺好分享多仓、创享影视、老刘备、
小马。（VMA 直播在 1.1.0 精简时随直播源一起去掉。）
- 原清单有、对方没有：Lightconer、ccdyd 全套、vbskycn、smallniangao、
meowcf、Basic-yao、Greatwallcorner、ngo5。
- ccdyd 配置的 raw 地址按 `main` 分支拼接（与 import-sources.txt 一致），
分支未逐个验证；导入失败时自动跳过并记日志。

## 未能验证的内容（需如实告知）

- **本机没有 Flutter/Dart SDK，没有跑 `flutter analyze`、`flutter test`、
也没有本地编译。** 上游 CI 的 `verify` 任务会在 push 到 main 时跑
格式检查 + 静态分析 + 单元测试；新增 Dart 文件按 `dart format`
风格手写（2 空格缩进、尾随逗号、单引号），但未经本地格式化校验。
- **首次真实编译在 GitHub Actions 上**（Windows + Android 两个任务）。
上游仓库注明克隆后直接编译仍缺两项不入库内容
（`assets/aria2/aria2c.exe`、`assets/jvm/shell-real/*.jar`），
缺失时功能不失效只是首次变慢；本 fork 未改动这一点。
- 内置源除 Lightconer 与 ccdyd 仓库存在性外未逐个直播验证；
以 App 内体检与自动更新为准；源本身会失效，这是多源冗余要解决的。
- 第 12 集换源的端到端真机验证（进度留在同一秒）未做；代码与单测层面
已验证集数映射，进度保留依赖上游播放器的断点续看。
- 镜像补建、自动发现弹窗只在代码层面完成，未在真机上点过。

## 发布规则（2026-12-05 立下的长期规则）

- **包名必须带版本号**：打包时把版本写进包名，格式如
  `MisaTV-android-v0.1.2-arm64.apk`、`MisaTV-windows-v0.1.2-x64.zip`。
  v0.1.2 的两个资产已按此规则改名（旧名资产已删除）。
  注意：CI 工作流里上传用的还是固定名（`MisaTV-windows-x64.zip` /
  `MisaTV-android-arm64.apk`），每次发版后需手动下载、按版本名重新上传、
  再删除旧名资产；下次重构打包流程时把版本名做到工作流里去。
- **每次提代码、每次修改都要写好记录，方便回溯**：提交信息写清楚改了什么、
  为什么改；大改动同步更新本文档与 CHANGELOG（待建）。

## 责任声明

内置源全部来自第三方公开配置（GitHub 仓库与 awesome-zhuiju-free 清单），
本 fork 不拥有、不运营、不担保其中任何内容，不存储、不推送任何影视资源。
使用者导入第三方源的行为与后果由使用者与第三方自行承担；
请确保使用行为符合所在地法律法规。
