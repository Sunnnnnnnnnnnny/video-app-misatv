# 流光 v3.3.1 开发日志与问题处理留痕

> 版本：3.3.1+34 · 分支 `main` · 2026-12-21
> 事实来源：上游 yagami-hue/MisaTV v1.7.0（基线 `f6dbafb`）之后
> 2026-12-21 推的 7 个修复提交（无新 Release；`upstream/main` 已
> fetch 到 `f8512dc`，含范围外下一提交 semantics crash+material_ui，
> 不取）。Boss 2026-12-21 放行「拆分研判，合建议取的修复」。
> 拆分研判三份（低风险三提交/单部电影/播放器大修复）+ 总计划存档
> 于目标 hidden_files（upstream-merge-2026-12-21-plan.md 等）。
> 本版选择性合并，非全量 merge；上游基线由 `f6dbafb` 推进到本批
> 四组（`0cb0f71`/`a8d4692`/`f671b97`/`2b5640d`）区域。

## 1. 取（四组，七个 commit）

1. **Windows JVM shims 重建+校验**（上游 `0cb0f71` → `8a76d76`，
   7 文件 +242/−9）：新增 `build_windows_jvm_shims.ps1`（打包前
   每次用 JDK17 从 `assets/jvm/src` 重编四 jar）与
   `verify_windows_jvm_shims.ps1`（ZIP 内 `runtime/shims` 与
   `flutter_assets` 两份副本 SHA-256 校验），prepare 脚本改为每次
   确保 javac 可用并在 shims 同步前重建，build.yml 加校验回归与
   打包后校验两步。剥上游四 jar 二进制（流光 12-18 已重编、类清单
   一致）与上游 `_shimsRev` 21→22，流光自己 18→19 让老安装刷新到
   CI 现编字节。docs 手工改写并补提醒：重建只在 Windows 打包，
   Android 仍用提交版 jar，改 src 仍须提交 jar+bump rev。
   `.rtcache` 钉死 key 未动。**本版 Windows job 新增 shims 重建+
   ZIP 校验三步是新逻辑，CI 重点看。**
2. **源导入兼容**（上游 `a8d4692` → `376ab8d`，22 文件
   +454/−74，手工移植）：三组——①播放请求头拆分白名单化（只认
   authority 后 `@referer/@user-agent/@cookie` 等，签名参数与
   userinfo 不再误拆），play_result_parser 全出口中文域名归一化；
   ②CMS 查询串原样保留（重复参数/签名不重编码）+ 中文域名
   归一化，config_parser 相对路径改 `Uri.resolve`；③本地独立 JS
   文件导入（`local_js/` 托管、jsType、导入弹窗与设置「订阅与
   站点」各加「本地 JS（可多选）」格与 PY 对等，弹窗保留可信脚本
   警告）。流光适配：source_service 直链分支改 directPlay 拆头但
   保留流光 probeMedia 探测（探拆头后的 play.url/headers）；
   importLocalPyFiles 泛化 script 参数共用弹窗/设置页；不触 lives
   导入与 ConfigParser.isLiveSite 直播过滤，不恢复 web 版
   liveType。测试 import kniephos→juju，profile_update_test 给
   _FakeHttp 补 probeMedia 覆写防真实网络，并 salvage 上游
   `3f80da1`（推送整体跳过）两条 playback_guard 签名保留用例。
   单测发现并修复：isNonVodSite 的 local 片段会误杀
   local_js/local_py 托管脚本路径（新建订阅导入时整站被过滤），
   托管脚本豁免 api 片段判定、站名关键词仍生效，补
   non_vod_filter 回归用例。
3. **可关启动查更新**（上游 `f671b97` → `127ab97`，5 文件
   +85/−6）：PlayerSettings 新增 checkUpdatesOnStartup（默认开、
   fromJson 缺字段 != false 旧数据默认开、现状不变），UpdateGate
   加 enabled 三处守卫（启动即关不发请求、延迟期间关掉不发、请求
   在途关掉不弹窗）并支持注入 check 供测试，app.dart 传入设置值。
   开关手工插设置页「关于」区「检查更新」行上方
   （SwitchListTile.adaptive，副标题品牌改「仅检查流光新版本，
   关闭后仍可手动检查」），手动检查路径不动。剥沉浸版
   group_about.dart（流光已删沉浸/TV 设置，不恢复）；新测试
   import 改 package:juju + package:flutter。
