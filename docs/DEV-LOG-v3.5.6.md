# 流光 v3.5.6 开发日志与问题处理留痕

> 版本：3.5.6+51 · 分支 `main` · 2026-12-30
> 事实来源：Boss 放行上游 2026-12-30 小批（「干」，只取 MKV 项，
> 未放行 PR #119 先修）；研判记录 upstream-check-2026-12-30.md。
> 上游基线 73201e2 → e896a85（3 提交：8e65de2 #118、
> 0c9e9cd 1.7.4 发版准备、e896a85 MKV；上游版本 1.7.4+23，
> Release 是否已正式发布未核实）；只取 e896a85。
> 选择性合并，非全量 merge；覆盖安装即可。
> 边播边缓存仍暂缓待 Boss 单独拍板，未取、未顺带。

## 1. 本版取了什么（1 组）

- **`7cfdc08` 本机 MKV range 校验与 seek 诊断日志
  （上游 e896a85，#116 后续，13 文件 +423 -90）**：
  - 标记链：`preparePlay(forYaozhi:)` 只在交给 Yaozhi MPV
    时（播放页「用 MPV 播放」、默认外部播放器为 Yaozhi）
    对本机 `/proxy/play/*.mkv`（非 HLS、非中继自身端口）
    打 `externalMkv=1` 中继标记且不注入网盘账号 Cookie；
    外部片单按会话保留 `forYaozhi`，下一集按各自片单
    取流，不影响其他播放器。内置播放的 `forceRelay`
    不带标记，本机 MKV 不改道。
  - 中继：`RelayAccessPolicy.isLocalProxyMkv` 与 MP4 共用
    本机文件判定；显式标记的 MKV 与本机 MP4 共用有界
    分段（`_videoRange` 首块 1MB/后续 8MB、`joinedLength`
    拼接完整区间）与偏移校验 `_wrongProxyRange`；重试
    条件扩为 416/区间不匹配/MKV 分段无法续拼（如
    chunked 无长度，尾读已完整返回则不重开），只重试
    一次、仍错位 502；`_canResumeMedia` 只拼接长度已知
    无压缩媒体，兼容 `application/x-matroska` 与
    `identity` 编码，不放宽磁盘缓存策略；源的旧
    Range/If-Range 探测头不覆盖本次 seek。
  - 日志：本机 MP4/MKV 每次上游请求记一行诊断（播放器
    Range、上游 Range、重试原因、状态、Content-Range、
    Content-Length、响应头耗时）；`_rangeForLog` 只放行
    单一字节区间，地址/凭据/异常头值一律隐藏；网络异常
    包装为不含片源地址的 HttpException。原「Range 改写」
    两行日志对本机视频不再重复打。
  - 适配：流光无边播边缓存块缓存，未取上游
    `requireFullRange` 块缓存路径，保留本地整文件缓存
    （与 v3.5.5 同）；本地 `preparePlay` 无上游
    `cacheVideo`/streamCache 项，`externalMkv` 按同一
    意图接入 guest 与普通两条 wrap 路径；JVM 自有
    `/proxy/play` 路由仍只 MP4 走 `_handlePlay` 校验
    （上游注释同口径，MKV 不进 JVM 路由）；包名
    kniephos→juju，测试按本地既有方式搭 AppState
    （无上游 buildTestApp）。
  - 单测：上游三份测试全组适配（`local_proxy_mp4_relay`
    新增 MKV 路由/尾读/错位重试+日志脱敏/短分段续拼/
    chunked 回退，`external_playlist` 片单保留
    forYaozhi，`default_player_resume` Yaozhi 收到
    MKV 中继地址且超时后内置仍用原地址）。特别核：
    v3.5.5 MP4 range 校验与分段中继、B 站 MP4 中继
    （`bili_mp4_relay_test`）、历史续播外部交接
    （`default_player_resume_test` 既有例）回归仍过。

## 2. 跳过 / 暂缓

- 8e65de2（#118）标题栏分辨率：整项跳过。已核实流光
  顶栏副标题已是「集名 · 站点 · 线路 · 分辨率」，
  分辨率未被线路覆盖，问题在流光不发生。
- 0c9e9cd 1.7.4 发版准备：版本号/汇总不取；TV/档案
  部分按既有规则跳过，播放/订阅部分此前批次已处理。
- open PR #119（JAR DEX 检测死循环）：未合并、Boss
  未放行先修，绝对不取；bug 在流光真实存在（触发
  条件窄），等上游合并后随下一批取。审计跳 JAR 规则
  不变。
- open PR #109 Linux：未合并，不取（平台层去留待 Boss）。
- 边播边缓存：仍暂缓待 Boss 单独拍板，未取、未顺带。

## 3. 研判纠正

- 无。研判与实际 diff 相符；e896a85 可干净分离，未拖入
  直播/TV/一起看/推送。适配差异见上（块缓存、
  preparePlay 形状、JVM 路由、测试搭建）。

## 4. 验证（本地，CI 与双包见发版补记）

- format：全仓 626 文件零改动；analyze：无问题。
- 相关五份测试（local_proxy_mp4_relay / external_playlist /
  default_player_resume / bili_mp4_relay / relay_access）：
  +44 全过。
- 全量 flutter test（2026-12-30 重跑确认）：+1712 ~62 -2，
  仅 2 个 runtime_direct JVM 本机已知失败（只在
  Windows/macOS 过，CI 为准）；golden 零 diff。
- 平板适配：本版无界面改动（纯中继/取流逻辑与日志），
  既有平板布局不受影响。
- CI：Liuguang build（push main）/ Liuguang build（release）/
  Build Android APK（release）三条 success；Create Release
  on tag 一条 failure（run 52666234984）——RELEASE_PAT
  仍过期（2026-12-28 已确认）。按既定路线 API 兜底建
  Release v3.5.6（published 事件触发双端构建），双包：
  安卓 Liuguang-android-v3.5.6-arm64.apk 86,544,072 B、
  Windows Liuguang-windows-v3.5.6-x64.zip 213,438,034 B，
  Range 206 直链与远端 main/selective/tag v3.5.6 SHA
  （d47454f）核验通过。RELEASE_PAT 需 Boss 刷新
  （fine-grained，Contents+Actions RW，仅本仓，长过期），
  刷完 test tag 验自动链。
