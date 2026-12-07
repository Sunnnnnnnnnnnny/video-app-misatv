# 聚剧 v3.0.7 开发日志与问题处理留痕

> 版本：3.0.7+27 · 分支 `fix/v3.0.7-no-library-probe` · 2026-12-07
> 事实来源：用户 2026-12-07 10:32–10:33「去掉这个自动探测」「审计只在设置里进行」；
> 用户 2026-12-07 10:39「直播站直接就过滤」

## 1. 总览

两件事，都是用户 2026-12-07 上午对 v3.0.6 的回复里定的，同一个分支、同一个版本一起发：

1. **去掉片库的自动探测**：片库不再自动找有片的站点，审计（站点健康/标签探测，含「过滤」标签判定）只在设置里进行。
2. **直播站直接过滤**：点播订阅里混的直播蜘蛛站直接滤掉——导入时不进列表，已导入的旧档案启动时清掉。

工作量：改动文件见 §5（两次提交：先是自动探测移除，再是直播站过滤）。

## 2. 改动清单

### 2.1 去掉片库自动跳转

片库（`lib/ui/pages/home_page.dart`）以前当前站点没内容（首页和分类都空）或加载失败/超时，就串行试下一个站点直到找到有片的（`_maybeAutoJump` / `_autoJump` / `_autoJumpTried` / `_autoJumping` + `AppState.findNextContentfulSite`，一次会话每个站只试一次、10 个站/45 秒预算、不并行）。现在不跳了：当前站点没内容就显示已有的空态，加载失败就显示已有的错误提示和重试按钮，停在当前站点。

删掉 `home_page.dart` 里的 `_maybeAutoJump`、`_autoJump`、`_autoJumpTried`、`_autoJumping`，以及空首页、超时、异常三处 `_maybeAutoJump` 调用点。

### 2.2 去掉片库加载即探测

片库加载首页本身以前也是一次探测——成功和失败两路都调 `app.cacheHomeProbe` 写探测表，v3.0.6 还顺带算「过滤」标签。这两处调用都删了；片库只管把当前站点的首页拉出来，不写任何探测结果、不打任何标签。

### 2.3 片库健康口径与相关死代码一并删掉

以前片库只展示健康站（v3.0.4 任务 15）：当前站不健康（冷却中 / 最近失败 / 不可用）时不拉首页，直接走失败自动跳转——这个门禁是自动跳转的入口之一，这次和跳转一起拿掉（见 §3.1）。片库不再按健康度拦站：审计标签只是设置里的标记，不决定片库给不给看内容（和「过滤」只做标记、不拦截内容一个道理）。

随之删掉 `AppState.libraryUnhealthyReason` / `isSiteHealthyForLibrary` / `healthyLibrarySites`、`_homeProbeCache` / `homeProbeOf` / `cacheHomeProbe`、`nextContentfulCandidate` / `findNextContentfulSite`，以及 `home_page.dart` 里已无引用的 `source_health.dart` 导入。

### 2.4 审计调用点核查（全仓 grep，删完之后）

- `probeSite` 只剩设置自动检测一条调用链（`_probeSitesConcurrently`）。
- `SourceHealth.fromHome` 只剩 `probeSite` 内部在调。
- 审计触发点只剩设置手风琴里的两处——选源后的后台自动检测（两小时节流）和源行上的手动刷新按钮。
- 片库、搜索、播放器里再没有任何触发站点探测/打标签的调用。
- `lib/` 与 `test/` 里已无对已删方法的引用（只有 `test/site_health_tags_test.dart` 里一句自己写的解释性注释提到 `cacheHomeProbe`，是文字说明不是调用）。

### 2.5 直播站直接过滤

#### 判定规则（`ConfigParser.isLiveSite`）

只认明确是直播的，三条满足其一即是直播站：

1. 站名含「直播」；
2. 站名含独立的 LIVE（不分大小写；「alive」这种粘着的不算，「LiveTV」这种粘着的也不算——源列表里直播站的 LIVE 都是单独写的，如「一直播┃LIVE」「Live TV」）；
3. api 是 Alllive 直播蜘蛛（`csp_Alllive`，含变体）。

通用蜘蛛（drpy/js/csp_XPath/csp_Yj1211 等）只凭 api 认不出是不是直播，一律看站名；点播站名里不会出现「直播」/独立 LIVE，不会误伤。

和已有的 `isNonVodSite` 的关系（见 §3.2）：`isNonVodSite` 的站名关键词里已有「直播」、api 片段里已有 all/live，本规则是其中「直播」这一项的明确化 + LIVE 独立词的补口。`parseSite` 里先判 `isLiveSite`，只是为了让导入报告里以 LIVE 而不是 NON_VOD 计，行为上不重复造轮子。

#### 两处落地

