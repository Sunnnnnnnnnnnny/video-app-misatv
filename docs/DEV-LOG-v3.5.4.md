# 流光 v3.5.4 开发日志与问题处理留痕

> 版本：3.5.4+49 · 分支 `main` · 2026-12-27
> 事实来源：Boss 放行上游 2026-12-26 小批建议取部分（2026-12-27
> 「干」）；研判记录 upstream-check-2026-12-27.md。
> 上游基线 c9abe8f → 0c69b91（无新 release，最新仍 v1.7.3）。
> 5 组一组一提交；选择性合并，非全量 merge；覆盖安装即可。
> 边播边缓存仍暂缓待 Boss 单独拍板，未取、未顺带。

## 1. 本版取了什么（5 组）

- **`82ecb3c` JS 蜘蛛 .js.md5 bundle 导入修复（8bce432）**：
  catvod_runner 宿主 `catServerFactory` 绑 Dart 预留 loopback 端口
  （CatPaw 包固定 listen(0) 不读 DEV_HTTP_PORT）、
  `SKIP_DANMU_API_BOOT=1`、waitForServer 只探端口不再轮询 /config、
  config 404/405 回退 /full-config；node_cat_vod 原始字节校验
  （BOM 不丢）、摘要正则收紧、失配复核一轮（no-cache）且不替换
  可用 bundle、配置先 `_rewriteConfig` 规范化蜘蛛路由再 `_rewrite`
  改写媒体链接、下载改 Uint8List + consolidate、auth 按 origin
  判定。适配：流光无 TV 版，未取 kMisaTv Node 缺失守卫与
  app_variant import；docs 同步（去 TV 表述）。单测：上游
  catvod_node_service 两例（BOM 原始字节+拒绝不符更新保留旧进程、
  缓存不同步复核+/full-config）+ catvod_node 凭据脱敏例。
- **`f7fcdbe` JAR 同 URL 刷新校验（8cbbe63 #107 部分）**：
  JarCacheEntry 版本标记（`<key>.jar.checked` JSON revision/etag，
  新包 `<key>.<digest>.jar` 换路径、publish 原子提交）；桌面/Android
  共用 `acquireJar`/`_acquire`/`_readOrDownload` 与刷新锁
  （自动检查 ETag 304、手动刷新不被自动检查吞、弱网 1s 超时先用
  本地包）；`refreshCachedJars` 只回源已缓存包、2 并发；
  Android `requiresDex=true` 走共享下载（删自有 _download，
  file:// 仍走 stageLocalJarForAndroid）；purge 认版本化 key 与
  在用版本；app_state 订阅刷新/自动刷新后挂 `_refreshCachedJars`
  （3s 超时后台续跑）。**审计核**：刷新只下载/校验文件，不加载、
  不调用蜘蛛；审计仍只探非 JAR 站（既有 auto_check 单测 +
  本组 Android 例断言刷新后 loadSpider 次数不变）。
  适配：流光无 `_alistReady/_alistSkipped`、无直播配置，未取
  对应行；Android 测试改走 warmUpSite + com.juju.player 通道。
- **`8afdd2e` B 站 MP4 有界分段中继（8cbbe63 #111 部分）**：
  biliMp4 判定（bili 线路+GET+非 hls+无 If-Range+.mp4）、
  `_biliRange` 首块 1MB/后续 8MB、`joinedLength` 拼接完整区间
  （下游 Content-Range/总长不变）、`_forwardPlayBody` 跨块续取、
  `_resumePlayBody` 有界续段 + ETag/Last-Modified 校验不拼已变化
  资源。适配：流光无边播边缓存块缓存（暂缓中），未取
  requireFullRange 块缓存部分（206 响应本就不进整段缓存）；
  直播中继 `_liveOnly/forLive` 未取。单测：上游 bili_mp4_relay
  五例（包名适配、重播注释改回源口径）。
- **`6d9e4a6` 历史续播遵循默认外部播放器（8cbbe63 #112 部分）**：
  openVodPlayer 预取当前集移交（历史快开/追片）、独立窗口先主窗口
  解析、需嗅探/登录 deferred 移交一次、尝试只一次且切订阅取消；
  DefaultExternalPlayer 新增 ephemeral/legacyDirectUrl/onLaunched/
  startProcess/historyEpisodeIndex，图片地址拒绝、续播只交当前集、
  进程创建失败回退内置复用取链结果；PlayerPage
  preResolvedPlay/onInitialPlayResolved + 首播解析完移交；
  parse_play 抽 `resolveSubscriptionEpisode` 共用验证码/云播处理；
  VodWindowSession.initialFromEpisode 保留原始描述符语义。
  适配：流光无直播/一起看/成员档案（activeViewerId）/
  resolveEpisode，未取对应部分；historyEpisodeIndex 补进外部
  移交与独立窗口会话。单测：上游 default_player_resume 八例
  （去 liveService/debugSetConfig）。
- **`dd02a33` 专用音量键交系统（PR #114 桌面点播部分）**：
  见研判纠正。新增本地纯判定 `system_volume_key.dart` +
  `_onKey` 显式 ignored 守卫 + 按键帮助「音量键 系统音量 / 静音」。
  直播/TV 部分未取；方向键与 M 不变。单测两例。

## 2. 跳过 / 暂缓

- 0c69b91 TV 焦点（#115）：跳过（无 TV 版）。
- 8cbbe63 的 TV 更新/安装（#108，MainActivity/TvUpdateInstaller/
  tv manifest/update_download/update_dialog 兼容安装）：跳过。
- 8cbbe63 直播播放列表格式（live_stream/live_parser/live_service/
  live_player_page/text_utils webview://、proxy_runtime_web
  ProxyBridge、relay _liveOnly）：跳过（无直播）。
- PR #114 直播/TV 按键部分：跳过。
- open PR #109 Linux：未合并，不取（平台层去留待 Boss）。
- 边播边缓存：仍暂缓待 Boss 单独拍板，未取、未顺带。

## 3. 研判纠正

- **PR #114 的 bug 在流光不发生**：流光没有上游
  `player_key_map.dart`/`live_player_key_map.dart`，播放器
  `_onKey` 本就不处理 audioVolumeUp/Down/Mute，直接 ignored
  交回系统，不存在系统与播放器音量同时变化。本组只做显式守卫
  与帮助文案，不硬合上游 key_map 文件。
- 其余研判与实际 diff 相符；8cbbe63 混合提交按组拆分，
  JAR/B站/续播三组均可干净分离，未拖入 TV/直播。

## 4. 验证

- 本地 format（CI 方式 `dart format --output=none
  --set-exit-if-changed lib test tool`）：623 文件零改动。
- 本地 analyze：No issues found。
- 本地 flutter test 全跑：+1684 ~61 -2（2 个 runtime_direct JVM
  本机失败为已知、CI 为准；golden 本地零 diff）。
- CI 四条绿（Create Release / Build Android APK / Liuguang build
  release / Liuguang build push main，一次过）。双包：安卓
  Liuguang-android-v3.5.4-arm64.apk 86,646,585 B、Windows
  Liuguang-windows-v3.5.4-x64.zip 213,451,814 B，Range 206
  直链与远端 main/selective/tag SHA（b84ef33）核验通过。
- 真机待验（清单随发版）：.js.md5 猫源导入与播放、订阅刷新后
  JAR 蜘蛛站播放（同 URL 换包）、B 站 MP4 起播与拖动、历史续播
  移交默认外部播放器（断点/集号）、Windows 专用音量键只调系统
  音量；删旧订阅+重新导入 14 源仍在既有未验项中。
