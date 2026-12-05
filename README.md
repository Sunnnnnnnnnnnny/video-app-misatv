# 聚剧（JuJu）

**聚剧：只看剧集、电影、综艺的点播播放器，自用。**

多源聚合点播：内置 17 个剧集 / 电影 / 综艺点播源，聚合搜索、换源集数不变、进度断点续看。没有直播，没有电视台。

## 下载

到 [Releases](https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases) 下载最新版：

| 平台 | 安装包 | 说明 |
| --- | --- | --- |
| Windows x64 | `JuJu-windows-v2.0.0-x64.zip` | 解压即用（绿色版，数据在解压目录的 `userdata` 里） |
| Android arm64 | `JuJu-android-v2.0.0-arm64.apk` | 直接安装；首次安装需允许“安装未知应用” |

> 包名里带版本号（`v2.0.0`）：每次发版都换新包名，下载时认准版本号，别下到旧版。

## 支持平台

- Windows 10 及以上（x64，主目标平台）
- Android 10 及以上（arm64）
- macOS 与 Web 不在发布范围：代码里保留了对应目录，但 CI 不构建、不发包；Web 仅用于界面预览，播放能力受浏览器编解码与跨域策略限制。Linux 没有 Flutter runner 或发布包。

## 功能

- **17 个内置点播源**：剧集 / 电影 / 综艺（见 `assets/builtin-sources.json`），首次使用在设置 → 内置源点「导入默认源」手动导入；导入逐条上报进度，失败的源名逐条列出，不静默跳过。
- **内置源自动更新**：每 6 小时静默回源一次（设置 → 内置源可关）；另有「立即检查更新」手动触发。
- **发现新源**：设置 → 内置源 → 发现新源，从追剧清单里找新的 TVBox 配置，逐条校验后由你确认导入。
- **聚合搜索**：多源并发流式返回，CMS / JS / PY / JAR 各自独立并发，按名称 + 年份去重并标注来源。
- **换源集数不变**：看第 12 集换线路 / 换源还是第 12 集，进度留在同一秒；新源没有第 12 集时不自动跳回第 1 集（见 `test/episode12_switch_test.dart`）。
- **断点续看**：播放进度、收藏、历史、搜索历史都记在本地。
- **播放**：倍速、全屏、多音轨、6 种画面比例、跳过片头片尾、长按临时倍速、桌面小窗、独立播放器窗口（沉浸观影模式下不生效）。
- **弹幕与字幕**：弹幕（28 个内置接口 + 自定义）、外挂字幕（SubtitleCat / assrt / 自定义 API）。
- **豆瓣补全**：封面 / 简介 / 评分 / 演职员 / 相关推荐 / 影评。
- **网盘**：夸克 / UC / 百度网页扫码登录，115 / 哔哩手动粘贴 Cookie；网盘直链播放、夸克会话刷新。
- **磁力（BT）**：内置 aria2c sidecar，边下边播、按体积与集名选片。
- **一起看**：Syncplay 公共服务器跨网同步播放进度，加密邀请码一键加入。
- **本地中继**：`127.0.0.1:9978`，UA / Referer / Cookie 注入、m3u8 去广告、网盘直链、WebDAV、BT 取流。
- **外观**：浅色 / 深色 / 跟随系统、5 种主题色、沉浸观影模式；桌面端自绘无边框标题栏、老板键 / 托盘。
- **备份**：设置 / 订阅 / 收藏 / 历史可导出导入。

不在范围：直播（已在 v2.0.0 移除）、音频源码直通与超分辨率（播放内核未提供对应接口，不做假开关）。

## 使用

1. **首次打开**：设置 → 内置源 → 点「导入默认源」，等 17 条导入完成（失败的会逐条列出来，可以稍后重试或单独删掉）。
2. **搜片**：首页搜索框输入片名，聚合结果按来源标注；点一部进详情页选线路、选集播放。
3. **换源**：播放卡住或某集缺失时，在详情页换线路 / 换源，集数与进度保持不变。
4. **删源**：设置 → 订阅配置，长按一条订阅可删除；体检后可一键删失败源。删掉的订阅不会被自动更新复活（墓碑机制）。
5. **更新**：启动后如有新版本会弹窗，点从 GitHub Releases 取对应平台的包；什么都不保存，下次启动还会再弹。

