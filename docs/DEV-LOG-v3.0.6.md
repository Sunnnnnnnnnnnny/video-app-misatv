# 聚剧 v3.0.6 开发日志与问题处理留痕

> 版本：3.0.6+26 · 分支 `fix/v3.0.6-selector` · 2026-12-07
> 唯一事实来源：交互稿 `~/workspace/juju-ui-mockup-v3.0.6-selector.html`
> （用户 2026-12-07 08:33 批准：「圆小一点，然后就可以开始做了」）

## 1. 总览

两件事，都是用户 2026-12-07 08:13 对 v3.0.5 交付的回复里定的：

1. **内容过滤变成标签**：不再是单独的设置项，改成审计时打的「过滤」标签。只做标记，不拦截内容。
2. **选择器改版**：设置页手风琴从「源 → 站点」两级改成「源 → 标签 → 站点」三级；站点是叶子，点一下就是选中，行尾固定 16px 选择圆。

背景：v3.0.5 把内容过滤的设置入口删死后留了两个待定项——内容过滤（逻辑活着、入口死了，用户配不了）和 Boss 键。用户对内容过滤的决定就是这次的第 1 项；Boss 键用户还没定，**这次碰都没碰**。

工作量：14 个文件，+697 / −1757 行（净删约 1060 行，大头是管理列表整体退掉）。

## 2. 改动清单

### 2.1 内容过滤 → 「过滤」标签

| 位置 | 改动 |
|---|---|
| `lib/services/content_filter.dart` | 新增不看开关的判定：`containsKeyword`、`containsKeywordAny`、`hasFilteredHomeContent({site, items, classes})`（站点本身、首页条目的名字/备注/类型/地区/标签/来源、分类名；类型「伦理」按「伦理片」的词干命中）。原来的 `matches` / `matchesAny` / `_matchesGenreStem` 改成包一层开关判定后委托给不看开关的版本，隐藏内容的代码行为不变。 |
| `lib/state/app_state.dart` | `probeSite` 把 `filteredContent` 传进 `SourceHealth.fromHome`；`siteHealthTags` 在 `latest.filteredContent` 为真时加 `filtered`；删掉已死的 `setContentFilter`（零调用）。 |
| `lib/models/source_health.dart` | `SiteHealthTag` 加 `filtered('过滤')`（第四个标签）；`SourceHealth` 加 `filteredContent` 字段（默认 false，`withElapsed` 保留，`fromHome` 各分支透传，`failure` 默认 false）；新增纯函数 `groupSitesByHealthTag(sites, tagsOf)`：只返回非空分组，顺序固定 健康、异常、冷却中、过滤，最后是未检测组（`tag: null`）。 |
| `lib/ui/pages/home_page.dart` | `_maybeAutoJump` 里的 `cacheHomeProbe(SourceHealth.fromHome(...))` 也传 `filteredContent`，片库路径的探测缓存和 `probeSite` 同一条规则。 |
| `lib/ui/pages/settings_page.dart` | 删掉「R18 过滤密码 + 老板键」的过期注释（只剩老板键）；删掉已无引用的 `name_input_dialog.dart` 导入。 |

标签规则（这次定的）：「过滤」是独立维度，和「冷却中」一样可与健康或异常同时挂；健康/异常仍互斥；一个站最多同时挂三个（异常 + 冷却中 + 过滤）。JAR 站不参与审计，没有任何标签（v3.0.5 的规则不变）。

### 2.2 选择器改版（只在设置 → 「订阅与站点」手风琴里）

新组件 `_TagGroupedSiteSelector`（`lib/ui/pages/settings/source_widgets.dart`，替换掉原来的 `_SiteList`）：

- **结构**：源 → 标签 → 站点；站点是叶子，点一下就是选中，没有下一级。
- **标签行是动态的**：有几个标签就有几行，只显示有站点的标签（比如王二小只有健康和异常，就两行）。顺序固定：健康、异常、冷却中、过滤，最后是未检测组。
- **两行样式分开**：标签行是整行带颜色的色块（标签色底 + 粗体彩字 + 右边「N 个站点」+ 旋转箭头）；站点行是普通文字行（站点名 + 小标签 pills + 右边选择圆）。
- **选中**：站点行最右边固定留一个 16px 圆（交互稿定稿尺寸；用户 08:29 要求固定圆、08:33 要求「圆小一点」22px → 16px）。没选中是空心圆（2px 边框），选中是实心圆（强调色填充）。圆的位置和大小固定不变，选中时标签 pills 不挪动（以前的 ✓ 出现/消失会把 pills 顶走）。
- **默认展开**：含当前站点的标签组；当前站点不在任何组里时默认展开健康组、没有健康组时展开第一组；标签组消失（检测结果变了）时自动改开第一组；当前站点变了才自动滚动定位，检测刷新时不乱跳。
- **不可用站点**：名字与圆是灰的，点它只给提示不选中（和 v3.0.5 的管理列表一致）：JAR 站给「JAR / DEX 源需要 JVM 运行时」提示，其他不可用站给不支持原因。真机上 JVM 预热好后蜘蛛站就可用、可选。
- **接线**：`subscription_section.dart` 的 `siteListBuilder` 改传 `_TagGroupedSiteSelector`；`SourceSiteAccordion` 的两处 `_SiteList` 注释同步改掉。

