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
- **包名带版本号**：`JuJu-windows-v2.0.0-x64.zip`、`JuJu-android-v2.0.0-arm64.apk`，CI 直接按 `pubspec.yaml` 的版本生成。

## [0.1.2] — 2026-12-05

- 内置源精简到 17 个点播源，删除全部直播源与 `live_import_urls`；只留剧集 / 电影 / 综艺。
- 随机闪退修复（8 项）：首启导入错峰、导入后跳过刷新、JAR 预热延后懒启动、聚合搜索并发下调、更新检查指回本仓库、本地中继启动失败不阻塞启动、空列表崩溃修复、镜像订阅去重。
- 包名带版本号：Android 与 Windows 安装包的文件名开始带版本号（`android-v0.1.2-arm64.apk` / `windows-v0.1.2-x64.zip`）。

## [0.1.1] — 2026-12-05

- Lint 修复（`builtin_source_tiles.dart` 的异步 `BuildContext` 使用加 `mounted` 检查）；Windows 与 Android 包重新挂到 Release 上。

## [0.1.0] — 2026-12-05

- 首版：fork 落地，28 个内置源，Windows 与 Android 安装包发布。
