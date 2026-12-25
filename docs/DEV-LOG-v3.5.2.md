# 流光 v3.5.2 开发日志与问题处理留痕

> 版本：3.5.2+47 · 分支 `main` · 2026-12-25
> 事实来源：Boss 放行上游 v1.7.2+v1.7.3 建议取部分；拆分研究
> merge-v1723-research-{search,emby,ui-danmaku}.md。本版为纯修复组，
> 9 组一组一提交。选择性合并，非全量 merge；覆盖安装即可。

## 1. 本版取了什么（9 组）

- **`8ef3a2c` 搜索覆盖核心+停止 UI（4c8bdbf 组 A+B）**：手动搜索
  去 35s 整轮预算与尾部收口，所有未冷却站点分批跑完；单源超时从
  真正派发时起算，同 JAR 站点按 JVM 池容量排队不占 worker、不耗
  超时；连续空结果不再跳过手动搜索。适配：新增 `autoSwitch` 布尔
  参数替代上游 `autoFilter`（流光无 source_ranking），播放器自动
  换源传 true 保留 35s 预算+空跳过；保留安卓并发收紧 CMS8/蜘蛛10
  与内存水位等待（安卓 searchPoolLimit=null 不分组，水位仍是闸门，
  「排队不耗超时」在安卓只实现一半，可接受）；补
  `SearchProgress.generation/skipped` 并透传 `filteredByContent`；
  新搜索 supersede 旧轮只关流不发假 finished，
  `cancelActiveRound(generation:)` 按代际停；聚合/单源缓存键改
  healthKey+原始关键词修串缓存；emit 固定间隔合并；结束日志汇总
  命中/空/跳过/失败。停止语义落 Apple 风 `_ProgressPanel`（停止
  按钮 44px、已处理/跳过文案、errors 扣 skipped）。守搜索全部站
  默认关、选择器只在设置。单测 search_coverage 按流光 harness 改写
  （删沉浸分支，Windows variant 桌面并发口径，另加自动换源空跳过例）。
- **`74889af` relay 补取+guest 清单（4c8bdbf 组 C + f633acf relay
  hunk）**：`_forwardPlayBody` 统一 writer/非 writer，一次 Range
  补取缺失区间并校验 ETag/If-Range/Content-Range/总长；校验不过
  截断报错走自动换线，不再静默截断当正常结束。writer 分支统一后
  也登记 play session，切集能释放边播缓存会话。`_manifestChild`：
  guest（免登录网盘）清单子请求保留 ng=1、跨源剥离敏感头（适配
  流光 relayRewrite* 的 wrapUrl 抽取形态）；app_state guest 分支补
  hls: 标记。推送其余不取（无推送入口）。单测 play_relay_resume
  近直搬 + 新增 guest 清单真实 HTTP 例。
- **`393f8a5` 弹幕时间窗（4c8bdbf 组 D）**：抽 `_DanmakuLanes`
  先占轨后量宽，索引只在换源/密度变时重建，`advance(now)` 二分
  定位只排版当前窗口，禁用/空时释放。公开 API 不变。单测
  danmaku_overlay_window 改包名直搬。
- **`42865ff` Windows 缓冲看门狗（4c8bdbf 组 E）**：续播后持续
  缓冲（位置不变+isBuffering+isPlaying 三重门）自动同清晰度重连
  一次，二次失败报错走 `_afterFailure` 不循环；超时按 bufferMinSec
  留余量、网盘低速换路优先（minimum 20s）。删 watchParty/
  _progressDragPreview 条件（流光无此二者）；bufferRetry 整块跳过
  手动切集的自动换源作废逻辑；同清晰度重取适配流光
  EpisodeQualities(target) 形态。seek/切集/dispose/生命周期取消。
  单测 player_lifecycle 补 buffering() 与三例。
- **`14b0dbd` 日志脱敏+window 一行（4c8bdbf 组 F + 901525d 组 G）**：
  取链日志不再打印 raw= 原始地址；window_service_io 只取
  `.then<void>` 一行（901525d 其余为 CRLF 归一化，流光已是 LF）。
- **`1b72311` Windows 二级页拖拽/窗口控制（9b9bd21+cd5a11d）**：
  app_title_bar 抽 `_WindowCaptionButtons`，新增
  windowPageAppBar/windowPageToolbar；存活 6 页接入（dav_browse/
  downloads/folder/media_library/sync/video_downloads），上游其余
  4 页流光不存在跳过，卡片紧凑化不取。安卓/平板零影响。单测
  window_page_toolbar（CI Windows 验三按钮/拖拽/点击）。
- **`6a5806d` portable 配置事务化（b508665 portable 部分）**：
  Windows 读写事务移后台 isolate，mutex 同步阻塞等待删轮询，
  getAllWithParameters 缓存命中直返。保留 JuJu mutex 名；
  app_state/main/player_window_io 的边播边缓存 hunk 不取。
