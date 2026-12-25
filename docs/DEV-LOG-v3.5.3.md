# 流光 v3.5.3 开发日志与问题处理留痕

> 版本：3.5.3+48 · 分支 `main` · 2026-12-25
> 事实来源：Boss 放行上游 v1.7.2+v1.7.3 建议取部分（2026-12-25
> 10:20「干」）；拆分研究 merge-v1723-research-{ui-danmaku,emby}.md。
> 本版为行为变化组（v3.5.2 纯修复组之后），3 组一组一提交。
> 选择性合并，非全量 merge；覆盖安装即可。

## 1. 本版取了什么（3 组）

- **`6a1c305` 弹幕手动搜索/选剧集（b508665 去 TV）**：新增
  `danmaku_search_dialog.dart`（上游同名同路径，import 改直引
  endpoints/models/query/service 四文件，流光无 barrel）；入口落在
  现有弹幕面板（长按底栏「弹幕」/播放设置「弹幕设置」），不新增
  入口。service 新增 `searchTitles`（原样关键词、只查启用源）/
  `episodesFor`/`_availableEndpoints` 抽取/`autoCandidates`；
  `_comment` 改返回解析后 items：接受 JSON 响应（修缺陷一：此前
  非 `<` 开头即抛，JSON-only 接口永远拉不到）、只缓存解析出弹幕
  的响应（修缺陷二：空弹幕 XML 此前入缓存，手动重选同集永远命中
  空缓存）。`danmakuEpisodeLabel`、去重键
  `source::bangumiId::title` 保留同名不同版。面板 pending 保存后
  应用、rematch、切集守卫（openSeq/index 变了拒绝保存并 toast）、
  匹配状态副标题、屏蔽词 TextFormField。适配：去
  `_handleAssistDanmaku`/`_resetDanmaku`/`kMisaTv` 文案（TV）；
  toast 路径改「长按底栏「弹幕」→ 搜索弹幕」；`_danmakuTarget`
  季号保留流光 `seasonOf(_episodeName)` 兜底（上游删了）；切集/
  换线只清新增 `_danmakuMatch`，不重置 `_danmakuEnabled`（流光
  切集保持开关状态）。单测：上游 danmaku_test 两例（autoCandidates
  错季/错集排除、searchTitles 只查启用源+同名多版+空结果不缓存
  后重拉）+ 新增 dialog widget 例（假 service 搜作品→选集→返回
  selection）。
- **`9cff4b8` Emby/Jellyfin 外挂字幕（9fbfdd6 拆出部分）**：
  `subtitle_sidecar.dart` 模型整取（`matches`/`fromSpider` 不接线，
  对齐上游同名文件）；`PlayResult.sidecars` 字段，`fromJson` 蜘蛛
  subs 接线跳过、不序列化。`resolveEpisode` 从 PlaybackInfo 的
  MediaStreams 挑外挂文本轨组装 sidecars（sourceId 转义拒 `.`/`..`、
  label 取 DisplayTitle??Language、一律请求 `.srt`、带 Authorization
  与 `allowed` 失效回调）。`sidecar.dart` 只取 `loadSidecar` 链
  （4MB 上限、10s 超时、手动重定向跨域剥认证、allowed 前后校验、
  时间轴格式校验），裁 `localSidecars`/`alistSidecars` 与 `file://`
  分支。`subtitle_part` 接线：`_resetSubtitles` 清 `_sidecars`、
  autoRestore 按 rank 排序且有随片轨时走 playerSubtitleChoiceFor、
  菜单门槛 `_embeddedEnabled || _sidecars.isNotEmpty`、sidecar
  模式（auto 试前 3 条/手选按名）、失败 auto/restore 回退内嵌
  auto、`_selectEmbedded` external 判定加 sidecar。适配：删
  local/小雅发现段；写文件用现有 `_writeOnlineSubtitle`（不用
  上游 writeEphemeral+assist 集合）；菜单随片轨用 fork ListTile
  而非 PlayerSheetTile。单测：media_source_resolution 随片轨组装
  +过滤（内嵌/图形/非法序号/音频排除）+loadSidecar 带头下载；
  embedded_subtitle 菜单点击返回 `{mode:sidecar,n}`（fork 无展开
  折叠，直接 ensureVisible+tap）；sidecar_subtitle 裁剪版（拒绝
  登录页/超限、跨域剥头、allowed 失效）。
