# 流光 v3.1.0 开发日志与问题处理留痕

> 版本：3.1.0+30 · 分支 `main`（与 `selective/upstream-features` 同步）· 2026-12-15
> 事实来源：用户 2026-12-15「APP图标改了，你设计个好看的，名字也改了，太俗」；
> 同日从四套方案（幕间 / 帧间 / 流光 / 夜场）中选定第三套「就第三个吧」

## 1. 总览

v3.0.9 发版当天，用户嫌「聚剧」太俗，要求改名 + 换图标。设计了四套
名字与图标成套的方案，用户选**流光**：深炭底、一条蓝紫光带弯成播放键。
本版只做改名与换图标，没有功能改动；覆盖安装即可，数据都在。

## 2. 改名范围

用户可见处全改：

- Android 应用名（AndroidManifest label）「聚剧」→「流光」，加 roundIcon。
- Windows：窗口标题、exe 名 `JuJu.exe` → `Liuguang.exe`
  （`windows/CMakeLists.txt` BINARY_NAME、runner 标题与 Runner.rc 版本信息）。
- 应用内文案：标题栏/侧边栏/关于页/设置/欢迎条款/托盘菜单与提示/
  设备流转面板/同步页/导入与备份说明/更新安装提示/播放器窗口标题等，
  `lib/` 内「聚剧」逐处判断后替换（日志横幅、验证码 JS 日志前缀一并改，
  后者与日志过滤的 `contains('[流光]')` 同步）。
- 包文件名：`JuJu-android-…` / `JuJu-windows-…` →
  `Liuguang-android-…` / `Liuguang-windows-…`
  （build.yml / build-android.yml；release-tag.yml 无包名）。
  检查更新按扩展名 + 平台词挑资产、不认包名前缀
  （`update_service.dart` 核实过），旧版聚剧也能发现并下载流光的包；
  更新下载的兜底文件名同步改 `Liuguang-$version.zip`。
- README 标题与下载说明（顺带把内置源数量 13 更正为 14）、
  pubspec 描述、web 标题/manifest、macOS 显示名（不发包，保持一致）、
  内置源清单 `app` 字段与清单版本 3.1.0（源条目不变）。

## 3. 刻意没改的（内部标识与数据路径）

- **applicationId `com.juju.player`**：保覆盖升级与全部本地数据。
- Dart 包名 `juju`、仓库名 `video-app-misatv`、签名：不动。
- **WebDAV 远端目录名仍是「聚剧」**：设置里存 `/JuJu/sync.json`、
  发请求前映射成服务器上的「聚剧」目录（`dav_service._serverPath` /
  `sync_settings.normalizeRemotePath`）。这是用户 WebDAV 服务器上的真实
  数据路径，改名会让已有同步数据成孤儿、两台设备各写各的；与当年
  MisaTV→聚剧 沿用目录同一道理。结论：保留旧路径名不动，仅补注释
  说明原因。相关单测（webdav / sync_webdav / sync_bundle）期望不变。
- 导出日志的「下载/聚剧」公共目录：保留，旧导出文件还在原地，
  设置页文案如实写「导出到下载/聚剧」。
- 网盘占位昵称/用户名「聚剧」与凭据种子 `聚剧:<provider>:<token>`
  （spider_env 与 SpiderHostPlugin 两侧一致）：保留，免得网盘侧当成
  新设备、deviceId 变化。
- 局域网发现协议标识 `'app': 'JuJu'`：保留，新旧版本设备流转仍能
  互相发现；设备名缺省显示改「流光」。
- User-Agent `JuJu/2.0`、互斥量名、字体族名、备份格式 `juju-backup`：
  内部标识，保留；旧版聚剧的设置备份照常导入，备份文案写明兼容。

## 4. 图标

- 原图：AI 生成概念图（1600×1600，深炭外底 + 内圆角方块 `#211F27`
  + 蓝紫光带）。处理：裁内方块（x136–1463 / y141–1460 实测几何）、
  外底色四角补成内底色，得到满幅母图
  `docs/icon/liuguang-icon-1024.png`；光带在圆形遮罩内完整不裁
  （母图与遮罩预览均已目检）。
- 全套派生：Android mipmap 五密度（48–192）；新增 adaptive icon
  （`mipmap-anydpi-v26/ic_launcher.xml`，背景色 `#211F27` 与原图底色
  一致、前景图 432px 按 80% 缩放留安全区，方形边缘不可见）；
  Windows 多尺寸 `.ico`（16/24/32/48/64/128/256）；
  `assets/images/app_icon.png`（应用内 logo 与托盘图标）；
  web 图标与 maskable（底色改深炭，不再是旧脚本的白底）。
- `tool/make_icons.ps1` 默认源图指向新母图（旧默认路径
  `docs/icon/juju-icon-1024.png` 本就不存在，一并修正）。

## 5. 验证状态（如实）

- 图标母图、adaptive 圆形遮罩、legacy 圆形遮罩预览已目检，光带完整。
- flutter analyze 干净（本地单测被本机缺 GTK 开发包挡住，靠 CI 验证）。
- 真机桌面图标、覆盖升级后数据完好，待用户装上确认。
- 发版补记（2026-12-15）：推送走 REST API 复制提交，改名与版本
  2 个提交（`0c019c5`、`a5c8631`）SHA 与本地一致。push CI 首跑
  analyze+test 过、Windows 构建挂在准备随包运行时：改名改了
  `prepare_windows_runtimes.ps1` 注释，运行时缓存 key
  （hashFiles）随之变化、483MB 缓存未命中，CI 全量重下时华为镜像
  JDK 大文件下载中途断连（ResponseEnded）连失败两次。处理：
  下载函数加 curl 重试（`72d8524`），并把缓存 key 钉回旧值命中
  已有缓存（`63cfb2a`，脚本注释里写明下载地址变更时手动换 key）。
  之后 push CI run 49497776467 全绿。tag v3.1.0 指向 `63cfb2a`，
  main 与 `selective/upstream-features` 同步。release-tag.yml
  如预期失败（RELEASE_PAT 失效），Release 用 API 创建，release
  事件触发双构建：安卓 run 49500088547、Windows run 49500088530
  均 success。双包已挂 Release 并验直链 HTTP 200：
  `Liuguang-android-v3.1.0-arm64.apk` 85,246,850 字节，
  `Liuguang-windows-v3.1.0-x64.zip` 212,474,139 字节。
  Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.1.0

## 6. 发版方式

仓库 secret `RELEASE_PAT` 已失效（v3.0.8 时确认），release-tag.yml
自动发版会失败；与 v3.0.8 / v3.0.9 相同，推送走 GitHub REST API
复制提交，CI 打安卓 + Windows 双包，Release 用 API 直接建并挂包。
不动任何 secret，等用户有空在仓库 Settings 里刷新 RELEASE_PAT。
