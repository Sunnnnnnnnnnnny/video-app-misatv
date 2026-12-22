# 流光 v3.5.1 开发日志与问题处理留痕

> 版本：3.5.1+46 · 分支 `main` · 2026-12-22
> 事实来源：Boss 2026-12-22 批准上游 v1.7.1 分三批合并
> （「就按你的分三批」），本版为第 3 批 a2a82a2+94b532f
> 只抽非 UI 部分。研判见 hidden_files/upstream-check-2026-12-22.md，
> 合并记录见 hidden_files/merge-v171-batch3-2026-12-22.md。
> 选择性合并，非全量 merge；覆盖安装即可。至此三批全部完成。

## 1. 拆分研判结论

a2a82a2（播放控制/Windows 诊断/网盘分享浏览，54 文件）与
94b532f（浏览大改版+Windows MDK 渲染，63 文件）逐项拆分：
UI 重做（首页/发现/片库/详情/搜索/历史/播放控制/设置/外壳/
immersive/TV）整体不取，守 Apple 风格；桌面导航位置、长按
倍率（已有）、网盘分享浏览整组（推送选集，流光无推送入口）、
source_web_fallback（硬编码两站不在 14 源内）、时间轴标签
（流光无 timeline_preview 目录）跳过。取下面 7 组非 UI 部分。

## 2. 本批取了什么（7 组，一组一提交）

- **`76235d6` 源目录（a2a82a2）**：新增
  `jar_spider/catalog_fallback.dart`，JAR 首页无条目时最多试
  3 个分类（原只试第一个，推荐/筛选类为空整页就空），分类
  一起带回；homeVideoContent 补分类回填（桌面+安卓）；
  首页刷新返回空结果时保留已显示目录并挂提示条（内存/磁盘
  缓存都覆盖，配置源仍走网盘面板回落）。流光 jar 首页原有
  homeContent(false) 补分类与条目合并保留，上游「双空
  rethrow」不取。
- **`9965cdd` 清晰度数据层（a2a82a2）**：PlayResult 新增
  alternatives/qualityLabel（默认不进 toJson，历史不存临时
  地址；独立窗口 initialPlay 显式带）；play_result_parser
  解析 [名称,地址] 对 / Map 形态 / 顶层数组多清晰度（去重、
  跳图片与不可播、标签消毒）；episode_qualities options/
  backups。流光无上游的清晰度偏好设置，不移植 preferred，
  默认源返回的第一个。
- **`13f04df` 清晰度切换+复制链接（a2a82a2）**：底栏清晰度
  入口仅多清晰度时出现（单清晰度零视觉变化），选择弹层按
  流光现有弹层样式；手动切换保进度/保暂停，失败恢复原
  清晰度；「播放设置」弹层新增复制视频链接（只复制当前
  直链，中继/本机/带 userInfo 不给复制，不重组查询参数
  保 CDN 签名）。流光无上游 ChromeAction/「更多」菜单，
  按现有底栏与弹层适配。
- **`90b4c6a` 播放恢复+403 诊断（a2a82a2）**：新增
  relay/play_response_watch，初始化期观察中继 /play 的
  上游 HTTP 状态（中继自己的僵尸 410/内网 403 不上报）；
  被 403/404/410 明确拒绝时自动试同集备用清晰度（同标签
  镜像优先、最多两个、不循环）；诊断新增 upstreamForbidden
  分类（403 优先于文案猜测），报错文案改为可操作的
  「上游服务器返回 HTTP xxx，请切换线路或更新订阅」。
- **`4b9e2ac` Windows 性能采样（a2a82a2+94b532f）**：新增
  diagnostics/play_performance（含 94 的 FlutterFrameStats），
  player/performance_part 仅 Windows 点播采样播放器回调与
  Flutter 帧耗时（30 秒汇总、异常提前、seek/切后台中断），
  写播放诊断（sourceFps/displayRefreshHz/performanceWindow）
  与本地日志 play-perf；诊断面板展示帧率与性能窗口。
  无痕/临时会话不采样。
- **`faa4983` 减少进度驱动 UI 更新（a2a82a2+94b532f）**：
  Windows 纯进度回调只刷时间轴/弹幕/详情三个分区
  （ValueNotifier），不整页 setState；详情层每秒刷新同理；
  app.dart 新增 WindowSettingsBuilder，业务 notify 不再
  重建 MaterialApp/主题（页面仍经 AppScope 收到通知）。
  元组去掉流光没有的 immersiveMode。
