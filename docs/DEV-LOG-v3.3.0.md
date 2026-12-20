# 流光 v3.3.0 开发日志与问题处理留痕

> 版本：3.3.0+33 · 分支 `main` · 2026-12-20
> 事实来源：上游 yagami-hue/MisaTV 2026-12-19 发 v1.7.0（main 到
> `f6dbafb`），功能全塞在巨型提交 `1f69c60`（362 文件、+139249/−2224），
> 另有 docs `64375e7`、release `60a736c`、TV CI 修复 `f6dbafb`。
> Boss 2026-12-20 放行「研究拆分，合建议取的那几项」。拆分研判三份
> （长按倍率/播放小工具/跨源续播+诊断）+ 总计划存档于目标
> hidden_files（upstream-merge-v1.7.0-plan.md 等）。本版选择性合并，
> 非全量 merge；上游基线由 `4b0368b` 推进到 `f6dbafb` 区域。

## 1. 取（五组，五个 commit）

1. **A 长按倍率可调**（`57e82a9`，生产代码 5 文件 +270/−36）：
   `PlayerSettings.holdToSpeedRate` 档位 [0,1.25,1.5,1.75,2,2.5,3]
   默认 1.5、坏值归一化回退、JSON 往返（旧配置无字段自动回退）；
   播放器长按核心整段换上游版（只升不降/关闭档/直播不加速/代次号
   防串扰/内核拒绝回滚/切集与手动调速取消/切后台恢复
   WidgetsBindingObserver）；chip 改右上角 0.8s 小标，控制栏可见时
   底栏倍速高亮。入口：设置「播放行为」下拉 + 播放设置面板
   ChoiceChip。适配：剔手势锁守卫、`showPlayerSheet` 换
   `showModalBottomSheet`、沉浸入口跳过、不带紧随其后的 tv_assist 段。
2. **B1 按剧倍速 + 视频书签 + 桌面截图**（`32f0bb1`，14 文件
   +1813/−6）：裁剪版 `player_assistant_prefs.dart`（只留
   workKey/集键 + PerSeriesSpeedStore + VideoBookmarkStore，剥
   viewer 作用域改普通键，键名 `juju.perSeriesSpeed`/
   `juju.videoBookmarks`，JSON v2+墓碑保留）+ 裁剪版
   `assistant_part.dart`（只留倍速/截图/书签三段）；截图三件套整
   文件带入（fvp snapshot 直调、纯 Dart PNG、桌面白名单、安卓
   unsupported 为上游边界）；倍速面板重写（选档临时、记住/重置
   本剧）；书签/截图入口放播放设置。适配：设置页此前无全局倍速项，
   补「默认播放速度」下拉；versionId 恒 null（vunknown 键）；
   不带倒计时/选集状态/暂停简介/手势锁/快捷键/可配置控制栏/
   时间轴预览。
3. **B2 字幕时间偏移**（`9c4de54`，8 文件 +1164/−10）：
   `subtitle_shift.dart`/`subtitle_offset_files.dart` 整文件原样；
   SubtitleOffsetStore 追加进裁剪版 prefs（键
   `juju.subtitleOffset`，钳制 ±60s）；`subtitle_part` 偏移流程
   按 hunk 挑（预览/落盘/读回套用/旧键迁移/无痕临时文件清理，
   不拿 compatMediaInfo）；`subtitle_menu` 加偏移编辑器。边界照
   上游：仅桌面 UI、仅外挂字幕、内嵌轨禁用说明、安卓无入口。
   一处偏离上游：旧键迁移写入加 `!_ephemeral` 守卫，堵无痕落盘。
4. **C1 播放诊断 + 近期线路质量**（`2c45f7f`，7 文件 +3553/−9）：
   `play_diagnosis.dart` 1896 行整文件原样（零项目依赖）；
   面板带本次诊断 + 近期统计，砍屏蔽管理半截（依赖
   source_ranking 智能选源组，未引入）；player_page 埋点逐点对位
   （阶段 start/end/fail、buffering、中断、码率回填、收口），
   旁路记录不改控制流；入口：错误层「本次播放诊断」按钮 + 设置
   「数据」分组「近期线路质量」。纯内存不落盘，无痕不进统计。