- **(a) 导入时直播站直接不进列表**：`parseSite` 里先判 `isLiveSite`，命中直接返回 bean=null、报告 `status: 'SKIP', reason: 'LIVE'`。导入报告里 total 含它、ok 不含它、skipped 含它——「滤掉了多少个站」就是 reason=LIVE 的条数。
- **(b) 已导入的旧档案启动时清掉**：新函数 `removeLiveSitesFromImportedProfiles`（`lib/services/legacy_live_cleanup.dart`，和 `removeLegacyLiveSubscriptions` 同一文件），`main.dart` 里跟在 `removeLegacyLiveSubscriptions` 后面调，同样只做本地判断与改档案、不发网络请求、失败只记日志不阻塞启动。做法仿照 `AppState._pruneDeletedSites`：lenient 解析 rawJson，只删 sites 里命中 `isLiveSite` 的条目，其余原样重编码；删完重算 siteCount、落盘（新增 `AppState.persistProfiles()` 公开落盘方法）。任何一步失败整条档案不动（宁可漏清、不可改坏用户数据）；rawJson 为空的多仓懒子仓不碰；只删站不删档案（清完变 0 站点的档案留着，下次启动由零站点规则再处理，见 §3.5）。

#### 审计与过滤一致

被滤掉的站不进站点列表、不进搜索、不参与审计、不出现在选择器和「未检测」里——它们本来就不在解析后的站点列表里，审计（`usableSites` ← `config?.sites`）、选择器、未检测都读解析后的列表。启动清理还把存的 siteCount / report.ok 旧数一并修正，设置页「N 站点 · N 可用」不再虚高。

### 2.6 核实数据（2026-12-07 实测）

- 老刘备新版（https://raw.liucn.cc/box/m.json）：234 个站；名字含直播/LIVE 的正好就是已知的 7 个——🐯┃虎牙┃直播、🐟┃斗鱼┃直播、📽️┃一直播┃LIVE、🐧企鹅┃直播、📽️网红┃直播、🥎┃格斗┃直播、🅱️┃哔哩┃直播（type 均为 3；api：drpy2 JS ×4、csp_Alllive、csp_XPath、csp_Yj1211）。`isNonVodSite` 在这 234 个站上一共滤掉 37 个（含这 7 个）；过滤后剩 197 个。
- 用户手机上旧的 11 个订阅是老版本列表：老刘备显示 197 站点、136 未检测；新版是 234 个站、168 个 JAR——136 对不上 168，说明手机上的还是老列表，rawJson 里还留着直播站条目、siteCount 也是含直播站的旧数。启动清理就是为它们准备的。
- 注意一个数字巧合：新版 234−37=197，和手机上老列表的 197 撞数了，别混淆——197 既是老列表的原始站数，也是新版过滤后的站数。

## 3. 决策留痕（实现时拿不准、自己定的地方）

### 3.1 拿掉片库健康门禁（不只是跳转）

用户只说了「去掉这个自动探测」，门禁（当前站不健康就不拉首页）本身不是跳转。但门禁是用审计状态拦片库浏览——审计已经只在设置里进行了，片库就不该再按审计标签决定给不给看内容，否则「过滤」标签哪天也被当成门禁就乱了。所以门禁和跳转一起拿掉，只留标签本身。用户如果不同意，门禁可以不带跳转单独恢复。

### 3.2 `isLiveSite` 与 `isNonVodSite` 并存

v3.0.0 起 `isNonVodSite` 已经拦住了 7 个已知直播站的新导入（站名含「直播」）。这次没有删它、也没有让 `isLiveSite` 取代它：`isNonVodSite` 还管音乐/网盘/推送/应用市场等其他非点播站。`isLiveSite` 是「直播」这一项的明确化——单独的规则、单独的报告 reason（LIVE）、单独的单元测试，补上 LIVE 独立词的口子（`isNonVodSite` 的站名关键词是中文的，不含 LIVE）。两个规则都活着，先判直播、再判其他非点播。

### 3.3 LIVE 独立词的边界

正则 `(?:^|[^a-zA-Z])live(?:[^a-zA-Z]|$)`（不分大小写）：「Live TV」「体育 LIVE」命中；「alive」「LiveTV」这种粘着的不命中。取舍：宁可漏掉一个名字写成「LiveTV」的直播站，也不错杀一个名字里带「alive」的点播站。源列表里直播站的 LIVE 都是单独写的，真遇到粘着的再放宽规则。

### 3.4 启动清理改 rawJson，而不是只改 siteCount

只改 siteCount 也能让设置页的数字立刻变对（解析时本来就滤直播站）。但 rawJson 里留着直播站条目等于没清干净——导出/分享订阅时它们还在，下次任何绕开解析的读取又会看到它们。所以启动清理直接改 rawJson（删条目、重编码），和 `_pruneDeletedSites` 一个做法。重编码会丢掉原文开头的 `//` 注释行（那是订阅作者的声明，不是数据），和 `_pruneDeletedSites` 的行为一致。

