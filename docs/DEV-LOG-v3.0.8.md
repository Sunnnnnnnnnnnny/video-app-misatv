# 聚剧 v3.0.8 开发日志与问题处理留痕

> 版本：3.0.8+28 · 分支 `selective/upstream-features`（42 个合并提交 + 4 个发版提交）· 2026-12-14
> 事实来源：用户 2026-12-08「先研究一下他提交的新功能，看看有没有我们需要的，按需合并」；
> 用户 2026-12-08「一起看这个功能直接去掉」；用户 2026-12-11「先放着，发版前再修」（两个桌面小修）；
> 用户 2026-12-14 18:03「如果不需要就直接发3.0.8」（不需要大重构就直接发）

## 1. 总览

v3.0.7 之后上游 MisaTV 连续更新五批（2026-12-08 至 12-12，含 v1.6.0 发版），本版按「先研究、按需合」逐批选择性合并，不整仓 merge：

1. **五批按需合并**（42 个提交）：蜘蛛 action() 全链路（配置中心/扫码登录）、网盘免登录直链、安卓 SurfaceView + Windows 全屏瞬切、JAR 首页缓存与预热、猫源新式 bundle 等；沉浸/TV/功能页/一起看/AList 等不要的全部跳过。
2. **移除「一起看」**：用户拍板整套删掉（设备流转与组播锁保留）。
3. **spider-host.jar 重编**（2026-12-11，含 action() 分支，`_shimsRev` 16→17）。
4. **发版前两个桌面小修**（2026-12-14，12-11 重构审计定下的）：桌面代理改写对齐安卓宿主契约判断；桌面首页回落补 homeContent(false) 重试与去重合并。外加一行过期注释修正、补回 v3.0.5 开发日志。

真机验证状态如实写：测试包 12-12 已交付用户，action()/游客直链/SurfaceView/Windows 全屏的真机验证结果用户未确认，12-14 用户决定直接发版。

## 2. 改动清单

### 2.1 第一批（2026-12-08，上游 13 个提交至 `9e4ba0a`）

取：安卓 Wi-Fi 组播锁（流转面板可直接发起推送）、HoverMarqueeText 尺寸修复、catvod 可选动作 404 返回空串与猫源自指地址走中继、订阅可改地址 + 自定义名称跨端同步、首页「仅搜索当前站点」、播放器顶栏显示分辨率、剧照横图优先、DEX 超限字符串常量预修补。
跳过：纯 dart format 提交、沉浸/TV 左导航、功能页搬家（隐身/Boss 键/性能）、播放器面板 hover。
另：用户决定移除「一起看」，整套删掉（`d87b087`，22 文件 +7/−3257）；流转、LAN 同步、本地中继、组播锁保留。

### 2.2 第二批（2026-12-09，上游 9 个提交至 `9c58b9b`）

取 5 个：JAR 首页磁盘缓存 + 预热去重/重试 + 当前站点优先预热；「鼠标移动唤出控制栏」开关（默认开）；组播锁改反射调用（修 compileSdk 36 编译失败）；catvod 新式 CatPaw/panzy bundle；流转接收方退出时把进度回传推送方。
跳过 4 个：沉浸/大屏设置与功能页、一起看、功能页网盘推送、大屏布局适配。

### 2.3 第三批（2026-12-10，上游 15 个提交至 `d0229dc`，用户批准两批一起合含 action 全链路）

小批 6 个：安卓预热改走插件链路（修 12-09 合入的预热误走桌面 JVM、白等一轮）；嗷呜 Cookie 双通道补写；设置页发送最新日志；详情 45 秒缓存；搜索聚合缓存核心；海报标题单行 + 悬停跑马灯。
action 全链路：`action()` 配置中心与扫码登录、安卓原生对话框桥、Kotlin 编译修复、历史续播选集补全、猫源凭据同源同步、网盘面板按源分类。直播 `live()` 不取，沉浸 hunk 丢弃。
跳过：一起看两个提交、关于页贡献者两个提交、AList（无对应源）。延期：dex2jar 修补（无复现案例）、桌面 stub 桥 Java 侧。

### 2.4 第四批（2026-12-11，上游 v1.6.0，10 个新提交）

