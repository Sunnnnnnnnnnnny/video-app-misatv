# 流光 v3.4.5 开发日志与问题处理留痕

> 版本：3.4.5+40 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 批准「B1 到 B6 全部排上，一批
> 一版慢慢做」，本版为 B5（AppState 门面外包渐进，审计报告
> refactor-audit-2026-12-21.md 后续批次方案第五批）。
> 行为/视觉零变化，纯搬运 + 门面转发接线。

## 1. B5 做了什么（1 个重构 commit）

- **`7461215` AppState 尾段三域门面外包**：app_state.dart
  4,347 → 4,117 行。尾段约 334 行按域抽到本地独有新文件，
  AppState 持有域对象并逐方法转发，公开 API 签名一字不变、
  调用方零改动：
  - **同步域** `lib/state/sync_domain.dart`（243 行）：WebDAV
    服务器增删、同步包打包/合并（历史/收藏/片头片尾/订阅
    名称）、同步设置保存、WebDAV 与局域网双向同步、局域网
    地址、流转后历史同步。
  - **流转域** `lib/state/flow_domain.dart`（151 行）：局域网
    同步服务启停、接收端开关与「允许被找到」偏好、临时流转
    开/收。`_lanServerRunning`/`_flowReceiveWanted` 状态随域
    搬走，init 恢复偏好改写域字段。
  - **媒体库域** `lib/state/media_library_domain.dart`（45 行）：
    Emby/Jellyfin 服务器与本地媒体目录增删。
  - **AppException** 挪到 `lib/state/app_exception.dart` 供域类
    与 AppState 共用（避免域类反向 import app_state 形成新环），
    app_state.dart re-export，原有 import 路径不变。
- **宿主接口而非多 ChangeNotifier**：审计分报告明确「不要试图
  拆成多个 ChangeNotifier（UI 订阅面全仓扩散）」。域类是普通
  类，经 `SyncDomainHost`/`FlowDomainHost`/
  `MediaLibraryDomainHost` 接口读写核心状态；接口成员本来就是
  AppState 的公开字段/方法，AppState 实现接口零新增代码（仅
  补 @override 标注）。notifyListeners 仍全部由 AppState 发出，
  抽取前后时机与次数逐处一致（同步 7 处、流转 5 处、媒体库
  4 处），禁止顺手改细粒度通知。
- **机械搬运口径**：脚本按行切片逐行复制，改动只有接线
  （宿主字段加 `_host.` 前缀、构造参数、门面转发）。注释与
  日志文案逐行保留。核心域（源/播放/设置主状态、导入管线、
  备份恢复）本批不动，留后续渐进；三域耦合均在预期内，
  无一域停下。
- **测试补强**：新增 `test/state_domains_test.dart` 9 用例
  （假宿主 + 真 LocalStore）：同步设置归一/落盘/通知一次、
  同步包打包、合并写回与无变化不通知、未选服务器抛
  AppException、未配置跳过流转后同步、流转初始状态与重复
  关闭无操作、偏好恢复、媒体库增删各通知一次。

## 2. 拆分口径与红线

- 不改目录、不改上游同名文件名：app_state.dart 保留为门面，
  新文件为本地独有命名（`*_domain.dart`/`app_exception.dart`）。
  上游以后改尾段同步/流转/媒体库时，落点映射到对应域文件；
  改 AppException 落点映射到 app_exception.dart。
- 未动项：viewer_identity、Web/macOS 平台层、Boss 键去留；
  14 内置源、无直播/TV/一起看/功能 tab/推送、导入只在设置、
  选择器只在设置、审计跳 JAR 站、直播过滤、网盘登录、
  换源保集保进度、安卓平板适配均未碰。

## 3. 验证

- `flutter analyze`（全仓）：No issues found。
- 全仓 `dart format --set-exit-if-changed lib test`：0 changed
  （推前必跑，B3 教训）。
- 域单测 + 既有 WebDAV 同步真流程测试先行通过。
- 本地全量 `flutter test`：+1476 ~53 −2（基线 1467 + 本版
  9 条域单测；2 失败为已知 runtime_direct JVM 本机用例，
  仅 Windows/macOS 通过，CI Windows 绿；golden 在全量内
  本地零 diff，CI 跳过，平台字体差异，已知机制。全量跑的
  途中改了版本号，版本一致性用例当轮假失败，改后单独重跑
  update_service/app_version 两文件 24/24 过）。

## 4. 发版

- 版本 3.4.5+40（pubspec 与 kAppVersion 同步）。
- 包名 `Liuguang-android-v3.4.5-arm64.apk` /
  `Liuguang-windows-v3.4.5-x64.zip`，打 v3.4.5 tag 自动
  Release + 双端构建。CI 结果、双包大小、直链验证见发版补记。
- 真机清单 v3.4.5 版：本版新项在前（同步/流转/媒体库抽查），
  旧勾选保留。
- 下一批 B6：核心路径 part 化最后（relay/jar_spider/player
  chrome 纯逻辑外抽，多版渐进）。

## 5. 发版补记（2026-12-21）

- tag `v3.4.5` 指向 `f7debad`（2 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build）、Create Release
  on tag、Build Android APK（release）、Liuguang build
  （release，Windows）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.5
  - 安卓 `Liuguang-android-v3.4.5-arm64.apk` 85,558,159 字节
  - Windows `Liuguang-windows-v3.4.5-x64.zip` 213,180,205 字节
  - 双包直链 Range 请求均返回 206 验证通过。
- 真机清单 v3.4.5 版 72 项（本版 4 新项在前、旧勾选保留）：
  workspace/proactivity/liuguang-v3.4.5-verification-checklist.html
