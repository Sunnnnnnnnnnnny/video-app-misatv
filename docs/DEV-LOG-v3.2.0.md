# 流光 v3.2.0 开发日志与问题处理留痕

> 版本：3.2.0+32 · 分支 `main`（与 `selective/upstream-features` 同步）· 2026-12-18
> 事实来源：Boss 2026-12-18「A+B 一条龙，分两版发」放行整批；
> 研判报告 `upstream-research-2026-12-18.md`（A 批源兼容+小修复已发 v3.1.1，
> B 批桌面扫码桥+字幕选单发 v3.2.0）。上游 yagami-hue/MisaTV main 到
> `4b0368b`，最新 release 仍 v1.6.0。本版选择性合并，非全量 merge。

## 1. 取（B 批 4 项，10 个上游提交，逐项来源与适配点）

1. **#68 Windows JAR 蜘蛛播放扫码授权**（上游 `524f135` + `79bb208` +
   `8f1f171` + `f785d3c`）：播放夸克/夸父、UC 等 JAR 线路时播放器内显示
   蜘蛛扫码授权弹窗，收到二维码才延长取流等待，同源换集串行复用已授权
   JVM 不重复扫，独立播放窗口同样可扫。含 Java 桩大补与
   `jar_spider.dart`/`spider_host.dart`/`spider_dialog_view.dart`/
   `detail_page.dart`。适配：
   - `main.dart` 保留 `JuJuApp` 并接 `installSpiderDriveLogin`；
   - `jar_spider.dart` 保留 fork 代理重写（host-only，`isHostProxyUrl`）
     与首页兜底 `mergeHomeItems`；AList 登录 fork 已删不带回，只取
     `scanAttempt`/`onActionHost` 等扫码链；
   - `spider_host.dart` 恢复 stdout 事件通道（`_outSub`/`_onLine`/
     `onEvent` setter + pending 事件队列），删 fork 重复的 `onEvent`
     字段与过期注释，`close`/`killNow` 补 `_outSub` 取消；
   - Java 桩源码恢复上游版（fork 此前删桌面桥时连源码一并删，只剩
     `stubs.jar` 二进制；`SpiderHost.java` 取上游版恢复 UiBridge 接线，
     fork 版与上游的差异仅为删桥 + 注释改名，无功能分叉）；
   - `79bb208` 的 `prepare_windows_runtimes.ps1` shims 同步段原样取
     （CI 缓存 key 已钉死，改脚本不失效运行时缓存），
     `docs/DEVELOPMENT.md` 兼容层发布节取并把 `MisaTV.exe` 改
     `Liuguang.exe`。
2. **#83 桌面内嵌字幕选单+中文优先+字幕记忆**（上游 `5845bbc`）：新增
   `embedded_subtitle.dart`、`track_language.dart`、`subtitle_menu.dart`、
   `subtitle_part.dart`；`danmaku_part.dart` 字幕代码迁出对 fork 版生效；
   `cast_part` 音轨语言标签改用 `trackLanguageLabel`。适配：
   - 新文件 import 为 `package:flutter/...`，不引入 material_ui；
   - `subtitle_menu.dart` 不带上游 `player_sheet.dart`（绑
     immersive/TV 遥控语义，fork 已删），改 fork 底部面板 + ListTile，
     API 与返回契约不变；
   - `player_page.dart` 只取字幕相关（丢 PlayerMenuEntry 聚合菜单、
     immersive/party import），保留 fork 底栏字幕按钮与
     `chrome_visibility`/`seek_gesture`；
   - 字幕记忆用 `persistentEpisodeIndex`（历史占位列表时用原集下标），
     集数保持换源 `matchEpisodeIndex`（按集名/集号匹配、缺集不回退
     第 1 集、保留播放位置）未动；
   - 测试包名改 `juju`，去掉 `live_service`（fork 无直播）。
