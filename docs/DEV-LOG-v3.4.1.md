# 流光 v3.4.1 开发日志与问题处理留痕

> 版本：3.4.1+36 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 拍板「B1 到 B6 全部排上，一批一版
> 慢慢做」，15:01 放行继续跑测试并按流程发版推进 B1 到 B6。
> 本版只做 B1 安全网补强（审计报告
> refactor-audit-2026-12-21.md 后续批次方案第一批）：关键界面 smoke
> widget test、golden 试点扩围、coverage 基线。生产代码原则上 0 行，
> 唯一例外是 smoke 抓出的一个真 bug 小修（见第 2 节）。

## 1. B1 做了什么

审计结论：测试网「逻辑强、视觉弱」——widget test 占比低、golden 刚
起步、ui/widgets 触达仅 36%、CI 不跑 coverage。B1 先把网补厚，
后面 B2–B6 拆文件时才有回归防线。

- **smoke widget test 新增 20 用例**（3 个新文件）：
  - `test/smoke_pages_test.dart`（7）：detail_page CMS 详情选集面、
    无站点错误态+重试、平板宽屏 834×1112 不溢出；favorites/history/
    downloads/video_downloads 四页空状态（video_downloads 为审计
    点名零触达页）。
  - `test/smoke_widgets_test.dart`（9）：AppleGroup/Row/Pill 渲染点按、
    LibrarySegmentedTabs 在追/收藏切换、VolumeHud 三档、睡眠定时
    弹层选预设/关闭、PosterCard 无图占位+徽标、GlassPanel/SectionHeader
    浅深双色、按键帮助表、移动站点目标对话框。
  - `test/smoke_settings_dialogs_test.dart`（4）：设置页整页装配
    四分页切换；网络代理/弹幕样式/弹幕接口三个对话框打开/取消
    （dialogs.dart 2,212 行此前裸奔，B3 拆分前先有网）。
- **golden 扩围新增 6 场景**（`test/ui_golden_expansion_test.dart`，
  基准图 `test/goldens/ui_*.png` 本地生成）：海报卡网格、Apple 分组
  列表、追片分段条+收藏空状态、玻璃面板+音量 HUD（以上浅上深下
  双色同图）、睡眠定时弹层浅/深各一。加上 v3.4.0 的 6 组 material
  基线，golden 共 12 张。与既有机制一致：平台字体渲染敏感，CI
  （Windows）跳过、本地作回归防线，基准图更新命令写在文件头。
  顺带修测试自身一处：海报网格用例结束前推进 200ms 排空
  PosterImage 的 120ms 延迟 Timer（同 smoke_widgets 处理），
  否则报 Timer still pending。
- **coverage 基线**：本机 `flutter test --coverage` 全量跑出
  `coverage/lcov.info`（不提交，.gitignore 已覆盖），基线数字记
  第 3 节。CI 暂不跑 coverage（审计原案即先建基线；CI 时长与
  Windows 字体差异下 golden 跳过同理，后续批次需要再议）。

## 2. smoke 抓出的真 bug：分组卡片水波纹被底色盖住

设置页整页 smoke 首跑 16 过/4 败，4 败同源 framework 断言：
「ListTile background color or ink splashes may be invisible」。
根因：Apple 分组卡片是带底色的 `Container`（DecoratedBox），内部
ListTile 的背景/水波纹画在最近的 Material 祖先上，被卡片底色
整层盖住——debug 断言报错，release 表现为设置行点按没有水波纹。

定位两处同款容器并小修（单独 commit，CHANGELOG 同步记录）：

1. `_SettingsCard`（settings_page.dart）：卡片 Padding 内加透明
   Material 包住 child。
2. `_Section` 可折叠分组卡片（settings_page.dart）：同款修法——
   这是第一处修完断言仍在的第二处，靠断言里 DecoratedBox
   底色/圆角（白底 radiusGroup 14）反查 radiusGroup 全部引用点
   定位。
3. 同类顺手：`AppleGroup`（apple_widgets.dart，搜索页分组行
   InkWell 水波纹同样被盖）加透明 Material。

视觉底色/圆角/布局零变化，唯一可感知变化是点按水波纹恢复可见
（本应如此）。观察未动：history_page 历史卡片 InkWell 同款被盖，
修它要整卡重缩进（diff 133 行），与 B1 最小改动原则冲突，留
B4 build 瘦身时顺手；不影响功能。

## 3. 验证结果

- smoke 20/20 全绿（修 bug 前 16 过/4 败，4 败即上节断言）。
- golden：扩围 6 场景基准图生成后复跑零 diff；连同 v3.4.0
  material 基线 6 张共 12 张本地全绿（CI 跳过，见上）。
- analyze：无问题（顺手修 smoke 文件一处
  no_leading_underscores info）。
- 全量 flutter test + coverage：1464 过 / 53 skip / 2 败（2 个已知
  runtime_direct JVM 本机失败，Windows/macOS 才过、CI 绿；
  golden 本地跑、CI 跳过）。
- coverage 基线：lcov 覆盖 lib 281/366 个文件，行覆盖 23,035/48,273 = 47.7%；分域 ui/widgets 33.1%（40 文件）、ui/pages 36.9%（34）、services 54.5%（155）、state 39.8%、core 50.5%；19 个 >50 行文件零命中（多为平台/进程本体，本机跑不了）。此为 B1 基线，后续批次以此对照不退步。
- CI 三条全绿：Create Release on tag、Build Android APK（release）、Liuguang build（release + push main，含 Windows flutter test，golden CI 跳过）。tag `00b7fd9`，远端 main/selective 同步至发版补记 commit。
- 双包：安卓 `Liuguang-android-v3.4.1-arm64.apk` 85,554,803 B；Windows `Liuguang-windows-v3.4.1-x64.zip` 213,167,799 B；Release https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.1 ，双直链 Range 请求 206 验证可下载。

## 4. 没动的（铁律核对）

14 个内置点播源未改；无直播/TV/一起看/功能 tab/推送；导入只在
设置；选择器只在设置；审计跳 JAR 站；直播站过滤；网盘登录保留；
换源保集保进度未碰；安卓平板适配未碰；不改目录、不改上游同名
文件名（新增文件全在 test/）；Apple 视觉零变化（水波纹恢复除外，
且为修 bug）。三个小决策（Web/macOS 平台层、viewer_identity、
Boss 键）不在本批范围，未动。

## 5. 后续批次（Boss 已批准 B1–B6 一批一版）

B2 便宜断环+死代码清理 → B3 低风险试点拆分 → B4 build 瘦身 →
B5 AppState 门面外包 → B6 核心路径 part 化。每批 CI 全绿+双包
齐才进下一批；硬阻塞停下汇报。真机清单 v3.4.1 版 57 项
（本版 3 新项在前、旧勾选保留）：
workspace/proactivity/liuguang-v3.4.1-verification-checklist.html。
