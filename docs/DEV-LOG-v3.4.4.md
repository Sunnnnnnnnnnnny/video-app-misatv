# 流光 v3.4.4 开发日志与问题处理留痕

> 版本：3.4.4+39 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 批准「B1 到 B6 全部排上，一批
> 一版慢慢做」，本版为 B4（build 瘦身，审计报告
> refactor-audit-2026-12-21.md 后续批次方案第四批）。
> 除 history 水波纹修复外行为/视觉零变化，纯搬运 + 接线调整。

## 1. B4 做了什么（5 个 commit）

- **`0b75b73` history_page 水波纹修复**：B1 抓出的同款问题
  （带底色 Container 直接包 InkWell，水波纹画在更外层 Material
  上被卡片底色盖住）当时留到 B4。卡片内加透明 Material
  （`MaterialType.transparency`）隔开，底色/圆角/布局零变化。
  补 smoke 结构断言（InkWell 须有透明 Material 祖先）；顺带给
  search/home 两页补整页装配 smoke（此前无直接用例）。
- **`26a403e` settings build 外提**：build 单方法 1,290 → 130 行，
  主文件 1,756 → 599 行。四分页 16 个分组外提为 StatelessWidget
  到本地独有 part `settings/settings_page_sections.dart`
  （1,243 行）：Kazumi 规则/账户卡片/外观/界面与首页/播放行为/
  解码内核/缓冲与缓存/画面与播放器/下载与网盘/协同与媒体/网络/
  字幕与弹幕/运行时组件/性能/隐私与快捷键/关于。耦合实测干净：
  状态只经 `AppState app` 参数，回调只有网盘账户/WebDAV/
  检查更新三个 + `playSectionKey` + `isWindows`；Kazumi 导入、
  字体包等同库 part 顶层函数直接可用。同库 part 使
  `_Section`/`_ActionRow` 等私有符号无需公开化。网盘登录、
  Boss 键入口只搬运。
- **`d88cd18` detail build 外提**：build 432 → 209 行。错误态/
  选集面板（线路 chips/目录/选集网格/无剧集提示）/演职员面板
  外提为 `_DetailErrorState`/`_EpisodeSection`/`_CastSection`
  到本地独有 part `detail_page_sections.dart`；回调经参数
  （needsLogin/onFlagSelected/onTapEpisode/onSearch）。顺手删
  外提后无用的 `theme` 局部变量。
- **`ffb957c` search build 外提**：build 450 → 242 行。搜索框/
  搜索全部站开关分组/置顶行/最近搜索标题与 chips/无结果空态/
  结果网格外提为 7 个 widget 到 `search_page_sections.dart`。
  搜索全部站默认关未动。空态 `selectedSource.error` 补 `!`
  （原局部变量类型提升在字段访问上不成立，行为一致）。
- **`a9d2cc9` home build 外提**：build 534 → 248 行。网盘配置
  回落页/目录面包屑/刷新提示条/海报网格/回到顶部按钮外提为
  5 个 widget 到 `home_page_sections.dart`。平板列数与安卓
  竖屏至少 3 列的 gridDelegate 计算仍留在 build 后传入。

## 2. 拆分口径与红线

- 不改目录、不改上游同名文件名：四个主文件保留为库主文件，
  新 part 文件为本地独有命名（`*_page_sections.dart`）。
- 机械搬运：脚本切片逐行复制 + 去缩进 + widget 包裹，改动只有
  接线（part 指令、构造参数、标识符改名）。不改布局参数/
  样式/文案/交互，禁止顺手优化行为；状态与回调经参数传递。
- 四页耦合均在预期内，无一页停下。未动项：viewer_identity、
  Web/macOS 平台层、Boss 键去留；14 内置源、无直播/TV/
  一起看/功能 tab/推送、导入只在设置、选择器只在设置、
  审计跳 JAR 站、直播过滤、网盘登录、换源保集保进度、
  安卓平板适配均未碰。

## 3. 验证

- `flutter analyze`（全仓）：No issues found。
- 全仓 `dart format --set-exit-if-changed lib test`：0 changed
  （推前必跑，B3 教训）。
- smoke 三文件 23/23 过（B1 的 20 + 本版新增 3：history 卡片
  结构、search 整页、home 空态；settings 整页四分页切换与
  detail 选集面在内）。
- 本地全量 `flutter test`：+1467 ~53 −2（基线 1464 + 本版
  3 条 smoke；2 失败为已知 runtime_direct JVM 本机用例，
  仅 Windows/macOS 通过，CI Windows 绿；golden 在全量内
  本地零 diff，CI 跳过，平台字体差异，已知机制）。

## 4. 发版

- 版本 3.4.4+39（pubspec 与 kAppVersion 同步）。
- 包名 `Liuguang-android-v3.4.4-arm64.apk` /
  `Liuguang-windows-v3.4.4-x64.zip`，打 v3.4.4 tag 自动
  Release + 双端构建。CI 结果、双包大小、直链验证见发版补记。
- 真机清单 v3.4.4 版：本版新项在前（历史水波纹、四页逐页
  打开无异），旧勾选保留。
- 下一批 B5：AppState 门面外包渐进（按域拆 ChangeNotifier，
  门面保 API，先同步/流转/媒体库尾段）。

## 5. 发版补记（2026-12-21）

- tag `v3.4.4` 指向 `4600e27`（6 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build）、Create Release
  on tag、Build Android APK（release）、Liuguang build
  （release，Windows）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.4
  - 安卓 `Liuguang-android-v3.4.4-arm64.apk` 85,558,855 字节
  - Windows `Liuguang-windows-v3.4.4-x64.zip` 213,177,529 字节
  - 双包直链 Range 请求均返回 206 验证通过。
- 真机清单 v3.4.4 版 68 项（本版 4 新项在前、旧勾选保留）：
  workspace/proactivity/liuguang-v3.4.4-verification-checklist.html