## 常见问题

**Q: 某个源打不开 / 搜不出结果？**

A: 第三方源经常失效或换地址。先在设置 → 内置源点「立即检查更新」让它回源一次；还不行就删掉这条订阅，等内置源清单更新，或用「发现新源」找替代。源的内容与可用性由源提供方负责，本软件不担保。

**Q: 为什么没有直播 / 电视台？**

A: v2.0.0 起只做点播：直播功能与直播源已全部移除，应用里也没有直播入口。想看直播请用别的软件。

**Q: 为什么启动不自动导入内置源？**

A: 启动时同时导入 + 刷新 + 预热是之前随机闪退的主因（订阅一多就把低内存手机拖垮）。v2.0.0 起启动不再自动导入，改由你在设置里手动点一次「导入默认源」；导入后每 6 小时自动更新，不用再管。

**Q: 从旧版（v0.1.x）升级，数据还在吗？**

A: 不在。v2.0.0 换了应用名与包名（Android：`com.juju.player`），旧版是一只独立应用，数据不会迁移：请卸载旧版、全新安装本版，订阅在设置里重新点「导入默认源」。旧版的设置备份文件也不能直接导入新版。

**Q: 第一次进 JAR / 加固壳源为什么要等几分钟？**

A: 首次要下载并初始化 JVM / 解包加固壳，之后走缓存快路径，不用每次都等。

**Q: 为什么网盘播放要求先登录？**

A: 网盘直链需要登录后的 Cookie 才能取到；夸克 / UC / 百度在设置里扫码登录一次即可，115 / 哔哩手动粘贴 Cookie。

**Q: 少数影片里有广告？**

A: 广告来自源站提供的片源本身；本地中继会对 m3u8 做去广告改写，但不能保证全部去掉。换一条线路通常就没有了。

**Q: 支持库和软件更新走什么下载线路？**

A: GitHub 资产统一走 `https://gh-proxy.com/` 加速，直连只作兜底；更新只走 GitHub Releases，没有网盘下载入口。

## 屏幕截图

<table>
<tr>
<td><img alt="home" src="docs/screenshots/home-dark.png" width="520"></td>
<td><img alt="immersive-spotlight" src="docs/screenshots/immersive-spotlight.png" width="520"></td>
</tr>
<tr>
<td align="center">首页 · 分类与海报流</td>
<td align="center">沉浸观影 · 首页聚光卡</td>
</tr>
<tr>
<td><img alt="immersive-library" src="docs/screenshots/immersive-library.png" width="520"></td>
<td><img alt="immersive-detail" src="docs/screenshots/immersive-detail.png" width="520"></td>
</tr>
<tr>
<td align="center">沉浸观影 · 横图分行</td>
<td align="center">沉浸观影 · 详情与选集</td>
</tr>
<tr>
<td><img alt="detail" src="docs/screenshots/detail-dark.png" width="520"></td>
<td><img alt="player" src="docs/screenshots/player.png" width="520"></td>
</tr>
<tr>
<td align="center">详情页 · 剧集与演职员</td>
<td align="center">播放器 · 弹幕与详情悬浮层</td>
</tr>
<tr>
<td><img alt="history" src="docs/screenshots/history.png" width="520"></td>
<td></td>
</tr>
<tr>
<td align="center">观看历史 · 断点续看</td>
<td></td>
</tr>
</table>

> 截图里的影片信息与站点名称来自截图时导入的第三方源，仅用于演示界面；本项目不提供、不推荐、也不内置任何源。

## 开发

环境：Flutter 3.47.9（Dart 3.13.7），见 CI（`.github/workflows/build.yml`）。