3. **#79 Windows emoji 播放路径修复**（上游 `f72d5d6`）：搭 #68 分流点，
   UTF-8 参数副本经环境变量传、SpiderHost 恢复。适配：AList prompt
   不带回，`_runProcess` 只加 `environment`。
4. **#80 Windows 我的云盘 JAR 原生配置扫码**（上游 `6fea27b` +
   `d1d86ef` + `107f61d` + `7cf731c`）：「我的云盘」对支持配置中心的
   JAR 源调用蜘蛛自身 action，Flutter 展示账号列表+二维码、点击/取消
   回传，独立 JVM 会话、DPAPI 保存蜘蛛配置跨进程读。适配：
   - `spider_action_opener.dart` 桌面不再 `return false`——Windows
     配置中心/QR 登录走原生桥不再回落（macOS 仍回落宿主面板）；
   - `jar_spider.dart` AList props 不带回；JNA 定位方法 fork 随 AList
     登录一并删了，恢复上游实现并改名 `_jnaJar`（Windows 凭据桥/
     配置持久化依赖，非 AList 功能），补 `bundled_runtime` import；
   - Java 桩 `LinearLayout`/`TextView`/`UiBridge` 恢复上游版；
   - 测试包名改 `juju`；`jar_configuration_dialog_test` 的 dart 路径
     上游写死 `dart.exe`（Windows CI），改平台感知（Linux 无后缀），
     本机可真跑首条用例。

## 2. 跳 / 缓

- 跳过：#84 直播线路恢复、#75/#76/#77 TV 系列、#71 push/剪贴板播放
  （绑功能 tab）。
- 暂缓：#88 material_ui 迁移（单独评估）、#73 下一集预热（需去
  Features 绑定改造）、#52 WebDAV 选择性分享订阅（等 Boss 拍板）、
  #85 跨 profile 收藏源（选择器设计先对齐）。
- 此前 defer 的「desktop action() native-dialog bridge」由 #68+#80
  关闭：桌面配置中心/QR 登录与安卓在蜘蛛扫码链上基本对齐。

## 3. jar 重编与同步（本批关键）