### 2.3 管理列表整体退掉（判断调用，见 §3.1）

`source_widgets.dart` 里删掉 `_SiteList`（3–468 行）、`_SiteEditDialog`（470–813 行）、`_SiteRow` + `_HealthTagChip` + `_KindBadge`（990–1288 行），约 900 行；`AppState` 里删掉随之无调用方的方法：`updateSite`、`setSiteSearchable`、`moveSitesToProfile`、`removeSite`、`removeSites`、`_removeSitesByTombstone`、`_editRawSites`、`_writeOrRemove`（删之前逐个 grep 确认零调用；`addLocalSites` / `addSitesToProfile` / `_purgeUnusedJars` 还在用，保留）。

顺手清理：`_RowIconButton` 删掉没人传的 `color` 参数（analyze 警告）。

## 3. 决策留痕（实现时拿不准、自己定的地方）

### 3.1 管理列表随选择器一起退掉

交互稿是唯一事实来源，稿子里没有管理入口；用户立下的原则是「拿不准就删」（简洁为主、小而美）；代码都在 git 历史里，真要恢复能找回来。影响：多选移动/删除、删除失败源、行诊断、搜索开关、编辑、删除、needs-ext 行操作都没了。needs-ext 的「刷新订阅」还在（它在源行的刷新按钮上）；「删除站点」随列表一起没了——需要删站时可从订阅刷新/重新导入走。

### 3.2 「未检测」组（稿子里没有，是补的）

JAR 站不参与检测、没有任何标签；没有这一组，它们在新选择器里就选不到了。用户还欠着 0827/小马/老刘备 的蜘蛛站手机验证，这些站大半是 JAR 蜘蛛——不能让它们在新选择器里消失。组名中性灰，只在非空时显示，排最后。稿子自己的规则是「有几个标签就有几行」，未检测是第 5 种「没标签」的状态，不是第 5 个标签。

### 3.3 「过滤」是独立维度，最多挂三个

和「冷却中」一样的叠加维度，可与健康或异常同时挂；健康/异常仍互斥。没有人为设「最多两个」的上限（v3.0.4 任务 21 的「最多两个」是三标签时代的数），现在最多是三个（异常 + 冷却中 + 过滤）。

### 3.4 审计打「过滤」不看开关

开关默认关着；审计要的是「内容本身是否命中关键词」，不是「开关开没开」。所以判定函数是不看开关的版本，开关只管隐藏内容的代码路径。标签只做标记，不拦截内容。

### 3.5 不可用站点点按只给提示，不选中

和 v3.0.5 的管理列表一致（可用站可点选；JAR 站在 JVM 预热好之前只给 JVM 提示；其他不可用站原来根本不可点，这次给个原因提示）。`setActiveSite` 本身不拦可用性，拦的是选择器这一层——真机上 JVM 预热好后蜘蛛站就可用、可选，不影响用户手机验蜘蛛站。

## 4. 时间线（大事记，CST，2026-12-07）

