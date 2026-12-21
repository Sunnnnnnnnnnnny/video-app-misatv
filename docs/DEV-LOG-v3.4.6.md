# 流光 v3.4.6 开发日志与问题处理留痕

> 版本：3.4.6+41 · 分支 `main` · 2026-12-21
> 事实来源：Boss 2026-12-21 14:34 批准「B1 到 B6 全部排上，一批
> 一版慢慢做」，本版为 B6 第一个子批 B6a（relay 纯逻辑外抽，
> 审计报告 refactor-audit-2026-12-21.md 后续批次方案第六批）。
> B6 拆三个子批逐版发：B6a relay / B6b jar_spider /
> B6c player chrome。行为/视觉零变化，纯搬运 + 薄转发接线。

## 1. B6a 做了什么（1 个重构 commit）

- **`500f876` relay 纯逻辑外抽**：local_relay_io.dart
  2,946 → 2,578 行。21 个无状态函数机械搬运（脚本按行切片）
  到本地独有新文件 `lib/services/relay/relay_pure_logic.dart`
  （430 行），LocalRelay 留同名薄转发，调用点零改动：
  - **Range 组**：`relayShouldClampRange`（夸克/UC/百度 CDN
    判定）、跨度常量（首段 8MB/续段 32MB，实测注释随行）、
    `relayClampRange`（原公开静态 `LocalRelay.clampRange`
    转发至此）、`relayCacheableContentType`。
  - **pan 描述符组**：`relayPanShareText` /
    `relayUcTextFromPan` / `relayPanDescriptorText` /
    `relayBaiduContextDescriptor`（do=pan 参数拼解链文本）。
  - **头/Cookie 组**：`relayHeaderValue` / `relaySetHeader`、
    `relayMergeCookieJar`（会话 jar 改为参数传入，jar 本体
    与淘汰策略仍在 LocalRelay）、`relayCookiePairOf` /
    `relayCookieNameOf`。
  - **重定向组**：`relayFindProxyDirectLoopback` /
    `relayIsSameOrigin` / `relayIsSensitiveHeaderOnRedirect`。
  - **清单改写组**：`relayRewriteMpd` /
    `relayRewritePlaylist` / `relayResolveRef`；改写时包
    中继地址的 `playUrl` 改为 `wrapUrl` 回调注入，转发层
    传入原 `playUrl(abs, headers:, provider:)`，口径不变。
  - **杂项**：`relayImgCacheKey` / `relayDecodeRel` /
    `relayContentTypeOf`。
- **没抽的**：有状态本体全部留原地——转发会话、播放目标
  登记/死目标、图片与流缓存、Cookie 会话 jar、_open/_openFollow
  重定向与响应头超时、_handlePlay 等 handler。时序、重试、
  超时、回调顺序一律未动。两个仅被搬走函数调用的薄转发
  （_panDescriptorText/_resolveRef）随抽取删除，避免死代码；
  crypto import 随 _imgCacheKey 搬走后在原文件已无用，一并删。
- **测试补强**：新增 `test/relay_pure_logic_test.dart` 15 用例，
  期望值按抽取前实现逐条核对（Range 边界/总长不越界、描述符
  只带非空字段、百度上下文缺字段返回空、Cookie 同名覆盖、
  m3u8 URI 属性与分片行改写、MPD 绝对 URL 形态、内容类型等）。
  既有 relay_range_clamp / local_relay 真流程测试继续通过。

## 2. 拆分口径与红线

- 不改目录、不改上游同名文件名：local_relay_io.dart 保留，
  新文件本地独有命名 `relay_pure_logic.dart`。上游以后改
  上述纯逻辑时，落点映射到新文件；改转发本体仍落原文件。
- 明确不做（审计口径）：jar/player 抽类、episode_matcher
  拆分、换状态管理框架、拆大但内聚文件；jar_spider `_invoke`、
  player `_playNow`/`_openEpisode`/`_tryOtherSources` 不动
  （B6b/B6c 同守）。
- 未动项：viewer_identity、Web/macOS 平台层、Boss 键去留；
  14 内置源、无直播/TV/一起看/功能 tab/推送、导入只在设置、
  选择器只在设置、审计跳 JAR 站、直播过滤、网盘登录、
  换源保集保进度、安卓平板适配均未碰。

## 3. 验证

- `flutter analyze`（全仓）：No issues found。
- 全仓 `dart format --set-exit-if-changed lib test`：0 changed
  （推前必跑，B3 教训；补 import 后已重跑）。
- relay 定向测试（pure_logic + range_clamp + local_relay）
  66/66 先行通过。
- 本地全量 `flutter test`：+1490 ~53 −3，其中 2 为已知
  runtime_direct JVM 本机失败（CI Windows 绿），另 1 为
  search_page_no_selector 的 pending-timer 时序抖动
  （CoverResolver 120ms 定时器，与本版 relay 改动无关），
  单独重跑该文件通过；等效 +1491 ~53 −2（基线 1476 +
  本版 15）。golden 在全量内本地零 diff，CI 跳过。
- 环境注记：VM 重置丢 libgtk-3-dev/libxi-dev 致 native
  assets hook 失败，用缓存 gtkroot + pkg-config wrapper
  （~/.cache/refactor-tmp/env.sh）恢复后跑通（B3 同款）。

## 4. 发版

- 版本 3.4.6+41（pubspec 与 kAppVersion 同步）。
- 包名 `Liuguang-android-v3.4.6-arm64.apk` /
  `Liuguang-windows-v3.4.6-x64.zip`，打 v3.4.6 tag 自动
  Release + 双端构建。CI 结果、双包大小、直链验证见发版补记。
- 真机清单 v3.4.6 版：本版新项在前（网盘源/HLS 播放抽查），
  旧勾选保留。
- 下一子批 B6b：jar_spider 纯逻辑外抽（文件头纯函数扩围，
  `_invoke` 不动）。

## 5. 发版补记（2026-12-21）

- tag `v3.4.6` 指向 `b20554c`（2 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build）、Create Release
  on tag、Build Android APK（release）、Liuguang build
  （release，Windows）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.4.6
  - 安卓 `Liuguang-android-v3.4.6-arm64.apk` 85,558,130 字节
  - Windows `Liuguang-windows-v3.4.6-x64.zip` 213,180,845 字节
  - 双包直链 Range 请求均返回 206 验证通过。
- 真机清单 v3.4.6 版 76 项（本版 4 新项在前、旧勾选保留）：
  workspace/proactivity/liuguang-v3.4.6-verification-checklist.html
