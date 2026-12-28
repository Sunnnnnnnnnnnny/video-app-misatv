# 流光 v3.5.5 开发日志与问题处理留痕

> 版本：3.5.5+50 · 分支 `main` · 2026-12-28
> 事实来源：Boss 放行上游 2026-12-28 小批建议取部分（2026-12-28
> 19:06「干」）；研判记录 upstream-check-2026-12-28.md。
> 上游基线 0c69b91 → 73201e2（无新 release，最新仍 v1.7.3）；
> 只取 5683a33（#116），73201e2（#117）整项跳过。
> 选择性合并，非全量 merge；覆盖安装即可。
> 边播边缓存仍暂缓待 Boss 单独拍板，未取、未顺带。

## 1. 本版取了什么（1 组）

- **`f6c5783` Windows 本机 MP4 range 校验与 Yaozhi 窗口确认
  （上游 5683a33 #116）**：
  - 中继：新增 `RelayAccessPolicy.isLocalProxyMp4`（回环
    `/proxy/play/*.mp4`）；这类地址与 B 站 MP4 共用有界分段
    （`_mp4Range` 首块 1MB/后续 8MB、`joinedLength` 拼接完整
    区间）；返回偏移校验 `_wrongProxyRange`（错位/整片 200
    非零起点先回退原始区间重试一次，仍错位 502；If-Range
    验证失败允许整片 200 但 206 必须对齐）；续拼允许代理截短
    的连续短片（`_resumePlayBody` 按实际返回终点续取，偏移
    断层/总长变化/ETag 变化拒绝拼接）；JVM `/proxy/play`
    路由同走 `_handlePlay` 校验（查询串只属上游，不解析
    ck/hk；僵尸拦截与会话登记按播放器实际地址）；源的旧
    Range/If-Range 探测头不覆盖本次 seek；`preparePlay`
    对本机 proxy MP4 强制经中继且不注入网盘账号 Cookie；
    外部片单选集预热后解除僵尸标记。
  - Yaozhi：新增 `mpv_sessions.dart`（按 PID 枚举可见顶层
    窗口、15s 超时、取消/提前退出回收本次进程、依赖中继的
    会话保活与退出正常关闭）；`MpvExtension.open` 改非分离
    启动、等待窗口确认才返回、失败抛 `MpvException`（不泄
    命令行直链/请求头）、依赖中继时 Job 收养；默认外部播放
    器与播放页「用 MPV 播放」先提示等待、窗口出现才确认
    移交/写历史，超时回退内置；主窗口与独立播放窗口退出
    时清理 Yaozhi，独立窗口移交后隐藏并保留中继到播放结束。
  - 适配：流光无边播边缓存块缓存，未取上游
    `requireFullRange`/块缓存服务路径，保留本地整文件缓存
    （206 分段响应本就不进整段缓存）；无直播/成员档案，
    独立窗口只保留点播路径（标题仍「流光」）；上游测试
    `buildTestApp` 本地不存在，`local_proxy_mp4_relay_test`
    改按本地既有方式搭 AppState，包名 kniephos→juju。
  - 单测：上游 `mpv_sessions_test`、`local_proxy_mp4_relay_test`
    全组 + `default_player_resume_test` 新增 Yaozhi 窗口
    显示/超时两例。特别核：v3.5.4 的 B 站 MP4 分段中继
    （`bili_mp4_relay_test`）与历史续播外部交接
    （`default_player_resume_test` 既有例）仍过。

## 2. 跳过 / 暂缓

- 73201e2（#117）档案权限与内容过滤分离：整项跳过。已核实
  流光无同类误隐藏（过滤未激活时首页原样返回、隐藏计数恒
  0；ConfigProfile 是订阅档案，不与成员权限混用）；不启用
  成员/儿童档案。
- open PR #109 Linux：未合并，不取（平台层去留待 Boss）。
- 边播边缓存：仍暂缓待 Boss 单独拍板，未取、未顺带。

## 3. 研判纠正

- 无。研判与实际 diff 相符；5683a33 可干净分离，未拖入
  直播/TV/一起看/推送。适配差异见上（块缓存与测试搭建）。

## 4. 验证

- 本地 format（CI 方式 `dart format --output=none
  --set-exit-if-changed lib test tool`）：626 文件零改动。
- 本地 analyze：No issues found。
- 本地 flutter test 全跑：+1705 ~62 -2（2 个 runtime_direct
  JVM 本机失败为已知、CI 为准；golden 本地零 diff）。相关
  四文件（mpv_sessions/local_proxy_mp4_relay/bili_mp4_relay/
  default_player_resume）+34 ~1 全过。
- CI：Liuguang build（push main）/ Liuguang build（release）/
  Build Android APK（release）三条 success；Create Release
  on tag 一条 failure——日志 401 Bad credentials，
  RELEASE_PAT 已再次过期（2026-12-18 刷新）。按既定路线
  API 兜底建 Release（published 事件触发双端构建），双包：
  安卓 Liuguang-android-v3.5.5-arm64.apk 86,650,938 B、
  Windows Liuguang-windows-v3.5.5-x64.zip 213,467,729 B，
  Range 206 直链与远端 main/selective/tag SHA（d40d608）
  核验通过。RELEASE_PAT 需 Boss 刷新后下版恢复自动链。
- 真机待验（清单随发版）：Windows 网盘大 MP4 交 Yaozhi
  窗口弹出/拖动/尾部 seek、等待超时回退内置且不写历史、
  退出应用后无 Yaozhi 残留进程、独立窗口移交后隐藏且
  播放不断流、B 站 MP4 与历史续播外部交接回归；删旧订阅
  +重新导入 14 源仍在既有未验项中。
