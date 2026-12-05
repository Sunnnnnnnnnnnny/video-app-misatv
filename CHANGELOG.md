# 更新日志

## [2.0.0] — 未发布（`refactor/vod-only` 分支开发中）

### 改动

- **直播全部移除**：直播源、直播页、EPG、回看、TVBus（含 Go 引擎与 Java 包装）、自定义直播 UA、直播导出、TV 风味（Gradle `tv` flavor、`main_tv.dart`、`build-android-tv.yml`）全部删除；点播代码不动（Phase 1）。
- **改名为聚剧（JuJu）**：应用名、Android 包名 `com.juju.player`、Dart 包名 `juju`、版本号 2.0.0；新图标（深红底白「聚」字）；旧版数据不迁移（Phase 3）。
- **内置源清单 v2.0.0**：`assets/builtin-sources.json` 成为唯一事实来源，只留 17 个剧集 / 电影 / 综艺点播源（Phase 2）。
- **启动不再自动导入**：改为设置 → 内置源手动点「导入默认源」，逐条上报进度，失败的源名逐条列出，永不静默跳过；导入后每 6 小时自动更新（Phase 2）。
- **启动自动清理旧直播订阅残留**：只删无点播站点的纯直播档案，混合配置与内置点播源保留（Phase 2）。
- **多仓懒加载**：多仓订阅只启用第一个子仓，其余子仓切换时才拉取（Phase 2；原项目 #44 的 ANR 根因）。
- **123pan 更新链接删除**：更新只走 GitHub Releases，更新弹窗与设置页里的网盘入口一并删除（Phase 3）。
- **旧版数据迁移删除**：不再搬运旧版应用数据目录；v2.0.0 是全新安装，旧版请卸载后重装（Phase 3）。
- **循环依赖解除**：`AppState` 与内置源模块之间的循环 import 已拆开，依赖改为单向（Phase 3）。
- **Firebase Crashlytics 接入**（含 Android NDK 原生崩溃上报）：未配置 Firebase 时静默关闭，不影响启动与使用；启用步骤见 README「崩溃上报」（Phase 3）。
- **README 重写，CHANGELOG.md 新增**；`FORK-NOTES.md` 与 `PUSH_TO_GITHUB.md` 删除，历史合并到本文件；macOS 构建工作流删除，macOS / Web 不在发布范围（Phase 3）。
- **包名带版本号**：`JuJu-windows-v2.0.0-x64.zip`、`JuJu-android-v2.0.0-arm64.apk`，CI 直接按 `pubspec.yaml` 的版本生成；Actions artifact 名同样带版本号，发版后不用再手动改名（Phase 4B）。
- **启动与搜索（Phase 4A）**：JAR 预热改为按需懒启动、`ConfigParser` 移出主 isolate、`loadNative` 移出平台主线程；聚合搜索超时取消、结果流式回填、内存水位限流；中继 `do=pan` 缺 shareId 时报 400 而不是 Cookie 错误；代理 CONNECT 隧道一侧 abrupt 关闭后仍能服务新隧道。
- **播放器与嗅探（Phase 4A）**：悬停不再自动隐藏播放控制、按钮文字不再被裁；嗅探改为手动确认的 WebView；蜘蛛错误直接展示而不是静默失败；首页加搜索入口。
- **广告与入口（Phase 4A）**：过滤配置注入的横幅广告；WebDAV / 备份入口常驻可见。
- **平板适配（Phase 4A）**：首页海报网格按平板列数自适应、详情页双栏、播放器按钮加大点击区、设置页内容宽度放宽到 1160dp；完整的设置页双栏布局仍是后续项（见下）。
- **测试（Phase 4A）**：补了 `parseAsync` 与 `parse` 一致性、多仓探测、平板断点与列数、搜索 All 计数与过滤、JAR 超时取消与内存水位、文件夹源端到端、中继 `do=pan`、代理隧道、备份导出回环等用例。
- **CI 与发布（Phase 4B）**：`flutter analyze` 在 Android 构建里改为阻塞（之前 `|| true` 不阻塞）；打 tag 建 Release 改用 `RELEASE_PAT` secret（fine-grained PAT，Contents 读写）——`GITHUB_TOKEN` 建的 Release 不会触发构建工作流，之前 Release 会一直空着挂不上包；缺失 secret 时工作流直接失败并提示补 secret（见 README「开发」一节）。
- **R8 与 16KB（Phase 4B）**：R8 宿主类检查清单从 11 个扩到 18 个（补上 `PythonHostPlugin`、`MainActivity` 等 proguard 有 keep 但 CI 没查的类；`catvod.spider.Proxy` / `Init` / `DexNative` 只在加固壳 dex 里，不在 APK dex 里，故不列）；新增 16KB 页大小校验（`tool/verify_16kb_alignment.py`，CI 对每个新包重验；v0.1.2 APK 实测 22 个 `.so` 全过，`p_align` 均为 `0x4000` / `0x10000`）。
- **设置页拆分与导入归一（Phase 4B）**：`settings_page.dart` 从 2549 行拆到 2210 行，「订阅配置」分组移到 `settings/import_section.dart`、「数据（备份）」分组移到 `settings/backup_section.dart`；「导入默认源」只剩一份实现（设置页顶部按钮与「内置源」分组共用）；本地导入（JSON / PY / 本地包）的选文件与反馈逻辑只剩一份（导入弹窗与设置页按钮共用，成功提示文案统一）；删掉 `_loadImportUrl` 里从未被使用的 jsDelivr 探测循环（镜像回退本来就在 `AppHttp.getText` 里）。
- **未删的东西（Phase 4B 核实过）**：`gbk_codec` 与 `charset` 都在用（前者供网络 / JS 蜘蛛解 GBK，后者供字幕解码），两个依赖都保留；`MiSans-Demibold` / `Heavy` 字重文件仍保留在仓库里（有意为之，见 `pubspec.yaml` 注释）；`assets/jvm/shell-real/` 里没有 jar，只有说明文件，无可删。
- **残留直播字样清理（Phase 4B）**：删掉无人调用的 `FileDialogService.liveType`；导入弹窗与首次启动协议不再提直播源（蜘蛛层的 `live()` / `liveContent` 保留，供游戏直播分类用；标题去前缀与源发现里的「直播源」匹配是点播逻辑，保留）。

## [0.1.2] — 2026-12-05

- 内置源精简到 17 个点播源，删除全部直播源与 `live_import_urls`；只留剧集 / 电影 / 综艺。
- 随机闪退修复（8 项）：首启导入错峰、导入后跳过刷新、JAR 预热延后懒启动、聚合搜索并发下调、更新检查指回本仓库、本地中继启动失败不阻塞启动、空列表崩溃修复、镜像订阅去重。
- 包名带版本号：Android 与 Windows 安装包的文件名开始带版本号（`android-v0.1.2-arm64.apk` / `windows-v0.1.2-x64.zip`）。

## [0.1.1] — 2026-12-05

- Lint 修复（`builtin_source_tiles.dart` 的异步 `BuildContext` 使用加 `mounted` 检查）；Windows 与 Android 包重新挂到 Release 上。

## [0.1.0] — 2026-12-05

- 首版：fork 落地，28 个内置源，Windows 与 Android 安装包发布。
