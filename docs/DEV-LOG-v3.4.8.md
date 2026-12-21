# 流光 v3.4.8 开发日志与问题处理留痕

> 版本：3.4.8+43 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 批准「B1 到 B6 全部排上，一批
> 一版慢慢做」，本版为 B6 第三个子批 B6c（player chrome
> 纯逻辑外抽，审计报告 refactor-audit-2026-12-21.md 第六批），
> B6 收官，B1–B6 六批全部完成。
> 行为/视觉零变化，纯搬运 + 薄转发/typedef 别名接线。

## 1. B6c 做了什么（1 个重构 commit）

- **`499f645` player chrome 纯逻辑外抽**：player_page.dart
  5,987 → 5,737 行。15 项无状态逻辑机械搬运（脚本按行切片）
  到本地独有新文件
  `lib/ui/pages/player/player_chrome_logic.dart`（301 行）；
  player_page 留同名薄转发与 typedef 别名，7 个 part 文件
  与全部调用点零改动：
  - **判定/格式化组**：`playerLooksLikeDashUrl`、
    `playerFormatRate`、`playerFormatDuration`、
    `playerFormatDurationOverlay`、`playerEpisodeKey`
    （集列表改参数传入）、`playerLooksLiveByDuration`
    （直播 24 小时时长哨兵，从 `_detectLive` 尾段抽出；
    fvp isLive() 优先顺序仍留播放页）。
  - **缓冲组**：`playerBufferedAheadSeconds`、
    `playerBufferedEndMs`（buffered 区间改参数传入，
    不再直读 controller）。
  - **尾部数据类**：`PlayerCrossSourceChoice`、
    `PlayerContinuationOrigin`、`PlayerStateSnapshot`、
    `PlayerDiagHandle`、`PlayerAudioOption`、
    `PlayerMediaStats`；原私有类名 typedef 别名保留，
    跨源续播/恢复快照等引用一字未改。
  - **painter**：`PlayerBufferedBarPainter`（进度条已缓冲条，
    绘制参数与颜色逐行一致）。
- **没抽的（审计口径，耦合太深不硬抽）**：`_playNow` /
  `_openEpisode`（912 行）/ `_tryOtherSources` 播放主流程；
  `_bottomBar`（425 行）/选集面板/线路 chip/顶部栏等 chrome
  本体——与单 State 约两百字段、回调面宽耦合，抽 widget
  参数表极长且上游合并摩擦最高（52 提交/30 天），收益与
  风险不成比例，本批只抽纯逻辑。时序、重试、超时、回调
  顺序一律未动。
- **测试补强**：新增 `test/player_chrome_logic_test.dart`
  11 用例（DASH 判定、倍速去尾零、两种时长格式、集名回退、
  缓冲领先/末尾、直播哨兵、painter shouldRepaint 与
  paint 不抛、数据类默认值）。既有 player_lifecycle /
  player_chrome_visibility / hold_to_speed_rate 定向
  测试与新文件合计 24 过。

## 2. 拆分口径与红线

- 不改目录、不改上游同名文件名：player_page.dart 与 7 个
  part 保留，新文件本地独有命名 `player_chrome_logic.dart`
  （放 player/ 子目录与既有 chrome_auto_hide 等并列）。
  上游以后改上述纯逻辑时落点映射到新文件；改播放主流程/
  chrome 本体仍落原文件。
- 明确不做：jar/player 抽类、episode_matcher 拆分、换状态
  管理框架、拆大但内聚文件。
- 未动项：viewer_identity、Web/macOS 平台层、Boss 键去留；
  14 内置源、无直播/TV/一起看/功能 tab/推送、导入只在设置、
  选择器只在设置、审计跳 JAR 站、直播过滤、网盘登录、
  换源保集保进度、安卓平板适配均未碰。

## 3. 验证

- `flutter analyze`（全仓）：No issues found。
- 全仓 `dart format --set-exit-if-changed lib test`：0 changed
  （推前必跑，B3 教训；补 import 后已重跑）。
- player 定向测试（chrome_logic + lifecycle +
  chrome_visibility + hold_to_speed）24 过。
- 本地全量 `flutter test`：+1512 ~53 −2（基线 1501 + 本版
  11；2 失败为已知 runtime_direct JVM 本机用例，CI Windows
  绿；golden 在全量内本地零 diff，CI 跳过）。

## 4. 发版

- 版本 3.4.8+43（pubspec 与 kAppVersion 同步）。
- 包名 `Liuguang-android-v3.4.8-arm64.apk` /
  `Liuguang-windows-v3.4.8-x64.zip`，打 v3.4.8 tag 自动
  Release + 双端构建。CI 结果、双包大小、直链验证见发版补记。
- 真机清单 v3.4.8 版：本版新项在前（播放页 chrome 抽查），
  旧勾选保留。
- B6 三子批至此收官，B1–B6 重构六批全部完成。后续只剩
  审计待拍板项（Web/macOS 平台层存废、viewer_identity
  定性、Boss 键去留）与暂缓池功能，均等 Boss 发话。

## 5. 发版补记（2026-12-21）

- tag `v3.4.8` 指向 `b3baa45`（2 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build）、Create Release
  on tag、Build Android APK（release）、Liuguang build
  （release，Windows）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.8
  - 安卓 `Liuguang-android-v3.4.8-arm64.apk` 85,558,554 字节
  - Windows `Liuguang-windows-v3.4.8-x64.zip` 213,181,104 字节
  - 双包直链 Range 请求均返回 206 验证通过。
- 真机清单 v3.4.8 版 84 项（本版 4 新项在前、旧勾选保留）：
  workspace/proactivity/liuguang-v3.4.8-verification-checklist.html
- B6 三子批（v3.4.6/v3.4.7/v3.4.8）至此收官，B1–B6 重构
  六批全部完成。