取 8 个：解析认 `classes` 复数键与裸网页地址返回；构建标记 + 嗷呜凭据/空分类诊断 + homeVideoContent 合并补充；首页分类回落保留 classes；随包带 ZXing core（修嗷呜扫码登录崩溃）；无 action 的配置条目按 vod_id 开网页；vod_id 是 action 名时按 action 调蜘蛛；安卓代理改写只接管宿主契约地址；配置条目备注是网址时直接打开。
跳过 2 个：上游版本号 1.6.0、发版资产命名（本 fork 自有版本与流程，不发 TV 包）。
同日重编 spider-host.jar（23,581 字节，含 action() 分支），`_shimsRev` 16→17，旧安装自动刷新 jar。

### 2.5 第五批（2026-12-12，上游 2 个提交至 `2ec5563`）

取 2 个：网盘免登录直链（游客态取链，默认关；上游开关在功能页，本 fork 挪到设置「网盘账户」卡片，否则默认关且无处开启）；安卓 SurfaceView 输出 + Windows 全屏瞬切（去压黑）。
跳过：功能页、推送面板、直播播放器整段、README 功能列表段。本批没动 Java，jar 不重编（仍是 12-11 版）。

### 2.6 发版前小修（2026-12-14，12-11 重构审计定下的两项 + 注释）

- **桌面代理改写对齐安卓**（`06870b1`）：桌面 `rewriteLocalProxy` 之前把 9978/-1/0 端口的 `/proxy` 地址全改写到 JVM 端口，包括嗷呜多线程代理 `/proxy?url=…&thread=…`，蜘蛛 `proxy()` 不认识参数，Windows 嗷呜源报 invalid or unsupported media。抽共享 `isHostProxyUrl()`，桌面先过判断，安卓改用同一函数。
- **桌面首页回落对齐安卓**（`850f9ec`）：桌面 `_home` 补 homeContent(false) 重试补分类；分类或条目为空时问 homeVideoContent 并按「名字 + action」去重合并（之前只在条目为空时问、且直接替换）。合并抽共享 `mergeHomeItems()`，安卓改用同一函数。
- **过期注释**（`fed2268`）：`spider_action_opener.dart` 还写「jar 还是旧版」，jar 已于 12-11 重编，改成如实说法（缺的是桌面原生对话框桥）；early-return 逻辑不变。
- **补回 v3.0.5 开发日志**（`eedb80f`）：原在本地 main `59e278e` 未推送，分支上缺这份，发版前带入，内容原样。

## 3. 决策留痕（实现时拿不准、自己定的地方）

### 3.1 不整仓 merge，按需 cherry-pick

上游五批里混着沉浸/TV/功能页/一起看等本 fork 不要的东西，整仓合并冲突面大且会把删掉的功能带回来。逐批研究、只取需要的，跳过的在每批记录里写明（`~/workspace/goals/misatv-fork/hidden_files/selective-merge-2026-12-*.md`）。代价是每批要手工适配 fork 差异（如游客直链开关位置、测试包名）。

### 3.2 游客直链开关放设置「网盘账户」

上游把开关放功能页，本 fork 没有功能页。放设置「网盘账户」卡片（WebDAV 行之后），默认关，与网盘登录同一处，用户找得到。

### 3.3 桌面 action() 原生对话框延期

桌面 stub 桥 Java 侧没合，桌面点配置中心仍回落宿主自绘网盘面板。jar 已含 action() 分支，缺的是原生对话框桥接；等有真实需求再做。

### 3.4 不做大重构

12-11 只读审计（39 提交时点）：analyze 干净、删掉的功能清得彻底、新文件都有调用方、无大段死代码。三个大文件（播放器、全局状态、蜘蛛核心）是上游与 fork 共同的历史包袱，拆分风险大、无具体痛点，不动。只做审计点名的两个桌面小修。

### 3.5 真机验证未确认就发版

测试包 12-12 交付后用户未回验证结果，12-14 用户明确说直接发。发版记录如实写未确认，不编造通过结论；出问题靠后续小版本修。

## 4. 时间线（大事记，CST）