4. **旧音频退役**（上游 `2b5640d` ① → `df1bf5d`，2 文件
   +437/−81）：收到切换请求即与取链并行退役旧内核——先保存进度，
   再 pause+静音后限时释放（正常 8s/自动换线 5s，判死内核后台
   释放不等待），不再等新地址返回才停播；判死标记改由退役函数
   消费，不再换集时提前清掉。`_disposeControllerForSwitch` 重写
   （剥成员 viewing tracker 两行）与删除取链后旧 dispose 块同
   commit：`_controllerDisposePending` 存已限时的 future，创建新
   内核前 await 它，不重现 prepare 卡住时 dispose 无限挂起的
   562 秒黑屏。失败/自动续播不兼容分支统一走退役函数。新内核各
   await（initialize/倍速/音量/seek/play/记历史）后加 isCurrent
   守卫，迟到回调不对已退役/已切走的 controller 发 play。
   **行为变化**：切集即停播；取链失败时旧集不再继续播，走错误页+
   自动换线。换源保集保进度/跨源恢复（C2）逻辑未动。剥 prefetch
   取消行（流光无预热基础设施）。新增 player_lifecycle_test 子集
   （按流光 hold_to_speed 骨架适配）：切集取链未返回旧控制器已
   暂停静音释放且新控制器未创建、退出后迟到取链不创建控制器、
   续播 seek 未返回退出迟到回调不重播。
5. **媒体源解析**（上游 `2b5640d` ② → `627b0ff`，9 文件
   +797/−17，原子组）：列表只存无凭据条目地址
   `/Videos/<id>/stream`，不再整季拼 api_key、拿 itemId 冒充
   mediaSourceId；选中/切集/重试时才请求 PlaybackInfo 取真实
   MediaSourceId+PlaySessionId（选 direct play 源、校验
   sourceKey/origin/路径前缀），凭据改走 Authorization 头经本机
   中继发送，跨域 302 时中继剥离凭据。补上游既有依赖
   currentUser/MediaServerUserInfo/_post（约 55 行）；readRawMeta
   换流光 readString/writeString，设备 ID 键
   `juju.mediaLibrary.deviceId`；Authorization 品牌字面量改
   Liuguang。identity 文件整文件新增。player_page 媒体分支
   （initialPlay 只带条目标识、_resolve 共用分支让 MPV/外部/下载
   拿新鲜会话、_openWithMpv 中继未就绪回退内置）、
   default_external_player 直贴（含 isMpv 未归一化修复、未解析
   播放页不交外部、多集 M3U 对 media/带 headers 不生成）、
   cast_part media 不生成 M3U。app_state 三 hunk：中继判定按 host
   精确匹配（查询串 localhost 不能绕开）、本机地址带
   Authorization 强制经中继、media 历史只存可重新取源的条目路径
   并清 headers。测试：media_source_resolution 整取改包名 juju
   （signIn 两用例随 ④ 账号登录组）、play_relay 追加中继判定
   用例、features_page_test 媒体历史用例救出并入、c_server 条目
   取源用例适配 test/media_library/（历史断言按流光 ephemeral
   现状）。