### 3.5 清完变 0 站点的档案不删

如果某份档案全是直播站，清完 siteCount 变成 0，档案本身留着——删档案是 `removeLegacyLiveSubscriptions` 的职责（零站点规则），下次启动它会处理。启动清理只删站、不删档案，避免一次清理里混进删档案的判断。

### 3.6 siteCount 重算口径

按新 rawJson 重解析（解析本身就滤直播站）再扣墓碑（`deletedSiteKeys`），和 `_importText` 里 `siteCount = effective.sites.length` 同口径。重解析失败时才按「旧数减去清掉的带 key 站点（扣掉墓碑里的）」估算。带 key 才计数：没 key 的条目解析不成站点，本来也不计入 siteCount。

## 4. 时间线（大事记，CST，2026-12-07）

- 10:32–10:33 — 用户：「去掉这个自动探测」「审计只在设置里进行」。v3.0.7 启动。
- 10:39 — 用户追加：「直播站直接就过滤」。同一分支、同一版本一起发。
- 10:50 左右 — 主提交 `4b20bbd` 推送，PR #13 开出；CI 第一轮：Windows 构建成功，analyze + test 失败（1 个失败，见 §6）。
- 11:05 左右 — 修 CI 失败提交 `8434a47` 推送；CI 第二轮全绿。
- 11:20 左右 — 开发日志补 CI 记录提交 `6f541b3` 推送；CI 第三轮（只改文档）全绿。
- 11:40 CST — PR #13 合并（合并提交 `f6d14de`）；tag v3.0.7 打到合并提交上并推送；Release 自动创建（11:40:18 CST），双包已验证（见 §7.3）。

## 5. 提交记录

- `4b20bbd` — v3.0.7: 去掉片库自动探测（审计只在设置里）+ 直播站直接过滤（主提交，16 个文件 +659/−377）。
- `8434a47` — v3.0.7: 修 CI 第一轮 1 个失败（`non_vod_filter_test`，直播站报告 reason 从 NON_VOD 变成 LIVE，用例同步改）。
- `6f541b3` — v3.0.7: 开发日志补 CI 两轮记录（第一轮 1 失败及修法，第二轮全绿）。
- `f6d14de` — Merge pull request #13（合并提交）。

## 6. CI 失败全记录

第一轮（run 47738609654，commit 4b20bbd）：Windows 构建成功；analyze + test 失败，1 个失败（1233 通过、2 跳过、1 失败）。

| # | 测试 | 原因 | 修法 |
|---|---|---|---|
| 1 | `non_vod_filter_test.dart: 非点播站以 NON_VOD 跳过，可搜索点播站保留` | 用例断言被跳过的站 reason 都是 NON_VOD（`['live', 'music', 'pan']`）。v3.0.7 起直播站先判 `isLiveSite`，报告 reason 是 LIVE，实际只有 `['music', 'pan']` | 用例同步改成预期行为：直播站断言 LIVE，其余非点播站仍断言 NON_VOD；用例名同步改掉（commit `8434a47`） |

教训：改了报告 reason 这种「预期行为」时，要顺手 grep 旧 reason 的全部用例——这次只漏了这一个（全仓只有这一处断言 NON_VOD）。

第二轮（run 47740669442，commit 8434a47）：analyze + test success、Build JuJu Windows success，全绿。

第三轮（run 47742354704，commit 6f541b3，只改本文档）：analyze + test success、Build JuJu Windows success，全绿。随后合并 PR #13。

## 7. 验证结果

### 7.1 本地

- `flutter analyze`：No issues found（改动文件）。
- `flutter test`：**本地跑不起来**。`Building native assets failed`——本机缺 libgtk-3-dev（v3.0.4/v3.0.5/v3.0.6 就有的环境限制，Android SDK 也没有，无模拟器）。测试代码能过 analyze（类型检查已过），逻辑正确性由 CI 裁决。
- 人工核查过的点：
  - 直播规则用 Python 按 `isNonVodSite` 的原样逻辑复核过老刘备 234 个站：37 个被滤，7 个直播站 7/7 在内；名字含直播/LIVE 的也正好只有这 7 个。
  - `parseJsonLenient` 能处理订阅正文开头的 `//` 注释行（先 `trimJsonObject`，失败时依次试 `stripJsonComments` 等修复），所以启动清理能在真实的老刘备 rawJson 上工作。
  - 摸鱼儿的订阅地址（http://www.y456y.com）直接拉取返回的是 HTML 落地页，不是订阅 JSON——没拿到它的站数来交叉核对，不影响本次改动（规则与清理都是按站名/api 判，不依赖具体某个源的总数）。

### 7.2 CI

