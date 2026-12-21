# 流光 v3.4.7 开发日志与问题处理留痕

> 版本：3.4.7+42 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 批准「B1 到 B6 全部排上，一批
> 一版慢慢做」，本版为 B6 第二个子批 B6b（jar_spider 纯逻辑
> 外抽，审计报告 refactor-audit-2026-12-21.md 第六批）。
> 行为/视觉零变化，纯搬运 + 薄转发/re-export 接线。

## 1. B6b 做了什么（1 个重构 commit）

- **`737047c` jar_spider 纯逻辑外抽**：jar_spider.dart
  6,121 → 5,710 行。21 项无状态逻辑机械搬运（脚本按行切片）
  到本地独有新文件 `lib/services/jar_spider/jar_pure_logic.dart`
  （446 行）；jar_spider.dart import 并 re-export 本文件，
  原有 import 路径（安卓端、测试）零改动：
  - **文件头纯函数**：`mergeHomeItems`、`isSpiderJarBytes`、
    `isAowuShellClass`、`looksLikeBiliFlag`、
    `isJarShimMissMessage`、`driveShareKey`（原类文档注释
    误挂在 driveShareKey 上方，搬运后归位 JarSpiderService）。
  - **判定组**：`jarWarmKeyOf`（预热 key）、
    `jarRetryableFirstHomeCall`（首页首次失败重试判定）、
    `jarLooksLikeDriveApiError`、`jarDriveProviderFromFlag`
    （夸克/UC/百度/B 站/115/迅雷/光鸭线路判定，顺序不变）、
    `jarIsDeadLocalPlayUrl`。
  - **chunk 组**：`jarIsLocalChunkPlayUrl`、`jarTuneChunkUrl`
    与 thread/chunk 常量（原公开静态
    `JarSpiderService.isLocalChunkPlayUrl`/`tuneChunkUrl`
    薄转发至此）。
  - **合成组**：`jarHeaderEndIndex`、`jarBuildPayloadShim`
    （原公开静态 `buildPayloadShim` 薄转发）、`jarAwInitStub`。
  - **数据类**：`JarChecksumException`、`JarProcResult`、
    `JarDexPrepatch`、`JarActionOutcome`、
    `JarPlaybackScanAttempt`；原私有类名以 typedef 别名保留，
    类内引用一字未改。
- **没抽的**：`_invoke`（616 行）与进程调用、jar 取件/dex
  转换、常驻 browse/search host、扫码桥/对话框宿主
  （_JarPlaybackDialogBridge/_JarDialogHost/JarDialogSession
  涉 completer 与回调时序）、播放对话框 presenter 全局状态
  全部留原地。时序、重试、超时、回调顺序一律未动。
- **标注变化**：4 个文件头函数原带 `@visibleForTesting`，
  跨库后成为生产跨库 API（jar_spider 本体在用），标注移除，
  否则 analyze 报 invalid_use_of_visible_for_testing_member；
  spider_failure import 随 classify 调用搬走后在原文件已
  无用，一并删。
- **测试补强**：新增 `test/jar_pure_logic_test.dart` 10 用例
  （预热 key 三段拼装、403/needsExt/runtimeMissing 不重试、
  网盘线路判定顺序、chunk/proxy 死地址、响应头定位、数据类
  默认值等）。既有 aowu_detection/chunk_tuning/
  drive_share_key/jar_home_merge/payload_shim/
  jar_configuration_dialog 定向测试 35 过 ~3 skip。

## 2. 拆分口径与红线

- 不改目录、不改上游同名文件名：jar_spider.dart 保留，
  新文件本地独有命名 `jar_pure_logic.dart`。上游以后改
  上述纯逻辑时落点映射到新文件；改进程/dex/host 本体仍
  落原文件。审计口径「jar_spider 只做纯逻辑/尾部小步、
  不抽类」照此执行。
- 明确不做：jar/player 抽类、episode_matcher 拆分、换状态
  管理框架、拆大但内聚文件；player
  `_playNow`/`_openEpisode`/`_tryOtherSources` 不动（B6c 同守）。
- 未动项：viewer_identity、Web/macOS 平台层、Boss 键去留；
  14 内置源、无直播/TV/一起看/功能 tab/推送、导入只在设置、
  选择器只在设置、审计跳 JAR 站、直播过滤、网盘登录、
  换源保集保进度、安卓平板适配均未碰。

## 3. 验证

- `flutter analyze`（全仓）：No issues found。
- 全仓 `dart format --set-exit-if-changed lib test`：0 changed
  （推前必跑，B3 教训；补 import 后已重跑）。
- jar 定向测试（pure_logic + aowu + chunk + drive_share_key
  + home_merge + payload_shim + 配置对话框）35 过 ~3 skip。
- 本地全量 `flutter test`：+1501 ~53 −2（基线等效 1491 +
  本版 10；2 失败为已知 runtime_direct JVM 本机用例，CI
  Windows 绿；golden 在全量内本地零 diff，CI 跳过）。

## 4. 发版

- 版本 3.4.7+42（pubspec 与 kAppVersion 同步）。
- 包名 `Liuguang-android-v3.4.7-arm64.apk` /
  `Liuguang-windows-v3.4.7-x64.zip`，打 v3.4.7 tag 自动
  Release + 双端构建。CI 结果、双包大小、直链验证见发版补记。
- 真机清单 v3.4.7 版：本版新项在前（JAR 站抽查），旧勾选保留。
- 下一子批 B6c：player chrome 纯逻辑外抽（播放主流程不动）。

## 5. 发版补记（2026-12-21）

- tag `v3.4.7` 指向 `46b2bd2`（2 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build）、Create Release
  on tag、Build Android APK（release）、Liuguang build
  （release，Windows）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.7
  - 安卓 `Liuguang-android-v3.4.7-arm64.apk` 85,557,973 字节
  - Windows `Liuguang-windows-v3.4.7-x64.zip` 213,180,422 字节
  - 双包直链 Range 请求均返回 206 验证通过。
- 真机清单 v3.4.7 版 80 项（本版 4 新项在前、旧勾选保留）：
  workspace/proactivity/liuguang-v3.4.7-verification-checklist.html
