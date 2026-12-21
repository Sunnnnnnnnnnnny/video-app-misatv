# 流光 v3.4.2 开发日志与问题处理留痕

> 版本：3.4.2+37 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 批准「B1 到 B6 全部排上，一批
> 一版慢慢做」，本版为 B2（便宜断环 + 死代码清理，审计报告
> refactor-audit-2026-12-21.md 后续批次方案第二批）。行为/视觉
> 零变化。

## 1. B2 做了什么（2 个 commit）

- **`279560c` 断 26 文件环**：`AppScope` + 两个全局 Notifier 从
  `lib/app.dart` 挪到本地独有新文件 `lib/state/app_scope.dart`。
  app.dart 组装 shell/页面、页面又回引 AppScope 是环的根源；
  挪走后环断开。未改目录、未改上游同名文件名。
- **`911b63d` 死代码清理 + 标注**（66 文件，+219/−353）：
  - text_utils 前 127 行直播 M3U 残留删除；
  - 6 个零引用公开函数删除（site_config、baidu_native、
    drive_descriptor、dex_big_string、spider_host、
    subtitle_shift 各一带）；
  - 3 个零引用 Widget 删除：AppleSectionHeader/ApplePill
    （apple_widgets.dart）、SectionHeader（glass.dart）；
    smoke/golden 测试同步改，2 张 golden 基准重生成
    （ui_apple_group、ui_glass_volume）；
  - 2 个 test-only barrel 删除：services/danmaku/danmaku.dart、
    services/subtitle/subtitle.dart，测试改直引；
  - 123 个跨库仅 test 引用的公开顶层声明加
    `@visibleForTesting`（50 个文件；识别口径：声明所在文件外
    的 lib 零引用、test 有引用；同文件内生产使用不影响标注，
    与既有 flattenCatVodConfig 先例一致）。跳过
    viewer_identity（预埋待定性）与 kUnsetBossKey。
    meta ^1.19.0 转直接依赖（原传递依赖，版本不变），
    纯 Dart 服务层 `import 'package:meta/meta.dart' show
    visibleForTesting;`，不引 flutter。

## 2. 遗留小环（未动，记录）

- jar_spider.dart `export 'jar_spider_android.dart'` +
  jar_spider_android.dart import jar_spider.dart：平台分发
  export 环，断环需动上游同名文件的 export 结构，留后续批次。
- home_cache.dart 条件 export home_cache_store_io/web +
  store_io import home_cache.dart：同上，条件导入结构。

## 3. 验证

- `flutter analyze`：No issues found。
- 本地全量 `flutter test`：+1464 ~53 −2，2 失败为已知
  runtime_direct JVM 本机用例（仅 Windows/macOS 通过，CI
  Windows 绿）。golden 在全量内本地跑零 diff（CI 跳过 golden，
  平台字体渲染差异，已知机制）。
- grep 零残留：被删函数/Widget/barrel 无引用。

## 4. 没动的

14 内置源；无直播/TV/一起看/推送；导入与选择器只在设置；
审计跳 JAR；直播过滤；网盘登录；换源保集保进度；平板适配。
viewer_identity、Web/macOS 平台层、Boss 键、history_page
水波纹（留 B4）未动。

## 5. 发版

tag `v3.4.2` → `d5d28ec`，远端 main/selective 同步（Git Data
API 复制，3 commit SHA 一致）。自动 Release + 双端构建，
CI 四条全绿（push Liuguang build / Create Release / Build
Android APK / Liuguang build release）。安卓
Liuguang-android-v3.4.2-arm64.apk 85,554,471 B；Windows
Liuguang-windows-v3.4.2-x64.zip 213,167,531 B；直链 Range
206 验证。Release:
https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.2