6. **桌面收起+MPV**（上游 `2b5640d` ③ → `cc3b8ab`，7 文件
   +120/−2）：chrome_auto_hide 新增 pointerExitDelay（500ms）：
   鼠标离开画面快速收起、回来恢复正常延时，离开时清 hovering。
   适配流光无 TV 焦点保持（focusHolding），player_page 全页
   MouseRegion 加 onEnter/onExit，不带上游 _releaseChromeFocus
   （流光按钮焦点本就不阻止收起，等价已具备）。MPV open 新增
   playlist 参数：本地多集 M3U 用 `--playlist=`，普通媒体用
   `-- <url>` 防 URL 以 `-` 开头被当选项注入（网络 HLS 不走
   --playlist 解析）；io/web 签名同步，两处调用点传 playlist:。
   isMpv 未归一化 bug 已随 ② default_external_player 直贴修复。
   剥：顶栏置顶按钮（流光已有同 tooltip/图标/_toggleAlwaysOnTop）、
   进度条 hover 气泡（流光无时间轴预览对应物）。小窗拖动死设置
   （miniWindowDragAnywhere 有开关无实现）补活属功能补全非修复，
   默认不取，未混入本组。测试：chrome_auto_hide 补 pointerOutside
   两用例；player_lifecycle 补 Windows 鼠标离开 500ms 隐藏、反复
   唤出语义节点 id 不变（置顶按钮 tooltip 作锚点）。
7. **媒体服务器账号登录**（上游 `2b5640d` ④ → `893924f`，
   4 文件 +310/−57，耦合干净才取）：signIn 账号密码只提交到用户
   指定的 HTTPS 端点（或本机 HTTP），裸 http.Client 不跟随重定向
   （绕过 AppHttp 的 cookie/DoH 是刻意的，勿顺手改），只保存返回
   token+userId，不保存密码；依赖 ② 的
   _authorization/MediaServerUserInfo。对话框 API Key/账号登录
   分段切换、密码框 obscure、改服务器地址清空已填凭据（防旧 token
   发给新主机）、API Key 改 obscure、测试/登录期间禁用输入、
   DialogRoute 等路由完成再 dispose 控制器；与本页现有 Material
   对话框同风格，不引入新样式，Apple 风格适配无额外改动。剥
   media_library_page 其余 hunk（incognitoProvider/成员校验/
   displayTitle/本地作品 toast，依赖成员档案/本地媒体库
   repository，流光无对应物）。测试：media_source_resolution 补回
   signIn 两用例（只存 token、拒绝明文远端与重定向）；c_server
   登录对话框用例适配 test/media_library/（拒绝明文远端并清除
   密码）。

## 2. 剥了什么 / 没合什么及原因

- 剥：上游四 jar 二进制与 `_shimsRev` 21→22（流光自己 18→19）；
  沉浸版 group_about.dart 与 web 版 liveType；prefetch 取消行
  （无预热基础设施）；成员 viewing tracker 两行；顶栏置顶按钮
  （已有）；进度条 hover 气泡（无时间轴预览对应物）；小窗拖动死
  设置 miniWindowDragAnywhere 补活未做（功能补全非修复）；
  media_library_page 的 incognito/成员/本地作品 hunk。
- 没合：`dff3780` 单部电影播放/续播——研判纠正：是上游私人媒体库
  （本地目录扫描）单片 token bug，8 文件流光全不存在，属本地
  媒体库暂缓池；在线电影「正片」无同类问题。`eebce46` 沉浸焦点
  属沉浸/TV 路线，跳过。`3f80da1` 推送整体跳过（流光已删推送
  入口，signed URL 源播放部分已被 `a8d4692` 覆盖），仅 salvage
  两条签名保留测试。
- 暂缓不变：#88 material_ui、#73 下一集预热、#52 WebDAV 分享、
  #85 跨 profile 收藏、成员/儿童档案、离线下载、本地媒体库（含
  `dff3780`）、追剧日历/更新提醒、智能选源/屏蔽管理、安卓截图/
  字幕偏移入口。
- 相邻缺口（不在本批 diff 内、未顺手做）：raw_play 持久会话/历史
  （media 仍 ephemeral、detail.id=标题）；海报 imageUrl 仍拼
  api_key；下载落盘 Authorization（旧行为 api_key 落盘，
  不恶化）。凭据面：新路径把 Authorization 交给中继与（relay 未
  就绪时）内置播放器 httpHeaders；外部播放器路径已做 headers
  守卫回退。

## 3. 没动的（产品规则核查）