- **`37f5942` Emby/Jellyfin 认证修复（1f3da12 认证组）**：_get/_post
  双发 Authorization+X-Emby-Token；异常带 statusCode/isAuthError，
  401/403 分文案；openLibraries 误填用户名纠正（直调 /Users/Me，
  不复用带本地回退的 currentUser）；userId 路径转义；imageHeaders
  三件套适配（新增 imageHeaders、imageUrl 去 api_key、页面带
  headers）关 poster api_key 缺口；错误页重新登录/编辑 API Key
  入口；表单 hint/helper 与测试连接改走 openLibraries。保留
  Liuguang/juju. 键名。单测双 kind 认证头/纠错/不串库+401 入口。
- **`b96bdf6` Windows 帧交接（1f3da12 帧交接组）**：新增
  texture_handoff.inc，render_probe 计数+补交帧（spare 纹理，
  至多一对 outstanding，分配失败退回旧行为）；fvp.cmake 注入点改
  submitFrame/renderFrame；snapshot/stats 加 fastOverlaps/recovered
  可选字段，诊断面板显示补交次数。桌面去中央三键不取；加载圈防
  叠放+中央键加载/错误时隐藏+_roundButton ClipOval 并入本组。

## 2. 明确不取 / 留下一版

- 留 v3.5.3：弹幕手动搜索、Emby 外挂字幕、Emby 历史续播。
- 边播边缓存全组：Boss 未拍板，不取（b508665 缓存组及
  app_state/main/player_window_io 相关 hunk 均已核为缓存）。
- 备份导出：研究纠正为纯 TV（kMisaTv 门控），流光备份/同步不受
  影响，整组跳过。
- 跳过：本地媒体库新功能、同目录字幕主体、TV/沉浸/拼音/遥控、
  卡片紧凑化、控制栏自定义、安卓播放设置 UI、安卓标题/横屏退出、
  推送、macOS/Xcode、上游版本号。
- a037d44 不取：安卓内嵌字幕选轨未暴露是已知功能缺口，记录不做，
  需 Boss 立项再议。

## 3. 行为变化（需知悉）

- 手动搜索无整轮上限：站点数百时慢 JAR 排队可达数分钟，靠停止
  按钮收口，结果分批上屏；自动换源仍 35s。
- relay 补取校验不过就截断报错（自动换线），比旧「静默截断当
  正常结束」更早暴露失败。
- Windows 诊断口径：被补交的帧不再计 superseded，另计 recovered；
  <16ms 重叠计 fastOverlaps。对照旧数字时注意。
- 海报去 api_key 后 Web 端图片可能 401（headers 不生效），Web 非
  交付目标。
- 弹幕 advance 在 paint 内推进状态，seek/回拨靠阈值重排。

## 4. 验证

- 本地：format CI 方式 `dart format --output=none
  --set-exit-if-changed lib test tool` 0 changed（614 files）；
  `flutter analyze` No issues；`flutter test` 全跑
  +1655 ~61 -2，2 个失败已定位为已知 runtime_direct JVM 本机
  失败（「JVM 直连随包根目录…」「只读安装目录回落 userdata
  副本」），CI 为准。相关组批量：搜索组 35 passed，组 2–9
  相关 65 passed 2 skipped。本地装 gtk/x11/xi dev 包后 native
  assets 可构建。
- CI：首打 tag 后 analyze+test 红——新增 window_page_toolbar
  例在 Windows 上 byTooltip 找不到（_CaptionButton 自带悬停
  标签、无 Tooltip widget），修为按图标找（79bb7ef）；重打后
  又因 window_manager mock 对 isFullScreen 回 null 抛
  TypeError，修为 is* 方法回 false（1b19420）。两次均在链接
  交付前删 Release+tag 重打、资产重建。最终 tag 指向
  1b19420，四条全绿：Create Release on tag、Liuguang build
  (push main)、Liuguang build (release，含 analyze+test 与
  Windows 构建)、Build Android APK (release)。
- 双包核验：Release
  https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.5.2
  ；Android `Liuguang-android-v3.5.2-arm64.apk` 86,588,221 B，
  Windows `Liuguang-windows-v3.5.2-x64.zip` 213,394,020 B；
  双端直链 Range 请求均 206。
- 真机待验新项：搜索中可停+结果分批上屏（安卓/桌面）、自动换源
  仍 35s 收口、relay 切集/拖动、guest 免登录 HLS 直链、弹幕拖
  进度不消失/不重叠、Windows 续播缓冲重连、Windows 六个二级页
  拖拽+三按钮、Windows 播放中进度保存不卡+独立窗口关后历史同步、
  Jellyfin/Emby 浏览与海报、误填用户名纠正、401 重新登录入口、
  Windows 高帧率 superseded/recovered 计数、最小化/遮挡恢复不
  花屏、seek 不串帧、加载圈与中央键不叠放。既有未验项继续。