- **`2799c33` Emby/Jellyfin 历史续播（b508665 media resume +
  前置适配）**：前置——`openRawPlayback` 加
  `detailId`/`ephemeral`/`historyEpisodeIndex`，媒体库 `_play`
  传 `item.id`+非 ephemeral（本地视频 `_playLocal` 保持
  ephemeral）；`history_page` media: 分流
  `openMediaServerHistory`（删成员校验段，流光无成员档案）：
  校验历史存在→服务器仍在→重建无凭据 streamUrl→校验 itemId→
  带 historyEpisodeIndex/startPositionMs 起播，重新 PlaybackInfo
  不复用旧直链。`persistentEpisodeIndex` 改
  `identical(playlist, episodes)`（服务器历史无 loadFullDetail
  仍保留原集序号）。切集身份取研究推荐正确版（上游未处理）：
  `recordHistory` media 分支从当前集条目路径解析 itemId 覆盖
  key/vodId，player `_saveProgress` key 同步按当前集 episode url
  解析，每集独立历史条目。单测落
  `test/media_library/media_server_playback_test.dart`：普通历史
  续播（Emby、episodeIndex=7 保留、seek 93s、保存后 rawUrl 为
  条目路径、headers 空、toJson 不含 session）、服务器已删除/条目
  无效不复用直链；现有「不记历史」断言按新行为翻转为写历史且不
  落令牌；切集身份用例扩在 media_source_resolution 历史例（随
  上组提交一并入仓）。

## 2. 明确不取 / 暂缓（维持）

- 边播边缓存全组（Boss 未拍板：stream_cache/next_episode_preload/
  trimStreamCache/caching 路由/app_state+main+player_window_io
  缓存 hunk）。
- 控制栏自定义、TV 助手弹幕（tv_assist_danmaku/assets）、安卓标题/
  横屏退出、安卓播放设置暴露（a037d44）、推送全组（relay hunk
  已在 v3.5.2 取）。
- 本地库/WebDAV/小雅同目录字幕、蜘蛛 subs 接线、本地媒体库新
  功能、沉浸历史、成员/儿童档案、离线下载等暂缓池维持。

## 3. 行为变化（发版说明已写明）

- 弹幕自动匹配变严：`autoCandidates` 排除错季/错集兜底，只试
  同集+无集号候选。命中率可能略降、错配消失，手动搜索兜底；
  手动选择只对本集生效，切集自动匹配，不持久化、不新增设置项。
- 字幕 auto 优先随片轨：有随片轨时盖过内嵌轨习惯；手选内嵌轨
  经 playerSubtitleChoiceFor 跨集回退被记住。随片轨一律 `.srt`
  服务端转码，ASS 样式丢失。安卓有随片轨时字幕面板进统一菜单
  （内嵌区显示「未检测到内嵌字幕」）。
- 媒体服务器播放开始写本地历史（只存条目路径、无令牌/会话）；
  历史页出现 media 条目。剧集每集独立条目（切到 E08 后历史里
  E01/E08 各一条），与普通源一剧一条不同。

## 4. 验证

- 本地：format CI 方式 `dart format --output=none
  --set-exit-if-changed lib test tool` 0 changed（619 files）；
  `flutter analyze` No issues；相关组 69 passed；`flutter test`
  全跑 +1662 ~61 -2，2 个失败为已知 runtime_direct JVM 本机
  失败（CI 为准），golden 零 diff。注：VM 重启后本地 gtk/x11/xi
  dev 包丢失，系统 apt 回放装回后才跑通 native assets。
- CI：tag v3.5.3 指向 f4e7e62，一次四条全绿（Create Release on
  tag、Liuguang build push main、Liuguang build release 含
  analyze+test 与 Windows 构建、Build Android APK release），
  无删 tag 重打。双包核验：Release
  https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.5.3
  ；Android `Liuguang-android-v3.5.3-arm64.apk` 86,604,656 B，
  Windows `Liuguang-windows-v3.5.3-x64.zip` 213,408,478 B；
  双端直链 Range 请求均 206。
- 真机待验新项：弹幕手动搜索全流程（横屏面板内开 dialog 键盘不
  遮挡、选错集能换回、保存后应用/取消不影响当前弹幕）、自动匹配
  变严后的命中情况；Emby/Jellyfin 随片字幕自动加载+菜单手选+
  偏移、安卓统一字幕菜单入口；媒体历史续播（电影/剧集、切集后
  每集条目、服务器删除后提示）。既有未验项继续（清单随发版）。