```bash
flutter pub get
flutter analyze
flutter test

# Windows：先准备随包运行时（JRE / dex2jar / Python / Node / unidbg），再构建
powershell -ExecutionPolicy Bypass -File tool/prepare_windows_runtimes.ps1
flutter build windows --release

# Android：需要 Python 3.12（Chaquopy）；正式签名用 4 个 secret
flutter build apk --release --target-platform android-arm64
```

发布流程：打 tag `v*` 就会自动建 Release（`.github/workflows/release-tag.yml`），随后 Windows 与 Android 构建把带版本号的包挂到该 Release 上。包名必须带版本号（如 `JuJu-windows-v2.0.0-x64.zip`、`JuJu-android-v2.0.0-arm64.apk`），CI 里直接按 `pubspec.yaml` 的版本生成。每次提交与修改都要写清记录，方便回溯（见 [CHANGELOG.md](CHANGELOG.md)）。

建 Release 需要仓库 secret `RELEASE_PAT`：对本仓库有 Contents: Read and write 权限的 fine-grained PAT（classic PAT 用 `repo` scope 也可），在仓库 Settings → Secrets and variables → Actions 里添加，值只填 token 本身。必须用 PAT 而不用 `GITHUB_TOKEN`——GitHub 不让 `GITHUB_TOKEN` 触发其他工作流，用它建的 Release 永远不会触发构建、包挂不上来；缺失 secret 时 `release-tag` 工作流会直接失败并提示补 secret，而不是静默建出空 Release。

实现细节与约定见 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)。

### 崩溃上报

应用接了 Firebase Crashlytics（含 Android NDK 原生崩溃上报），但默认**未配置**：没有 Firebase 配置时上报静默关闭，不影响启动与使用。想启用时，一次性做完下面几步再重新构建：

1. 在 [Firebase 控制台](https://console.firebase.google.com/)新建项目（Blaze 套餐不需要，只用 Crashlytics 的话 Spark 免费套餐即可）。
2. 在项目里添加 Android 应用，包名填 `com.juju.player`，下载 `google-services.json` 放到 `android/app/` 下（不要提交进仓库，`.gitignore` 已排除）。
3. 重新构建并发布一次，之后崩溃会在 Firebase 控制台 → Crashlytics 里看到（区分版本与设备）。
4. iOS / macOS 如需上报，同样在 Firebase 项目里添加对应应用，把 `GoogleService-Info.plist` 放到 `macos/Runner/`（iOS）下并重新构建；Windows 不支持 Crashlytics，崩溃只记本地日志（设置 → 数据 → 运行日志可导出）。

不配 Firebase 也完全能用：只是没有远程崩溃上报。

## 运行前准备

仓库包含源码与大部分资源，但以下两项因体积或版权原因**不随仓库分发**：

| 缺失项 | 表现 | 说明 |
| --- | --- | --- |
| `assets/aria2/aria2c.exe`（仅 Windows） | Windows 磁力 / BT 播放提示引擎缺失 | 见 [assets/aria2/README.md](assets/aria2/README.md) |
| `assets/jvm/shell-real/*.jar` | 两个内置加固壳源改走原生解包（首次慢 20–30 秒） | 见 [assets/jvm/shell-real/README.md](assets/jvm/shell-real/README.md) |

Windows 正式包的 JRE / dex2jar、Python、Node.js 与 unidbg 在构建期准备并随包分发，正常使用不再联网下载。macOS 的 aria2 准备脚本已提供，但 macOS 不在发布 CI 构建范围内。

## 图标

应用图标为本项目自绘（深红底白「聚」字），随本仓库以 GPL-3.0 发布。

## 许可与免责

- 本软件以 GPL-3.0 发布（见 [LICENSE](LICENSE)）；来源说明见 [NOTICE.md](NOTICE.md)；第三方组件与许可见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
- **本软件不拥有、不运营、不担保任何第三方影视源、解析接口或网盘内容**：内置源与用户自行导入的源全部是第三方公开配置，其内容、可用性与合法性由源提供方与用户自行负责；源失效、改地址或下线时，请删源或等清单更新。
- 本软件仅供个人学习使用，不上架、不商用。