- 2026-12-08 — 上游 13 个新提交；用户定「按需合并」；第一批合完；用户决定移除一起看并删掉。
- 2026-12-09 — 上游 9 个新提交；用户批准研究后按需合；第二批取 5 跳 4。
- 2026-12-10 — 上游推进到 `d0229dc`（15 个提交）；用户批准两批一起合含 action 全链路；分支 30 提交。
- 2026-12-11 — 上游发 v1.6.0；第四批取 8 跳 2；重编 spider-host.jar（`_shimsRev` 17）；重构审计完成，两个桌面小修用户定「发版前再修」；分支 39 提交。
- 2026-12-12 — 上游 2 个新提交；第五批取 2（游客直链、SurfaceView/全屏瞬切）；分支 42 提交，HEAD `1babadf`，经 REST API 复制推送到 GitHub（42 个 SHA 与本地一致）；CI 测试包构建成功（run 48918687300，约 9 分钟），签名 APK（85,199,337 字节，版本号仍 3.0.7）当晚交付用户；视频源更新检查同日完成（3 个源换新蜘蛛 jar，重导入默认源即得，`builtin-sources.json` 不用改）。
- 2026-12-13 / 12-14 — 上游无新提交（12-14 复核，HEAD 仍 `2ec5563`，最新版仍 v1.6.0）。
- 2026-12-14 18:03 — 用户批准直接发 v3.0.8；做两个桌面小修 + 注释 + 补 v3.0.5 日志；版本号升 3.0.8+28，写 CHANGELOG 与本日志；推送、快进 main、打 tag v3.0.8 发版（结果见 §7，发版后补记）。

## 5. 提交记录

分支 `selective/upstream-features` 相对 v3.0.7（`a8ddc88`）共 51 个提交：五批合并 42 个（`11e76b5`…`1babadf`，逐批清单见 §2 与各批 selective-merge 记录）+ 发版 9 个：

- `06870b1` — fix(desktop): 桌面代理改写对齐安卓宿主契约判断，嗷呜多线程代理不再改写。
- `850f9ec` — fix(desktop): 桌面首页回落对齐安卓（homeContent(false) 重试 + homeVideoContent 去重合并）。
- `fed2268` — docs: 修正 spider_action_opener 过期注释（jar 已于 12-11 重编）。
- `eedb80f` — docs(v3.0.5): 带入开发日志（原本地 main `59e278e`，未推送）。
- `76ad006` — release: v3.0.8（版本号 3.0.8+28 + CHANGELOG + 本日志）。首个 tag 指向它，后因 CI 暴露问题（见 §6）tag 移到 `a1f9f40`。
- `ed5f626` — style: dart format backup_section.dart（12-10 合并带入的格式违规，CI 格式检查抓到）。
- `96a5217` — fix(release): kAppVersion 跟升 3.0.8（发版提交漏改常量，守护测试抓到）。
- `2c72051` — fix(ui): 网盘配置小块高度放宽，修底部 2.2px 溢出。
- `a1f9f40` — test: 更新上游合并后过期的测试期望（编辑弹窗标题 / WebDAV 路径 / 转换产物修订号 / tearDown 清理容错）。**tag v3.0.8 最终指向此提交**，main 与分支同在此处（本补记提交在其后）。

## 6. CI 记录

- 2026-12-12 测试包构建：run 48918687300（分支 `1babadf`），安卓构建 success，约 9 分钟；签名为 release keystore、arm64-only、16KB 对齐、Node/Python 运行时、CatVod 宿主类过 R8 均通过。产物 `JuJu-android-v3.0.7-arm64`（artifact 84,028,012 字节，APK 85,199,337 字节）。
- 2026-12-14 发版 CI 过程（tag 先指 `76ad006`，后移 `a1f9f40`）：
  - `release-tag.yml` run 49261684184 **失败**：仓库 secret `RELEASE_PAT` 已失效，`gh release create` 返回 401 Bad credentials。改为用 API 直接建 Release（效果相同：release:published 触发双构建）。**待办：用户在仓库 Settings → Secrets 里刷新 RELEASE_PAT**，否则下次打 tag 还会同样失败。
  - 安卓构建首跑 run 49261835757 失败：Gradle 解析不到 `kotlin-stdlib:2.2.21`（plugins.gradle.org 临时故障，与本次代码无关），重跑后 success。
  - `build.yml` push run 49261679152：Windows job success；analyze+test 在格式检查失败（`backup_section.dart` 一处，12-10 合并带入、分支从未跑过完整 CI 故一直未暴露），`ed5f626` 修复。
  - 格式修复后 push run 49263584401：格式/analyze/Windows 过，单测 1310 过 / 2 跳过 / **7 失败**：2 个是 `kAppVersion` 漏升（`96a5217` 修）、1 个网盘小块真实溢出（`2c72051` 修）、4 个合并后过期测试期望（`a1f9f40` 修）。新写的 `jar_proxy_url_test` / `jar_home_merge_test` 全部通过。
  - 修复后 push run 49269624497（`a1f9f40`）：**全部 success**（analyze+test + Windows）。
  - 因首版双包内含 `kAppVersion=3.0.7`（设置页显示错版本、更新检查会循环提示），且下载链接尚未发出，删除首版 Release 与 tag，在 `a1f9f40` 重建。重建后 release 构建：安卓 run 49271389648 success，Windows run 49271389656 success（含 analyze+test）。