- 恢复缺失 Java 桩源码（上游 `7cf731c` 版：AlertDialog、graphics/*、
  drawable、SimpleEditable、Window/WindowInsets、Button/CompoundButton/
  EditText/Switch、AListLoginBridge、DexArrayCopyRepair）。核对：
  `SpiderHost.java` 与上游终版仅差 #79 UTF-8 恢复 11 行，`MyCrypto.java`
  保留 fork 版。
- JDK17（`~/workspace/jdk-17/jdk-17.0.21.1+2`）编译四组类，编译依赖
  自 Maven Central 重新下：gson 2.10.1、org.json 20180813、jna/
  jna-platform 5.10.0、asm/asm-tree 9.5、bcprov-jdk18on 1.78.1、
  okhttp 3.14.9/okio 1.17.5（版本对齐随包运行时）。
- 更新四个 jar（`jar uf` 增量更新，保留仅类文件提供的 stub）：
  - `spider-host.jar` 23,581 → 50,977 字节（SpiderHost* +
    WindowsCredentialStore* + AListLoginBridge* + DexArrayCopyRepair）；
  - `stubs.jar` 291,074 → 324,041 字节（UI 桩 + UiBridge/ViewTree，
    保留原有 SharedPreferences 类与仅类文件 stub）；
  - `prefs-shim.jar` 1,645 → 8,285 字节（SharedPreferences + Editor +
    Mem + Mem$Transaction；classpath 中优先于 stubs.jar）；
  - `shell-shim.jar` 8,315 → 8,464 字节（DexNative）。
- 冒烟：`java -cp spider-host:prefs-shim:stubs:shell-shim:deps SpiderHost`
  类加载正常（ExitGuard 安装）。
- `runtime/shims/` 同步：CI 由 `prepare_windows_runtimes.ps1` 新增段
  无条件从 `assets/jvm/` 复制四 jar；本机 Linux 等效手动同步到
  `runtime/shims/` 并逐个核对 SHA-256 一致（spider-host
  `151799bd…`、stubs `926d1495…`、prefs-shim `33ec7cad…`、
  shell-shim `c17b079e…`）。`runtime/` 不入仓（gitignore），发布包内
  一份由 CI 生成。
- `_shimsRev` 17 → 18（fork 规则：assets/jvm 下 jar 变更必 bump；
  上游链上该值曾到 21，fork 已发布最高 17，定版 18 触发老安装刷新）。

## 4. 硬规则核对（中期自查 + 发版前）

- 14 个内置源不动：`assets/builtin-sources.json` 未改，0827/小马/老刘备
  不删。
- 无直播/TV/一起看/功能 tab 复活：diff 无 immersive/live/TV 文件新增，
  直播站过滤与 `lives` 不导入未触及。
- 选择器只在设置、审计跳过 JAR 站：本批未触及。网盘登录保留且被桌面
  扫码加强（配置中心/QR 登录桌面走原生桥）。
- 集数保持换源逻辑未动；不引入 material_ui/cupertino_ui（pubspec 无
  新增依赖，新文件 import 均为 flutter，grep 无 `package:kniephos`）。
- Apple 风格界面不被冲掉：字幕选单用 fork 底部面板，设置页未动。
- 版本：`pubspec.yaml` 3.2.0+32 与 `lib/core/app_version.dart`
  `kAppVersion='3.2.0'` 同步 bump，README 下载包名同步。

## 5. 测试与 CI

- 本地（Linux VM，Flutter 3.47.9 / Dart 3.13.7）：`dart format lib test
  tool` 0 changed；`flutter analyze` No issues found；
  `flutter test --concurrency=1` 全量 +1344 ~52 -2。2 个失败均为已知
  `runtime_direct_test.dart` JVM 用例（仅 Windows/macOS 过，CI 为最终
  仲裁）；52 skip 中 47 条是 #86 的 js_catvod_compat（Linux 缺
  quickjs_c_bridge.dll，CI windows-latest 真跑）、3 条是
  jar_configuration_dialog 的 Windows-only 用例。本批新增
  embedded_subtitle/player_subtitle_choice/jar_configuration_dialog
  首条用例本机真跑通过。
- CI（GitHub Actions，HEAD `699a65f`）：`Liuguang build` push 轮
  （analyze + test、Build Liuguang Windows）success；Release 创建后
  `Liuguang build` 与 `Build Android APK` release 轮均 success。
  `Create Release on tag` 仍因 RELEASE_PAT 过期失败（已知，Release 走
  API 创建，待 Boss 刷新 RELEASE_PAT）。
- Release v3.2.0 双包（API 创建，资产已核对存在且直链 HEAD 200、
  Content-Length 与资产大小一致）：
  `Liuguang-android-v3.2.0-arm64.apk` 85,347,452 字节（约 81.4 MiB）；
  `Liuguang-windows-v3.2.0-x64.zip` 212,956,258 字节（约 203.1 MiB）。
  Windows 包比 v3.1.1 大约 464KB，与四 jar 重编增量（约 +70KB 未压缩）
  及 runtime/shims 新增四 jar 副本相符。
- 远端 main 与 selective/upstream-features 同步到 `699a65f`，
  tag `v3.2.0` 指向同一提交（逐 SHA 核对一致）。

## 6. 真机待验（Windows 为主）

- Windows 夸克/UC JAR 线路各扫码一次能播；同源换集不重复扫。
- 「我的云盘」配置中心账号列表能打开、扫码后列表刷新、取消能关。
- 桌面字幕选单：多语言视频自动选简中，可手动选/关/加载本地/在线搜，
  换集记忆生效。
- emoji 路径源（小雅 AList 类含 🔥 路径）Windows 取链能播。
- 覆盖安装后兼容层刷新（_shimsRev 18）：旧 userdata 数据完好。