5. **C2 跨源换线恢复进度**（`2fa2c80`，11 文件 +6508/−54）：
   `episode_matcher.dart`/`episode_continuation.dart`/
   `association_store.dart`/`viewer_identity.dart` 整文件带入
   （不引入 `services/viewer/` 服务层；LocalStore 加
   `juju.associations` + 作用域直通）。接线：手动换线保进度
   （补缺口，确认框无「同下标从头」按钮）、同站自动换线走
   continuation 强阳性唯一同集、跨源逐候选评估（每候选全部线路
   一次评估，autoPlay 试播、needsConfirmation 收集后弹确认框
   60 秒超时、拒绝/确认写关联记忆、身份不一致绝不回退第一条）、
   `_openEpisode` 目标时长校验（阈值 max(10% 片长, 120s)）、
   选集高亮 `locateSameSiteEpisodeIndex ?? -1`。
   **放宽一档**：`_evaluateWork` 年份任一缺失但片名归一严格相等
   时可信（保留 weakYearMissing 原因），唯一性由 matchEpisode
   保证；双方年份已知且不等仍拒绝；模糊标题不放宽。理由：国内源
   年份常缺，照上游同年才自动会让自动换源大面积变弹框。
   不照搬流式搜索/source_ranking 排序，保留搜完逐个试骨架。
   旧 `matchEpisodeIndex` 无生产引用，保留文件标注退役。

## 2. 跳过 / 暂缓

- 跳过：手机协助 TV 设置/局域网遥控（含 qr_flutter 依赖、
  assets/tv_assist）、直播频道线路记忆/EPG、TV CI 修复、docs/
  上游版本号、沉浸模式、可配置控制栏/快捷键、手势锁、下一集
  倒计时、暂停简介、选集观看状态、时间轴预览、
  media_info_compat、player_sheet、audio_loudness。
- 暂缓：成员/儿童档案、离线下载与缓存转离线、本地媒体库/
  Emby/Jellyfin、追剧日历/更新提醒/年度报告、history_resume
  历史续播显式定位（行为收紧待拍板）、source_ranking 智能选源/
  屏蔽管理、安卓截图、安卓字幕偏移入口；既有 #88/#73/#52/#85
  维持暂缓（#85/#52/#73 已在上游 v1.7.0 落地，决定不变）。

## 3. 没动的（产品规则核查）

14 个内置源未改；无直播/TV/一起看/功能 tab；导入只在设置；
选择器只在设置；审计跳过 JAR 站；直播站过滤保留；网盘登录保留；
Apple 视觉风格；不引入 material_ui/cupertino_ui（新文件 import
一律 flutter）；换源硬规则（按集名/集号匹配、缺集不回退第 1 集、
保播放位置）由 C2 加强未破坏；安卓适配平板（面板限宽/限高）。

## 4. 验证

- 每组 commit 前本地 `flutter analyze` 改动文件无问题 +
  `flutter test` 全量；最终全量 **1403 过 / 52 skip / 2 失败**，
  2 失败为已知 `runtime_direct_test` JVM 本机用例（CI 过）。
- 新单测：hold_to_speed_rate（8）、player_assistant_tools（8）、
  subtitle_offset（纯逻辑+菜单契约）、play_diagnosis（7）+
  play_diagnosis_ui（3）、episode_matcher（815 行）+
  episode_matcher_regression（785，含放宽期望改 2 处+新增歧义
  1 例）+ episode_continuation（460）+ association_store（104）。
- CI 与双包结果见发版补记（本文件后续追加）。

## 5. 真机待验（安卓 + Windows）

- 安卓：长按手感+chip 0.8s 熄灭、控制栏可见时底栏高亮、按剧
  倍速重开恢复、书签添加/跳转/改名/删除+平板面板、无截图入口、
  诊断浮层、手动换线保进度、自动换源确认框频率、缺集不回退、
  综艺日期集/电影单集抽查、无痕不落盘（书签/倍速/诊断统计）。
- Windows：鼠标长按、截图实际取帧（不同线路/4K 钳 1920/受保护
  内容提示）与 PNG 落盘找图、外挂字幕偏移预览/取消/重启恢复/
  内嵌轨禁用文案/无痕临时文件清理、诊断阶段耗时与复制报告、
  设置页近期线路质量、确认框 60 秒超时与拒绝记忆。

## 6. 发版补记（2026-12-20）

- 推送：本地 6 个 commit（57e82a9/32f0bb1/9c4de54/2c45f7f/2fa2c80/
  497deb6）经 GitHub REST Git Data API 复制到远端，SHA 逐一一致，
  main 与 selective/upstream-features 同步到 497deb6，tag v3.3.0
  指向 497deb6。脚本存目标 hidden_files/release-v3.3.0/。
- 自动发版链路：Create Release on tag 成功（RELEASE_PAT 刷新后
  首次正式发版验证），Release 自动创建并触发双端构建，无需 API 兜底。
- CI 全绿：Liuguang build（push main）success、Build Android APK
  （release）success、Liuguang build（release/Windows）success。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.3.0
  - Liuguang-android-v3.3.0-arm64.apk，85,502,844 B
  - Liuguang-windows-v3.3.0-x64.zip，213,127,201 B
  - 双包直链 range 请求验证 206 可下载。
- 上游基线推进到 f6dbafb 区域（v1.7.0）；下次每日检查与该基线对比，
  暂缓池见 §2，不要重复汇报。
