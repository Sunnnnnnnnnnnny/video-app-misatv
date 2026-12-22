# 流光 v3.4.9 开发日志与问题处理留痕

> 版本：3.4.9+44 · 分支 `main` · 2026-12-22
> 事实来源：Boss 2026-12-22 批准上游 v1.7.1 分三批合并
> （「就按你的分三批」），本版为第 1 批小修复。研判见
> hidden_files/upstream-check-2026-12-22.md，合并记录见
> hidden_files/merge-v171-batch1-2026-12-22.md。
> 选择性合并，非全量 merge；覆盖安装即可。

## 1. 本批取了什么（5 个 commit，一逻辑组一提交）

- **`c9094b8` e72caf6 Windows JAR checksum 文件名规范化+旧缓存
  复用（#94）**：新增 `jar_cache_spec.dart` 统一 JAR 声明解析，
  md5 中的格式标记（U+200E 等）清理后才用作缓存文件名，非法
  声明退回 URL 摘要键；下载锁内复用摘要相符的带标记旧缓存；
  dex2jar `InvalidPathException` 给明确报错。`_jarCacheKey` /
  `jarKeysOf` / `_rawJar` 共用同一推导（此前清理键哈希未规范化
  URL、下载键哈希规范化 URL，本版统一）。安卓端缓存键本就是
  URL 摘要、不受影响，未动。新增 `jar_cache_spec_test` 4 用例。
- **`8b1b5ed` 73f58a9 无扩展名媒体嗅探+HLS 中继保留**：网页
  嗅探按响应 MIME / 已加载 video 分类（新
  `web_media_candidate.dart`），类型经 SniffHit /
  ParseResolution / `PlayResult.webMediaKind` 透传；Windows 先
  订阅 WebView2 Network 响应再导航，hook/scan 脚本外抽
  `web_sniffer_scripts.dart`，Cookie 按媒体地址取、跨域不转发
  页面凭据；中继 `playUrl` 新增 `hls` 提示，无扩展名清单也
  改写分片且不进边播缓存，提示不传给分片；unwrap 跳过已确认
  媒体。适配差异：`needsRelayForPlay` 认 `webMediaKind.hls`
  （无 header 也走中继，否则提示落不了地），app_state 重构
  PlayResult 时保留类型，嗅探脚本变量名适配 `__jujuSniff`。
  relay B6a 纯逻辑拆分未动。新增 `web_media_candidate_test`，
  parse/relay/play_relay 定向 55 过（曾因转录正则 `\\d` 双重
  转义挂 1 条，已修正）。
- **`2d7c1bb` 830f0b1 SurfaceView 拆除时序**：新增
  `player/android_video_release.dart`（`releaseAndroidVideo` +
  `AndroidVideoDisplay` owner 守卫），MainActivity 新增
  `awaitVideoSurfaceDisposal`（主线程队尾回执）；切集立即卸载
  旧视图、解绑回执后才 dispose；退出走 close：释放后再恢复
  系统栏/方向，旧页不覆盖新页方向；PopScope 系统返回先停帧
  作废旧请求；VideoPlayer 安卓加 ObjectKey；`_exiting` 守卫
  迟到回调。适配差异：流光无直播页（上游 live_player_page
  部分跳过）、无沉浸模式 keepLandscape 恒 false、通道名
  `com.juju.player`、build 拆 `_buildPage` 包 PopScope。
  测试：切集生命周期扩展安卓变体，新增
  `android_video_release_test` 2 用例，定向 7 过。
- **`371574c` a7b28a8 Windows 长闲置点击测试（#70）**：播放/
  暂停各闲置六分钟（测试时钟）后反复单击，控制栏显隐翻转、
  语义节点不变、播放状态不变、控制器不释放。适配差异：上游
  `player_windows_semantics_test` 的 missingChildren 断言未
  移植——流光没有该语义树 harness 文件，长闲置单击已覆盖
  #70 行为。定向 5 过。
- **`9567b86` 0f0691b Maven 镜像+重试（可选，已带）**：CI
  runner 注入 Gradle init.d 优先 Google Maven Central 镜像、
  原站兜底，APK 构建重试至多 3 次。已核 build-android.yml
  无 hashFiles 缓存 key，不引发大缓存失效。YAML 解析通过。

## 2. 明确跳过（本批）

842c940/067d449 TV、ed18dd7 推送、1c9a8a3 预热（#73 暂缓
池）、cf4c329 debug 签名、30c3b0c 上游版本号；#97 第 2 批、
a2a82a2/94b532f 第 3 批。未动：14 内置源、无直播/TV/一起看/
推送、导入与选择器只在设置、审计跳 JAR、直播站过滤、网盘
登录、Apple UI；不改目录/上游同名文件名。

## 3. 验证

- 定向测试：jar_cache_spec 4 过；web_media_candidate +
  parse_service + local_relay + play_relay 55 过；
  android_video_release + player_lifecycle 7 过；
  player_lifecycle（含长闲置）5 过。
- 全仓 `dart format --set-exit-if-changed lib test`：594 文件
  0 changed。`flutter analyze`（全仓）：No issues found。
- 本地全量 `flutter test`：+1523 ~53 −2（基线 1512 + 本版
  11；2 失败为已知 runtime_direct JVM 本机用例，CI Windows
  通过；golden 在全量内本地零 diff，CI 跳过）。

## 4. 发版

- 版本 3.4.9+44（pubspec 与 kAppVersion 同步）。
- 包名 `Liuguang-android-v3.4.9-arm64.apk` /
  `Liuguang-windows-v3.4.9-x64.zip`，打 v3.4.9 tag 自动
  Release + 双端构建。CI 结果、双包大小、直链验证见发版补记。
- 真机待验（本版新项）：安卓退出播放/切集不闪退不黑屏、手动
  横屏后返回方向恢复；解析页嗅探无扩展名 HLS 能播（Windows
  与安卓各一）；带标记 md5 的 JAR 源 Windows 能打开（若有）；
  既有未验项继续。

## 5. 发版补记（2026-12-22）

- tag `v3.4.9` 指向 `e220241`（6 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build）、Create Release
  on tag、Build Android APK（release，含新增 Maven 镜像
  步骤）、Liuguang build（release，Windows）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.9
  - 安卓 `Liuguang-android-v3.4.9-arm64.apk` 85,563,578 字节
  - Windows `Liuguang-windows-v3.4.9-x64.zip` 213,186,153 字节
  - 双包直链 Range 请求均返回 206 验证通过。
- 合并记录：hidden_files/merge-v171-batch1-2026-12-22.md。
  第 2 批 #97、第 3 批 a2a82a2/94b532f 非 UI 部分待续。
