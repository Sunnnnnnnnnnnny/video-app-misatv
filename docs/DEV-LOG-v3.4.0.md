# 流光 v3.4.0 开发日志与问题处理留痕

> 版本：3.4.0+35 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 13:20 拍板「改了这么多，重构一下吧」，
> 确认 1+2 都做：1 全面审计先行；2 #88 material_ui 迁移（暂缓池放行）。
> 审计报告存档于目标 hidden_files（refactor-audit-2026-12-21.md +
> 三份分报告 structure/material-ui/tests-bigfiles）。
> 本版只执行 #88 迁移；审计其余批次（B1 安全网补强、B2 断环+死代码、
> B3 低风险试点拆分、B4 build 瘦身、B5 AppState 门面外包、B6 核心路径
> part 化）只给方案，等 Boss 拍板，不擅自扩围。

## 1. 审计结论摘要

- 结构整体健康，不推倒重来：lib 366 文件约 11.6 万行，中位文件 156 行，
  analyze 零问题；与上游高度贴合（351 同路径、本地独有 15 文件）是
  选择性合并便宜的根本，红线是禁止改目录/改上游同名文件名。
- 痛点集中在上帝文件：AppState 4,347 行、播放器库 8,421 行、
  设置库 6,940 行、jar_spider 单类约 5,621 行；26 文件循环依赖
  （AppScope 定义在 app.dart）便宜可断；死代码与重复实现清单明确。
- 测试网逻辑强、视觉弱：约 1,480 用例但 golden 为 0，ui/widgets
  触达仅 36%。本版批 0 先补 golden 基线。
- #88 无硬阻塞：material_ui/cupertino_ui 是 Flutter 官方同源拆分包，
  API 同名同形，本地/CI Flutter 3.47.9 直接够，不升 SDK；
  Apple 风格决定权在 lib/core/theme/ token 层，底栏自绘、无
  NavigationBar，换零件供应商碰不到风格。

## 2. #88 迁移执行（批 0–4）

1. **批 0 golden 基线**（`95d94ba` + 基准图）：新增
   `test/material_migration_golden_test.dart`，6 场景浅深双色——
   设置分组列表、毛玻璃底栏、搜索框+Switch、TabBar 指示器、
   AlertDialog 遮罩、modal bottom sheet 遮罩+拖拽柄。基准图在
   迁移前旧 import 的副本里生成，迁移后同测试比对。golden 对平台
   字体渲染敏感、CI 在 Windows 跑 flutter test，故 CI 环境跳过、
   本地作回归防线（测试文件头注明）。以后每次 material_ui 升级、
   上游合并都应重跑。
2. **批 1 依赖+全量 import**：pubspec 加 material_ui ^1.13.0、
   cupertino_ui ^1.1.8（与上游一致），lock 更新；109 文件
   （lib 71 + test 38）import 换 material_ui。服务/数据层不在影响面。
3. **批 2 delegate+遮罩钉回**：app.dart、player_window_io.dart 的
   GlobalMaterial/GlobalCupertino 改新包实现，flutter_localizations
   收窄 `show GlobalWidgetsLocalizations`（上游式，两热文件以后
   合并零摩擦）。material_ui 1.12 起弹窗/底栏遮罩默认 54%→32%，
   app_theme 的 dialogTheme.barrierColor +
   bottomSheetTheme.modalBarrierColor 全局钉回 black54，
   覆盖 71 处 showDialog + 27 处底栏，不动调用点。
   布局与样式参数零改动。
4. **批 3 收尾**：flutter analyze 全绿；flutter test 全套见 §3。
5. **批 4 零变化验收**：golden 比对见 §3；真机视觉清单随发版附上
   （逐屏走样核对、TabBar 指示器、底栏 PopScope、下拉刷新、
   播放页与 WebView 弹窗 debug 祖先类问题只能真机/debug 抓）。

不引入 CompatibilityBridge：第三方 widget（VideoPlayer、
InAppWebView、DragToResizeArea）只用 widgets 层符号，
无 legacy Theme/Scaffold 祖先耦合，审计逐包核过。

## 3. 验证状态（如实）

- analyze：无问题。
- golden：迁移前基准 vs 迁移后比对 6/6 全过、零 diff。
- 本地 flutter test 全套：1438 过 / 53 skip / 2 已知 JVM 本机失败
  （runtime_direct 两例，CI Windows 上过）。
- CI 三条全绿（push 构建、安卓 release、Windows release，含 Windows
  flutter test，golden 在 CI 按设计跳过）。Release v3.4.0：
  安卓 Liuguang-android-v3.4.0-arm64.apk 85,554,722 B，
  Windows Liuguang-windows-v3.4.0-x64.zip 213,167,586 B，
  双包直链 Range 206 验证可下载。tag v3.4.0 → 0d822e4。
- 真机待验：v3.4.0 清单本版视觉项 + 既有未验项（删旧订阅重导入
  14 源、蜘蛛站抽查等）。

## 4. 没动的

14 个内置源不动；无直播/TV/一起看/功能 tab/推送；导入只在设置；
选择器只在设置；审计跳 JAR 站；直播站过滤；网盘登录保留；
Apple 视觉风格与布局参数零改动；安卓平板适配不变；
换源保集保进度逻辑未碰。#88 移出暂缓池；暂缓不变：
#73 下一集预热、#52 WebDAV 分享、#85 跨 profile 收藏、
成员/儿童档案、离线下载、本地媒体库、追剧日历。