14 个内置源未改；无直播/TV/一起看/功能 tab/推送；导入只在设置
（本地 JS 入口只在设置「订阅与站点」与导入弹窗，弹窗唯一调用方
是设置页）；选择器只在设置；审计跳过 JAR 站；直播站过滤保留
（`a8d4692` 不触 lives/isLiveSite）；网盘登录保留；Apple 视觉
风格；不引入 material_ui/cupertino_ui（新文件 import 一律
flutter）；换源硬规则（按集名/集号匹配、缺集不回退第 1 集、保
播放位置）与跨源恢复 C2 未动；安卓适配平板。

## 4. 验证

- 每组 commit 前本地 `flutter analyze` 改动文件无问题 + 相关单测；
  最终全量 `flutter test` **1432 过 / 53 skip / 2 失败**，
  2 失败为已知 `runtime_direct_test` JVM 本机用例（CI 过）；
  analyze 全仓无问题。
- 行为变化已写入 CHANGELOG：切集即停播、取链失败旧集不续播。
- CI 与双包结果见发版补记（本文件后续追加）。

## 5. 真机待验（安卓 + Windows）

- 本版新项：本地 JS 导入（设置「本地 JS」格、弹窗警告文案）；
  带 token/签名的 CMS 站打开/搜索/播放；`@Referer=` 直链播放；
  关启动查更新（关后冷启动不弹窗、手动检查仍可用）；切集即停
  （取链慢的 JAR/网盘源切集旧声音立即停、新集正常起播、退出播放
  页瞬间无残音）；取链失败旧集不续播（错误页+自动换线）；
  跨源保进度回归（手动+自动各一次，C2 不被切集退役碰坏）；
  Emby/Jellyfin 列表播放+切集+历史里无 api_key/PlaySessionId
  （本机 127.0.0.1 与局域网 IP 服务器各一次，中继判定不同）；
  账号登录（HTTPS 与本机 HTTP、明文远端被拒、改地址清凭据）；
  Windows 鼠标离开 500ms 收起/移回唤出；MPV 多集 playlist 切集、
  单集 HLS 正常；Windows JAR 蜘蛛站抽查（本版 shims 为 CI 现编
  字节，夸克/UC 扫码顺带验）。
- 旧未验项保留：v3.3.0 八项（长按倍率/按剧倍速/书签/Windows
  截图/字幕偏移/诊断/手动换线/自动换源确认框）、A 批抽查、
  B 批 Windows 扫码与字幕选单、既有未验（SurfaceView、游客直链、
  安卓蜘蛛配置中心、0827/小马/老刘备蜘蛛站、qist、全屏瞬切等）。
  清单：workspace/proactivity/
  liuguang-v3.3.1-verification-checklist.html（旧勾选键不变）。

## 6. 发版补记（2026-12-21）

- 推送：本地 8 个 commit（8a76d76/376ab8d/127ab97/df1bf5d/627b0ff/
  cc3b8ab/893924f/fcc8f01）经 GitHub REST Git Data API 复制到远端，
  SHA 逐一一致，main 与 selective/upstream-features 同步到
  fcc8f01，tag v3.3.1 指向 fcc8f01。脚本存目标 hidden_files/
  release-v3.3.1/。
- 自动发版链路：Create Release on tag 成功（RELEASE_PAT 刷新后
  第二次正式发版），Release 自动创建并触发双端构建，无需 API 兜底。
- CI 全绿：Liuguang build（push main）success、Build Android APK
  （release）success、Liuguang build（release/Windows）success；
  Windows job 本版新增 shims 重建+ZIP 双份 SHA-256 校验三步
  首次实跑通过。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.3.1
  - Liuguang-android-v3.3.1-arm64.apk，85,515,101 B
  - Liuguang-windows-v3.3.1-x64.zip，213,139,307 B
  - 双包直链 range 请求验证 206 可下载。
- 上游基线推进到本批四组（0cb0f71/a8d4692/f671b97/2b5640d）区域；
  范围外 f8512dc（semantics crash+material_ui）未取，下次每日检查
  与该基线对比，暂缓池见 §2，不要重复汇报。