| 时间 | 事件 |
|---|---|
| 08:13 | 用户回复 v3.0.5 交付：内容过滤改成标签；选择器 2 级 → 4 级；问 Boss 键是什么。 |
| 08:13 | Boss 键解释给用户（Windows 全局热键，暂停+藏窗口到托盘，再按恢复；手机上没用）。 |
| 08:18 | 用户纠正 4 级结构：源 → 四个标签 → 标签下的站点 → 点站点展开它的标签列表。交互稿按此重写。 |
| 08:23 | 用户批准逻辑，两个细化：标签行动态（有几个标签就有几行）；标签行与站点行样式分开（标签行是色块，站点行是普通文字行）。 |
| 08:25 | 用户纠正：站点是叶子，没有下一级；站点下的标签列表去掉。结构定为源 → 标签 → 站点。 |
| 08:29 | 用户细化：选中不许挪动标签（站点行右边固定留圆）；标签改名「含过滤内容」→「过滤」。 |
| 08:33 | 用户批准：「圆小一点，然后就可以开始做了」。圆 22px → 16px。v3.0.6 实现开始。 |
| 08:34–08:45 | 实现前核查：main 在 3e8ffab（v3.0.5），`setContentFilter` 零调用，自动检测机制与选择器接线确认。 |
| 08:34–08:58 | 模型层 + 审计打标签 + 死入口删除；新选择器拼进 `source_widgets.dart`；接线改完；`dart format` + `flutter analyze` 全绿（修掉 2 个删除残留的警告）；测试写完（新文件 + 4 个旧文件同步）；CHANGELOG + 本日志。本地 `flutter test` 跑不起来（见 §7）。 |
| 08:58 | 提交 e6e66d9、推分支、开 PR #12。 |
| 08:58–09:17 | CI 第一轮（run 47725936246）：Windows 构建成功；analyze + test 失败，4 个失败（见 §6）。修掉：`kAppVersion` 漏升 3.0.5 → 3.0.6；选择器两个测试写法问题。提交 e58dc6e 推上去。 |
| 09:25–09:37 | CI 第二轮全绿（analyze + test success、Windows 构建 success）。 |
| 09:44–09:54 | 开发日志补 CI 记录（提交 48e8b03，只改文档），第三轮 CI 全绿。 |
| 10:02 | 合并 PR #12（c1e7b12）。 |
| 10:02–10:03 | 打 tag v3.0.6 时出过一次岔子：本地 main 还停在 3e8ffab 没 pull，tag 打到了 v3.0.5 的提交上；发现后立即删了远端 tag（Release 还没建出来），pull 到 c1e7b12 后重新打 tag 推送。教训：打 tag 前先确认本地 main 已是最新。 |
| 10:03 | Release v3.0.6 自动创建（release-tag.yml）；随后 Windows + Android 构建跑完并挂上两个包，10:19 直链验证通过（见 §7.3）。 |

## 5. 提交记录

- `e6e66d9` — v3.0.6: 内容过滤变「过滤」标签 + 选择器改成源→标签→站点三级（主提交，14 个文件 +697/−1757）。
- `e58dc6e` — v3.0.6: 修 CI 第一轮 4 个失败（`kAppVersion` 漏升；选择器测试两处写法问题）。
- `48e8b03` — v3.0.6: 开发日志补 CI 两轮记录（第一轮 4 失败及修法，第二轮全绿）。
- `c1e7b12` — Merge pull request #12（合并提交）。

## 6. CI 失败全记录

第一轮（run 47725936246，commit e6e66d9）：Windows 构建成功；analyze + test 失败，4 个失败（workflow 重试 3 次，同一批失败重复出现 3 次）。

| # | 测试 | 原因 | 修法 |
|---|---|---|---|
| 1 | `app_version_test.dart: 应用版本号与 pubspec 保持一致` | `kAppVersion` 还是 `3.0.5`，pubspec 已升 3.0.6 | `lib/core/app_version.dart` 3.0.5 → 3.0.6 |
| 2 | `update_service_test.dart: 应用版本号与 pubspec 一致` | 同上（同一根因） | 同上 |
| 3 | `tag_grouped_site_selector_test.dart: 标签分组行：动态行数 + 顺序 + 个数` | 分组行顺序用屏幕 y 坐标比：`健康` 483.0 不小于 `异常` 389.0。`Scrollable.ensureVisible`（自动定位当前站点行）会滚外层列表，坐标不稳定——生产代码的顺序没错（Column 按 `_groups` 顺序渲染，纯函数测试已过），是断言方法不对 | 改按树里 15px 粗体标签的出现顺序断言（站点名是 bodyMedium、pill 是 10px，只有分组行标签是 15px 粗体） |
| 4 | `tag_grouped_site_selector_test.dart: 默认展开含当前站点的组；组消失后自动改开第一组` | 测试里 pump 两次：第二次点「订阅与站点」会把分组又收起来，`expandSource` 找不到「源A」 | 改成先切站再建界面（一次 pump） |

教训：升版要一起升 `kAppVersion`（pubspec + 常量两处）；widget 测试里别用全局 y 坐标比顺序——自动定位会滚外层列表。

第二轮（commit e58dc6e）：analyze + test success、Build JuJu Windows success，全绿，合并。

## 7. 验证结果

### 7.1 本地