- **`02d0a3c` Windows MDK 渲染（94b532f）**：新增
  models/windows_render（解码器顺序/纹理限幅/纹理复用/
  统计开关，默认自动/原始/不复用/统计开 = 现行为）；
  player_engine 在 Windows 拦截纹理创建（限幅+misaReuse），
  启动时按设置注册（主窗口与独立播放器窗口都等 LocalStore
  就绪后注册，改设置需重启）；windows/mdk 原生探针经
  fvp.cmake 字符串替换注入 fvp 0.39.1 两个翻译单元
  （上游源码变化即构建报错，不静默半注入），纹理统计
  （解码器/渲染/复制/复用）进播放诊断与面板；设置新增
  「视频渲染」小节（仅 Windows 显示）。原生方法名
  MisaTextureStats/misaReuse 与上游一致，便于后续同步。

## 3. 跳过清单（逐项）

- UI 重做全部与 TV/immersive：与 Apple 风格冲突、TV 路线
  已去掉。
- nav_bar_position 桌面导航位置全套：明确不取。
- 长按倍率入口暴露：v3.3.0 已有。
- 网盘分享浏览整组（drive_share_page/share_listing/
  guangya_share/xunlei_share_view/drive_share_push 及
  baidu/quark/uc 的 selectedFile/listShare）：全为推送
  分享链接浏览选集服务，流光无推送入口，对现有游客/账号
  取链无独立修复；网盘登录保留不动。
- source_web_fallback 与首页空态站名特判：硬编码
  csp_Czsapp/csp_Jpys 两站不在 14 内置源内。
- 时间轴标签可读性：流光无 timeline_preview 功能，文件
  不存在（研判纠正）。
- 清晰度偏好/ChromeAction 底栏自定义：流光无对应体系，
  不为此新加设置面。

## 4. 没动的

14 个内置源；无直播/TV/一起看/功能 tab/推送/预热；导入
只在设置；选择器只在设置；审计跳 JAR 站；直播站过滤；
网盘登录保留；不改目录/上游同名文件名（新增文件均为
上游同名新文件或本地 part）；安卓平板适配沿用现有底栏
大点击目标。

## 5. 验证

- 新增单测：catalog_fallback 3、episode_qualities 7、
  play_response_watch 4、play_performance 4、
  windows_render 6。
- format 全仓 0 changed、analyze 无问题、本地全量
  flutter test、golden 零差异：见发版补记。
- 真机待验（本版新项）：Windows 播放一集看诊断面板
  纹理/性能行与设置「视频渲染」改解码器重启后能播；
  多清晰度源（若有）底栏清晰度切换与复制链接；JAR 站
  首页分类回退与空刷新保留目录；安卓播放/切集无回归
  （本版安卓仅源目录与清晰度数据层）。既有未验项继续
  （含删旧订阅重导入 14 源）。

## 6. 发版补记（2026-12-22）

- 本地验证：format 全仓 609 文件 0 changed；analyze 无问题；
  全量 flutter test +1624 ~60 −2（2 为已知 JVM 本机失败
  runtime_direct，CI Windows 通过；golden 在全量内零差异，
  本版无视觉变化，清晰度入口仅多清晰度时出现）。
- tag `v3.5.1` 指向 `7f1c280`（8 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build，含 format/
  analyze/全量 test 与 Windows 原生探针编译）、Create
  Release on tag、Build Android APK（release）、Liuguang
  build（release，Windows 打包）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.5.1
  - 安卓 `Liuguang-android-v3.5.1-arm64.apk` 86,501,108 字节
    （v3.5.0 为 86,487,998，+13,110）
  - Windows `Liuguang-windows-v3.5.1-x64.zip` 213,238,482 字节
    （v3.5.0 为 213,198,068，+40,414）
  - 双包直链 Range 请求均返回 206 验证通过。
- 合并记录：hidden_files/merge-v171-batch3-2026-12-22.md。
  上游 v1.7.1 三批至此全部完成；合并基线推进到上游
  a2a82a2/94b532f 的非 UI 部分（UI 重做/TV/导航位置/
  网盘分享浏览明确不取，见第 3 节）。
