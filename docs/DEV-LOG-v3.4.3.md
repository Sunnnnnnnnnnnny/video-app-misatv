# 流光 v3.4.3 开发日志与问题处理留痕

> 版本：3.4.3+38 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 批准「B1 到 B6 全部排上，一批
> 一版慢慢做」，本版为 B3（低风险试点拆分，审计报告
> refactor-audit-2026-12-21.md 后续批次方案第三批）。行为/视觉
> 零变化，纯文件搬运 + 接线调整。

## 1. B3 做了什么（3 个 commit）

- **`474c7c6` artwork 按 provider part 化**：3,143 行单类 →
  主文件 517 行（核心调度/缓存/并发）+ 五个 provider part
  （豆瓣 311 / B站 626 / TMDB 1,121 / IMDb 216 / 360 309）+
  模型 part 122。Dart 不能把类体拆到 part，provider 段用
  `extension _ArtworkXxx on ArtworkService` 同库实现，私有
  字段/方法访问与拆分前一致；14 个公开静态方法（dramaTitle、
  titleCandidates、parseSo360 等）在主类留薄转发，外部 API
  不变；跨段静态引用加 extension 名限定，核心静态常量在
  extension 内加 `ArtworkService.` 限定（语言要求）。
- **`b7904b9` play_diagnosis 切三**：1,899 行 → 主文件 19 行
  （文件头说明 + import + part 指令）+ models 614（枚举与
  模型）/ recorder 1,178（采集器）/ text 98（中文文案）。
  同库 part 拼装，对外 import 路径与 API 不变。
- **`960adeb` settings dialogs 独立成库**：2,212 行 part 文件
  → 10 个本地独有文件（kazumi 132 / artwork 352 / boss_key
  106 / backup 203 / danmaku 301 / player 412 / download 243 /
  proxy 283 / dav 268 / common 35）。耦合实测很干净：dialogs
  只借用 settings 库一个私有符号 `_RowIconButton`（迁入
  common 并改名 `SettingsRowIconButton`，subscription_section
  的 5 处调用同步改名）；29 个跨文件符号公开化去下划线
  （editProxy、exportBackup、DavServerList、TokenDialog 等），
  新公开 Widget 补 `super.key`；settings_page 去 part 指令改
  import 10 个新文件，并清掉 13 个因 dialogs 迁出而不再需要
  的导入（proxy_config、dav 模型、artwork、danmaku 三件、
  external_players、local_relay、xunlei_login_dialog、
  dav_browse_page 等）。网盘账户/迅雷/代理等对话框只搬运
  不改行为。

## 2. 拆分口径与红线

- 不改目录、不改上游同名文件名：artwork/play_diagnosis 原
  文件保留为库主文件，新 part 文件为本地独有命名；
  dialogs.dart 是本地 part 文件，独立成库的新文件用
  `settings_*` 本地独有命名。
- 每项机械搬运：切片逐行复制，改动只有接线（part 指令、
  extension 包裹、静态引用限定、符号公开化、import 裁剪）。
  dialogs 切片覆盖率脚本校验：3–2212 行无遗漏非空行。
- 未动项：viewer_identity、Web/macOS 平台层、Boss 键
  （只搬了它的设置对话框文件位置，功能与去留未动）、
  history_page 水波纹（留 B4）。

## 3. 验证

- `flutter analyze`（全仓）：No issues found。
- 本地全量 `flutter test`：+1464 ~53 −2，2 失败为已知
  runtime_direct JVM 本机用例（仅 Windows/macOS 通过，CI
  Windows 绿），与 v3.4.2 基线一致。golden 在全量内本地跑
  零 diff（CI 跳过 golden，平台字体渲染差异，已知机制）。
- 拆分直达测试：artwork_episode_stills / play_diagnosis /
  play_diagnosis_ui 先行单跑 38/38 过；settings dialogs 由
  B1 smoke（代理/弹幕样式/弹幕接口三对话框 + 设置整页四分页）
  在全量内覆盖。
- 本机环境注记：VM 重置后缺 libgtk-3-dev/libxi-dev，
  native assets hook 编译失败导致 flutter test 起不来；
  从 apt 缓存 deb 装回后恢复（与代码无关）。

## 4. 没动的

14 内置源；无直播/TV/一起看/功能 tab/推送；导入与选择器
只在设置；审计跳 JAR；直播过滤；网盘登录保留；换源保集
保进度；安卓平板适配。viewer_identity、Web/macOS 平台层、
Boss 键去留、history_page 水波纹（留 B4）未动。

## 5. 发版

tag `v3.4.3` → `08c17ed`，远端 main/selective 同步（Git Data
API 复制，5 commit SHA 一致）。自动 Release + 双端构建，
CI 四条全绿（push Liuguang build / Create Release / Build
Android APK / Liuguang build release）。安卓
Liuguang-android-v3.4.3-arm64.apk 85,556,063 B；Windows
Liuguang-windows-v3.4.3-x64.zip 213,173,021 B；直链 Range
206 验证。Release:
https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.3

注：首次打 tag（aaf0a29）CI 格式检查失败——
settings_proxy_dialogs 的 foundation import 是格式化后补加
的、import 顺序不合 dart format。链接未交付，取消在跑构建、
删除 Release 与 tag，修格式（08c17ed）后重新打 tag 发版；
全仓 `dart format --set-exit-if-changed lib test` 已本地
验过 0 changed。