## 7. 验证结果

### 7.1 本地

- `flutter analyze`：No issues found（42 提交时点与发版小修后各验一次）。
- `flutter test`：发版时发现**本地已能跑**（此前记录的 native assets 缺库问题不再复现）。全量 1315 过 / 2 跳过 / 2 失败，2 个失败是 `runtime_direct_test` 的 JVM 用例（仅支持 Windows/macOS，Linux 本机必然失败，CI Windows 上通过）。7 个 CI 失败用例本地逐个复现修复后，受影响 6 个测试文件 47 个用例全过。
- 分支推送校验（12-12）：远程 42 个提交 SHA 与本地逐一一致，compare ahead_by=42，最终 tree SHA 与本地 HEAD 一致。

### 7.2 真机

- **未确认**：spider action()/扫码登录、网盘游客直链、安卓 SurfaceView、Windows 全屏瞬切，测试包 12-12 已交付，用户未回验证结果，12-14 决定直接发版。蜘蛛站手机验证（0827/小马/老刘备）仍欠着。

### 7.3 发版

- 2026-12-14 19:03 CST 重建 Release（首版 18:09 建、因包内版本常量问题删除重建，过程见 §6）：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.0.8 ，tag 指向 `a1f9f40`，main 与分支同步快进到同一提交（本补记在其后）。
- 双包已挂 Release 且直链 HTTP 200 验证（2026-12-14 19:12 CST）：
  - 安卓 `JuJu-android-v3.0.8-arm64.apk`，85,174,089 字节：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/download/v3.0.8/JuJu-android-v3.0.8-arm64.apk
  - Windows `JuJu-windows-v3.0.8-x64.zip`，212,473,554 字节：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/download/v3.0.8/JuJu-windows-v3.0.8-x64.zip
- 包名均带版本号 3.0.8（用户硬性要求）。安卓包为 release keystore 签名（CI 校验步骤通过）。

## 8. 测试清单

- 新增/扩展（发版小修）：`test/jar_proxy_url_test.dart` 新增嗷呜多线程代理不改写、裸 `/proxy` 不接管、`isHostProxyUrl` 契约形态判断；新增 `test/jar_home_merge_test.dart`（去重合并：同名同 action 去重、同名不同 action 保留、顺序保持、空入参、extra 内部去重）。
- 五批合并带入的测试随各批提交（如 `drive_guest_test`、action 链路与猫源相关用例），CI 全量跑。

## 9. 没动的（留痕）

- **Boss 键**：Windows 全局热键，用户还没定去留，碰都没碰。
- **网盘登录**：设置「网盘账户」+「下载与网盘」，用户 2026-12-06 23:03 说必须保留。
- **0827 / 小马 / 老刘备**：三个源都没删，等用户手机验蜘蛛站。
- **allowBackup=false、不自动导入、导入只在设置里、片库浏览、选择器只在设置、审计只在设置、直播站过滤**：全部保留。
- **签名与仓库设置**：keystore、4 个 ANDROID_* secret、RELEASE_PAT、GOOGLE_SERVICES_JSON 都没动。

## 10. 待办留痕（发版后仍未做的事）

- **真机验证**：action()/扫码登录、游客直链、SurfaceView、Windows 全屏瞬切，等用户实测反馈；有问题发小版本修。
- **用户手机验蜘蛛站**（0827 / 小马 / 老刘备，各 2–3 个）+ 删旧订阅重导入新 13 源（顺带拿到 12-12 检查发现的 3 个新蜘蛛 jar）：仍欠着。
- **桌面 stub 桥 Java 侧**：桌面原生配置中心对话框，延期中。
- **dex2jar 修补**：无复现案例，延期中。
- **Boss 键去留**：用户还没定。
- **v3.0.8 订阅编辑交互稿**：2026-12-09 已交付，等用户看。
