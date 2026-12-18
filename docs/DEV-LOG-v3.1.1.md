# 流光 v3.1.1 开发日志与问题处理留痕

> 版本：3.1.1+31 · 分支 `main`（与 `selective/upstream-features` 同步）· 2026-12-18
> 事实来源：Boss 2026-12-18「A+B 一条龙，分两版发」放行整批；
> 研判报告 `upstream-research-2026-12-18.md`（A 批源兼容+小修复发 v3.1.1，
> B 批桌面扫码桥+字幕选单发 v3.2.0）。上游 yagami-hue/MisaTV main 到
> `4b0368b`，最新 release 仍 v1.6.0。本版选择性合并，非全量 merge。

## 1. 取（A 批 9 项，逐项来源与适配点）

1. **#86 catvod 兼容层恢复 drpy2 dual.js 源**（上游 `feaf381` + 测试格式化
   `a2be2a8`）：`js_bootstrap.dart` 补 catvod 虚拟模块语义，
   `js_spider_worker.dart` 回显装载告警/init 错误，新增
   `test/js_catvod_compat_test.dart` 47 条。适配：宿主入口保留 fork 的
   `__jujuInitSpider/__jujuInvoke` 命名（上游 `__kniephos*`），测试同步改名、
   包名 `kniephos` 改回 `juju`。
2. **4b0368b catvod Dart-host 新式 cat 源 Node runner**：
   `assets/node_runner/catvod_runner.mjs` 注入 `catServerFactory` /
   `catDartServerPort` / 默认 config + 测试。原样取。
3. **#74 两提交**（`03eb6f4` checksum 路径修复 + `6dd0d58` MacCMS 直链识别）：
   适配：只取 MacCMS 直链识别，上游直播列表分支不带入（`lives` 永不导入），
   `ConfigParser.isLiveSite` 直播站过滤保留（已核对 parseSite 仍先判 LIVE）；
   导入提示文案去掉直播源；README 按流光功能表加一行，不带上游功能清单。
4. **#78 JS 豆瓣分类兜底**（`94086a3`）：适配仅测试 import 包名改回 `juju`。
5. **#72 播放路径 # keycap 解析**（`086065c`）：适配：fork 已删直播，
   `live_parser.dart` 及其测试 hunks 丢弃，只取 `text_utils` + `movie_parser`。
6. **#82 海报补图统一**（`3646322` + `b0a7fcc`）：新增
   `lib/ui/widgets/poster_image.dart`（import 为 `package:flutter/material`，
   不引入 material_ui），`poster_card.dart` 瘦身接入，详情 `_DetailHeader`
   接入（fork 的 twoPane/headerSection 布局保留，`onOpenCover` 改直传
   ImageProvider），历史页 `_HistoryTile` 接入；追片在追/收藏走 PosterCard
   自动受益。适配：immersive 三文件 hunks 丢弃（fork 已删 immersive）；
   上游 `library_page_test.dart` fork 不存在，改写为
   `test/history_poster_test.dart` 只测 HistoryPage（断言播放请求头不进海报源）。
7. **#81 双击暂停/继续设置**（`2b2fb2c`）：`PlayerSettings.doubleTapPlayback`
   （默认关，旧配置兼容）+ 播放器 `onDoubleTap` 分流。适配：immersive 设置
   hunks 丢弃；开关按 fork Apple 风格分组列表落进设置「播放行为」分组
   （鼠标移动唤出控制栏之前），不照搬上游设置 UI。
8. **#87 滑动 seek 限幅+倍速指示**（`e0c339c`）：新增
   `lib/ui/pages/player/seek_gesture.dart`（整屏最多两分钟、以拖动起点为准）
   + 紧凑倍速指示替代 toast。适配：import 只加 seek_gesture（fork 无
   player_key_map/chrome_visibility/player_sheet/subtitle_menu/immersive）；
   指示条插到 fork 手势层 `_seekDragHud` 之前；测试包名改 `juju`。