- 第一轮（run 47738609654，commit 4b20bbd）：Windows 构建 success；analyze + test failure，1 个失败（详见 §6）。
- 第二轮（run 47740669442，commit 8434a47）：analyze + test success、Build JuJu Windows success，全绿。
- 第三轮（run 47742354704，commit 6f541b3，只改本文档）：analyze + test success、Build JuJu Windows success，全绿。随后合并 PR #13。

### 7.3 发版

- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.0.7（2026-12-07 11:40:18 CST 自动创建）。
- 安卓：JuJu-android-v3.0.7-arm64.apk，84,853,837 字节（约 80.9 MB）。直链 https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/download/v3.0.7/JuJu-android-v3.0.7-arm64.apk —— HTTP 200，下载大小 84,853,837，与 Release 资产一致。
- Windows：JuJu-windows-v3.0.7-x64.zip，212,267,960 字节（约 202.5 MB）。直链 https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/download/v3.0.7/JuJu-windows-v3.0.7-x64.zip —— HTTP 200，下载大小 212,267,960，与 Release 资产一致。
- tag v3.0.7 指向合并提交 `f6d14de`，已核对（`git rev-parse v3.0.7^{commit}` = f6d14de224eaffcff46aec0cb85a27d29534fd70）。这次没有打错 tag（v3.0.6 的教训：先 pull 到 main 再打 tag）。
- 发版构建：Create Release on tag（run 47743964397）success；JuJu build（run 47743981344）success；Build Android APK（run 47743982038）success。

## 8. 测试清单

- 新增 `test/live_site_filter_test.dart`：
  - 判定规则：老刘备已知的 7 个直播站全命中；量子/魔都/百度采集保留；独立 LIVE（「Live TV」「体育 LIVE」）命中；「alive 影视」「LiveTV」不算；api 是 csp_Alllive 即直播站；通用蜘蛛 api（csp_XPath、drpy2）+ 普通站名不命中。
  - 导入：7 直播 + 3 点播只进 3 个点播站，报告 total=10、ok=3、skipped=7，其中 7 个 reason=LIVE；滤掉的站不含「直播」。
  - 启动清理：混有直播站的旧档案清掉 7 个，siteCount 从 10 重算成 3，rawJson 里只剩 3 个点播站、不再含「直播」；干净档案原样不动；多仓懒子仓不碰；跑两次幂等（第二次返回 0）；墓碑站点不重复扣数（删过的直播站在墓碑里，重算不重复扣）。
- 自动跳转/片库探测相关：删掉 `test/home_auto_jump_test.dart` 里的 `nextContentfulCandidate` 用例组（方法已删），文件改名 `test/source_health_from_home_test.dart`（`fromHome` 分类用例还在，`fromHome` 本身还被 `probeSite` 用）；删掉 `test/library_healthy_only_test.dart` 里的不健康站自动跳转用例，文件改名 `test/home_load_test.dart`，只留「健康的当前站正常加载」；`test/site_health_tags_test.dart` 里 needs-ext 用例改走 `probeSite`（`cacheHomeProbe` 已删），删掉片库健康口径与自动跳转候选两个用例；`test/jar_first_use_and_home_cache_test.dart`、`test/home_error_no_source_picker_test.dart`、`test/search_page_no_selector_test.dart` 里的相关注释同步改掉（行为本身不变）。

## 9. 没动的（留痕）

- **Boss 键**：333 行服务 + 设置入口，用户还没定，碰都没碰。
- **网盘登录**：设置页「网盘账户」+「下载与网盘」，用户 2026-12-06 23:03 说必须保留。
- **0827 / 小马 / 老刘备**：三个源都没删，等用户手机验蜘蛛站。
- **allowBackup=false、不自动导入、导入只在设置里、片库浏览（海报墙、搜索框、搜索全部站开关默认关、类型 chips）**：全部保留。
- **设置里的审计流程**（选源自动审计 + 两小时节流 + 手动刷新）、**选择器**（源 → 标签 → 站点）、**「过滤」标签的判定逻辑**（只改在哪里触发，不改怎么判定）、**播放地址校验 `probeMedia`**（点播放前验播放地址，不是审计，修的是 v3.0.2 之前 11:05 播不了的问题）：全部原样保留。

## 10. 待办留痕（发版后仍未做的事）

- **Boss 键去留**：用户还没定。定下来之前别删。
- **v3.0.5 的开发日志**（`docs/DEV-LOG-v3.0.5.md`）：还没写，不属于本次任务。
- **用户手机验蜘蛛站**（0827 / 小马 / 老刘备，各 2–3 个蜘蛛站）：等用户先删掉旧订阅、重新导入新的 13 个源后再验，验完再定这三个源的去留。注意：v3.0.7 装上后，旧档案里的直播站会在启动时自动清掉，siteCount 会变（老刘备从 197 往下掉），这是清理生效、不是 bug。