- `dart format`：改动文件已格式化。
- `flutter analyze`：No issues found（修掉 2 个删除残留的警告：`_RowIconButton` 没人传的 `color` 参数、`settings_page.dart` 已无引用的 `name_input_dialog.dart` 导入）。
- `flutter test`：**本地跑不起来**。`Building native assets failed`——本机缺 libgtk-3-dev（v3.0.4/v3.0.5 就有的环境限制，Android SDK 也没有，无模拟器）。测试代码能过 analyze（类型检查已过），逻辑正确性由 CI 裁决。
- 人工核查过的点：
  - 删 `AppState` 方法前逐个 grep 确认零调用；删 `_editRawSites` 时脚本误删截断过一次（多行签名的 `}) async {` 被误判为方法尾），`git diff` 发现后修掉，复查无残留。
  - `setActiveSite` 不拦可用性、拦的是选择器层；JAR 站在真机上 JVM 预热（`warmUpJarSitesOnDemand`，启动 30 秒后 + 按需）好后就可用、可选。
  - 「三个标签同时挂」的测试写法注意点：空首页探测算成功，会清熔断记录，所以要两次 `markSiteFailed` 才进冷却（一次不够）。

### 7.2 CI

- 第一轮（run 47725936246，commit e6e66d9）：Windows 构建 success；analyze + test failure，4 个失败（详见 §6）。
- 第二轮（commit e58dc6e）：analyze + test success、Build JuJu Windows success，全绿。
- 第三轮（commit 48e8b03，只改文档）：analyze + test success、Build JuJu Windows success，全绿。随后合并 PR #12。

### 7.3 发版

- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.0.6（2026-12-07 10:03 CST 自动创建）。
- 安卓：JuJu-android-v3.0.6-arm64.apk，84,853,593 字节（约 80.9 MB）。直链 https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/download/v3.0.6/JuJu-android-v3.0.6-arm64.apk —— HTTP 200，Content-Length 84,853,593，与 Release 资产一致。
- Windows：JuJu-windows-v3.0.6-x64.zip，212,267,679 字节（约 202.5 MB）。直链 https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/download/v3.0.6/JuJu-windows-v3.0.6-x64.zip —— HTTP 200，Content-Length 212,267,679，与 Release 资产一致。
- 打 tag 时的岔子：第一次 tag 打到了旧的本地 main（3e8ffab，v3.0.5 的提交）上；发现后立即删了远端 tag（Release 还没建出来），pull 到合并提交 c1e7b12 后重新打 tag 推送。最终 tag v3.0.6 指向 c1e7b12，已核对。

## 8. 测试清单

- 新增 `test/tag_grouped_site_selector_test.dart`：`groupSitesByHealthTag` 纯函数（顺序、动态行数、多分组归属、未检测组排最后、空列表）；widget（标签分组行顺序与个数、点标签行展开/收起、点站点选中并弹提示、每个站点行都有固定圆且选中时 pill 不挪位、JAR 站在未检测组且点它只给 JVM 提示不选中、默认展开含当前站点的组）。
- `test/content_filter_test.dart`：审计判定不看开关（默认关闭时也能命中关键词）、站点/条目/分类三路命中（类型「伦理」按词干命中）。
- `test/site_health_tags_test.dart`：标签枚举改成四个；新增健康+过滤、异常+过滤、三标签同时挂（异常+冷却中+过滤）、干净内容不挂过滤。
- `test/auto_check_on_source_select_test.dart`：自动检测顺带打「过滤」标签（R18 首页 → 健康+过滤，干净站 → 只有健康）。
- `test/settings_source_site_sections_test.dart`：自动滚动用例同步新选择器（站点行不再用底色高亮，高亮只剩源行一处）；其余用例（联级选择、重命名、删除、刷新、无「源审计」字样）不动。
- 删掉 `test/settings_site_list_test.dart`（测的是已删的管理列表）。
- `test/source_site_accordion_test.dart`：只改了头注释（提到 `_SiteList` 与三标签的地方），用例不动。

## 9. 没动的（留痕）

- **Boss 键**：333 行服务 + 设置入口，用户还没定，碰都没碰。
- **网盘登录**：设置页「网盘账户」+「下载与网盘」，用户 2026-12-06 23:03 说必须保留。
- **0827 / 小马 / 老刘备**：三个源都没删，等用户手机验蜘蛛站。
- **allowBackup=false、不自动导入、导入只在设置里、片库浏览、Apple 视觉风格、无 emoji 图标、热区 ≥44px**：全部保留。

## 10. 待办留痕（发版后仍未做的事）

- **Boss 键去留**：用户还没定。定下来之前别删。
- **v3.0.5 的开发日志**（`docs/DEV-LOG-v3.0.5.md`）：还没写，不属于本次任务。
- **用户手机验蜘蛛站**（0827 / 小马 / 老刘备，各 2–3 个蜘蛛站）：等用户先删掉旧订阅、重新导入新的 13 个源后再验，验完再定这三个源的去留。
- **MV008 v4**（两段拼接版，已抽帧验过）：还没发给用户，等选择器讨论的自然间隙再发；音频仍需用户自己验。