9. **#70 Windows 控件 semantics**（`be48517` + `a517c89` 测试）：新增
   `lib/ui/pages/player/chrome_visibility.dart`。适配：新文件与测试的
   `material_ui` import 改回 `package:flutter/material`，包名改 `juju`；
   fork 控制层无 Focus 哨兵，`PlayerChromeVisibility` 直接包 fork 的控制
   Stack（保留 Positioned.fill 与中央按钮 64 尺寸）。

## 2. 跳 / 缓

- 跳过：#84 直播线路恢复、#75/#76/#77 TV 系列、#71 push/剪贴板播放
  （绑功能 tab）、format/docs（#86 测试格式化已随 #86 带入）。
- 暂缓：#88 material_ui 迁移（单独评估）、#73 下一集预热（需去 Features
  绑定改造）、#52 WebDAV 选择性分享订阅（等 Boss 拍板）、
  #85 跨 profile 收藏源（选择器设计先对齐）。
- B 批（下一版 v3.2.0）：#68 + #80 Windows JAR 蜘蛛扫码、#79 Windows
  emoji 路径、#83 桌面内嵌字幕选单。

## 3. 硬规则核对（中期自查 + 发版前）

- 14 个内置源不动：`assets/builtin-sources.json` 未改，0827/小马/老刘备不删。
- 无直播/TV/一起看/功能 tab 复活：diff 中无 immersive/live 文件新增，
  直播站过滤与 `lives` 不导入保留。
- 选择器只在设置、审计跳过 JAR 站、网盘登录（「网盘账户」+「下载与网盘」）：
  本批未触及，设置页只在「播放行为」分组加一个开关。
- 集数保持换源逻辑未触及；不引入 material_ui/cupertino_ui 依赖
  （pubspec 无新增依赖，新文件 import 均为 flutter）。
- 版本：`pubspec.yaml` 3.1.1+31 与 `lib/core/app_version.dart`
  `kAppVersion='3.1.1'` 同步 bump，README 下载包名同步。

## 4. 测试与 CI

- 本地（Linux VM，Flutter 3.47.9 / Dart 3.13.7）：`dart format lib test tool`
  后格式检查 0 changed；`flutter analyze` No issues found；
  `flutter test --concurrency=1` 全量 +1333 ~49 -2。2 个失败均为已知
  `runtime_direct_test.dart` JVM 用例（仅 Windows/macOS 过，CI 为最终仲裁）；
  49 skip 中 47 条是 #86 的 js_catvod_compat（Linux 缺 quickjs_c_bridge.dll，
  CI windows-latest 会真跑，桥加载失败在 CI 会报错而非 skip）。
  本机最初因缺 gtk+-3.0/xi dev 包 native assets 构建失败，装
  libgtk-3-dev/libxi-dev 后可跑（VM 环境问题，非代码问题）。
  适配中修掉一处自写测试的 pending timer（history_poster 补图 120ms 节流）。
- CI（GitHub Actions，HEAD `b840326`）：`Liuguang build` push 轮
  （analyze + test、Build Liuguang Windows）success；Release 创建后
  `Liuguang build` 与 `Build Android APK` release 轮均 success。
  `Create Release on tag` 仍因 RELEASE_PAT 过期失败（已知，Release 走
  API 创建，待 Boss 刷新 RELEASE_PAT）。
- Release v3.1.1 双包（API 创建，资产已核对存在且直链可下载）：
  `Liuguang-android-v3.1.1-arm64.apk` 85,266,721 字节（约 81.3 MiB）；
  `Liuguang-windows-v3.1.1-x64.zip` 212,491,848 字节（约 202.6 MiB）。
- 远端 main 与 selective/upstream-features 同步到 `b840326`，
  tag `v3.1.1` 指向同一提交（逐 SHA 核对一致）。

## 5. 真机待验（A 批以抽查 JS 源站为主）

- 抽查几个 JS 源站（dual.js 格式，如豆瓣/茶杯狐类）能打开、能搜、能播。
- 设置「播放行为」双击暂停开关开/关各试一次；手机横滑 seek 手感。
- 海报补图：目录源详情/历史/追片封面不再是站点图标。
- CMS 直链：粘贴一个 `/api.php/provide/vod` 接口能导入。
