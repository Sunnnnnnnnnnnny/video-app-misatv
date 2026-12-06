# 更新日志

## [3.0.5] — 2026-12-06

删掉「源审计」模块，改成选源后后台自动检测并打标签；源和站点用一个联级手风琴选择（设置页与搜索页共用）。

- **删掉「源审计」模块，点源审计闪退的根因随自动检测一起修掉（用户 2026-12-06 22:10 反馈「点源审计之后就会闪退」）**：审计分区（开始审计 / 复制报告 / 导出 / 只看异常 / 过滤 chips、导入诊断、源健康块）整个删掉（`lib/ui/pages/settings/audit_section.dart` 删除），手动审计入口不再存在。根因在审计的探站路径上：`auditSources` 并发 4 个 `probeSite` 探当前订阅全部可用站，JAR 蜘蛛站跑在进程内 ART 里（DexClassLoader 直接加载 DEX + System.load 壳内 .so），加固壳原生崩溃（SIGSEGV）会直接杀掉整个应用进程，Dart try/catch 拦不住；批量检测把订阅里几十个没浏览过的 JAR 站都跑一遍，撞上坏壳的概率远高于平时只看当前站。Dart 侧的审计分区代码本身没有空指针 / 并发修改 / setState after dispose 的问题，`auditSources` 在 v3.0.3→v3.0.4 之间也没动过——这是旧隐患第一次被用户撞上，不是 v3.0.4 的回归。
- **选源后后台自动检测并打标签，用户不感知检测这一步（用户 2026-12-06 22:18 重新设计）**：设置 → 点「导入默认」只导入 13 个源（只导入订阅列表，不探站）；选中某个源 → 导入该源下的站点，同时后台自动检测该源的全部站点，检测完每个站点后面带上标签（健康 / 异常 / 冷却中，三标签不变）。用户只看到选中源之后加载、加载完成后站点上自然带标签：没有「审计」字样、没有检测进度 UI，加载状态仍有（转圈 / 加载中）。不自动导入保持不变——首次启动不自动导入，只在设置里点「导入默认」才导入源。自动检测跳过 JAR 站（不探、不记结果、没探过的不挂标签；浏览该站时仍会正常探测），串行探也防不住单个坏壳，所以只能不探；CMS / JS / PY / Kazumi 站照常探测。每个源每会话最多自动检测一次（订阅刷新后清掉标记，下次选源再检测）；检测进行中又选了别的源时，记下最新的待检测站点快照，当前这轮跑完再跑它（单飞，不叠加并发）。结果逐条写共享健康度（最新探测表 + 熔断器），站点行上的标签随 `probeSite` 的通知陆续出现。
- **源和站点用一个联级手风琴选择，设置页与搜索页共用（用户 2026-12-06 22:19「源和站点还有风琴要是的联级选择」）**：新版 `SourceSiteAccordion`（`lib/ui/widgets/source_site_accordion.dart`）：源行展开后下面就是它的站点。设置页的「源」和「站点」两个独立分组（v3.0.4 任务 15）合回一个「订阅与站点」分组（新文件 `lib/ui/pages/settings/subscription_section.dart`，旧的 `source_section.dart` / `site_section.dart` 删除），分组里是同一个手风琴（不带顶部选择行，站点列表用管理列表 `_SiteList`，源行行尾保留刷新 / 重命名 / 删除，多仓行尾保留刷新 / 删除，本地操作按钮仍在列表上方）；搜索页的选择器也用它（顶部一行当前选择，站点行是简洁的选择行：名字 + 标签 + 对勾，展开后自动滚到已选站点），取代任务 16 的「搜索页只切站点」。切站不再单站探站（任务 16 的 `probeSiteAfterUserSwitch` 已删，设置页与搜索页的切站入口都不再调它）；片库健康口径与自动跳转不变（不健康的当前站仍跳到下一个健康站）。
- **测试**：新增 `test/auto_check_on_source_select_test.dart`（选源触发自动检测、标签逐条出现、JAR 站不被探测、每会话只检测一次、订阅刷新后重新检测、检测中切源只跑最新快照）；`test/source_site_accordion_test.dart` 重写为联级选择（点源行展开站点、选源激活并自动检测打标签、点站点切换并收起、没有「审计」字样）；`test/settings_source_site_sections_test.dart` 重写为合并后的单个「订阅与站点」分组（源行展开出站点、本地操作按钮与源管理按钮仍在、无「源审计」字样）；删掉 `test/settings_audit_section_test.dart` 与 `test/switch_site_probe_test.dart`（测的是已删的行为），`test/site_health_tags_test.dart` 里切站探站的用例随之删掉。

## [3.0.4] — 2026-12-06

点视频不再自动横屏；横屏矮屏下空状态不再溢出；全 App 字体小一号；底栏三个图标视觉统一；二级站点菜单高亮选中项 + 自动定位；删「切换站点」按钮与「选择站点」页；云盘配置项不再闪退/裂图；「首次使用该 JAR」按真·首次显示、首页按站点缓存；本地操作按钮两列左对齐；设置页站点列表左对齐、去箭头、底色选中、多标签；收起的摘要去掉「点击展开管理」；「N / N 可用」收起不显示、展开后在内容顶部显示；源审计、导入诊断、源健康合成一个「源审计」分组；设置页「订阅与站点」拆成「源」和「站点」两个分组、片库只展示健康站；needs-ext 只判 JS 蜘蛛；健康多标签 + 片库健康口径（底层）；搜索页选择器只切当前源下健康站点、切站自动单站审计；needs-ext 展示给刷新订阅和删除站点。

- **点视频不再自动横屏（用户 2026-12-06 15:18 反馈）**：原来点视频进播放器就强制横屏 + 隐藏系统栏，还会按视频比例锁方向。改成进播放器保持手机当前方向，不锁方向也不强制沉浸；横屏视频横着播、竖屏视频竖着播，由画面比例决定；手机物理旋转仍可转（方向不锁 = 跟随传感器）。想横屏用播放器里的全屏按钮或方向按钮手动切（竖屏全屏 / 横屏全屏切换保留，退出时仍恢复方向与系统栏）。删掉已死的 `PlayerSettings.autoLandscape`（字段、默认值、序列化、copyWith、设置页「播放时自动横屏」开关）；旧存盘 JSON 里残留这个 key 时解析不崩（手动解析本来就忽略多余 key）。
- **横屏矮屏下空状态不再溢出（v3.0.3 遗留；CI 首轮失败后返修）**：`EmptyState` 本身解决，所有用法一起受益：可用高度不足 200px 时自动用紧凑样式（小图标 46、小 padding 12），再矮就内部滚动，保证任何高度都不溢出；高度够时观感不变。横屏手机（高约 390px）上搜索页、片库的无数据态不再报溢出。实现上不用 LayoutBuilder 测高度：EmptyState 常是 SliverFillRemaining 的直接子级，而它布局时会向子级查询内在高度，LayoutBuilder 在 debug 下会因此抛异常（LayoutBuilder does not support returning intrinsic dimensions），首轮 CI 29 个单测因此失败；改成布局后量一次本组件拿到的约束高度（constraints.maxHeight）。同一根因还修了 HomePage 的两个根部 LayoutBuilder（主分支与网盘配置分支）：HomePage 也是 SliverFillRemaining 的直接子级（search_page.dart:864），改用 MediaQuery 宽度（HomePage 始终占满视口宽度，等价）。
- **全 App 字体小一号（用户 2026-12-06 15:21 要求）**：每一档字号往下挪一档，相对层级不变（标题仍大于正文、正文仍大于说明文字）。字阶映射：主题 `headlineLarge 34→28、headlineMedium 28→24、headlineSmall 24→22、titleLarge 22→20、titleMedium 16→14、titleSmall 14→12、bodyLarge 16→14、bodyMedium 14→12、bodySmall 12→11、labelLarge 14→12、labelMedium 12→11、labelSmall 11→10`；Apple token `largeTitleSize 34→28、titleSize 17→16、bodySize 16→14、footnoteSize 13→12、captionSize 12→11`；全仓 66 处显式 `fontSize` 同步下调（34→28、26→24、24→22、22→20、20→18、19→18、18→16、16→14、14→12、13→12、12.5→11、12→11、11.5→10、11→10、10→9、9→8），另有详情页标题三档 22/26/34→20/24/28、播放器角标 13/12→12/11。只动字号：图标大小、间距、布局尺寸、颜色 token（次要文字 #8E8E93、强调蓝 #007AFF）一律不动。用户可调的默认值也跟降一档：弹幕字号默认 24→22（滑杆 12–40 不变）、播放器角标字号默认 14→12；已存的旧设置值不受影响（下次打开设置改回默认才会变）。
- **底栏三个图标视觉统一（用户 2026-12-06 15:26 截图反馈）**：原来三项混了两种风格——搜索两边都是实心的 `search_rounded`（没有描边态），追片是 `bookmark_rounded` 配 `bookmark_outline_rounded`，设置是 `settings_rounded` 配非 rounded 的 `settings_outlined`；实心比描边看着大、看着重，三个图标看起来大小不一。改成默认家族的实心（选中）/ 描边（未选中）成对图标：搜索 `search` / `search_outlined`、追片 `bookmark` / `bookmark_outlined`、设置 `settings` / `settings_outlined`。`_rounded` 变体走不通：SDK 里 search 与 settings 没有 `_outline_rounded` 变体（只有 `bookmark_outline_rounded`）。图标名义尺寸保持 24，文字和颜色不动；宽屏侧栏共用同一份 `_items`（18 号字），一并统一。
- **二级站点菜单：高亮选中项 + 展开当前源时自动定位到选中站点（用户 2026-12-06 15:31 反馈，搜索页选择器展开老刘备 197 个站）**：选中行加强调色 8% 透明度的圆角底色 + 行尾对勾，加粗与强调蓝文字保留，未选中行不变；展开当前源时列表自动把选中行滚到视口中央（用首行实测行高算偏移，各行等高，不写死数值；减弱动效开着时直接跳过去），不用手动翻很久。只滚当前源的选中站：选中站不在这份列表里（刚切到别的源，旧选中站不在新源里）或已在顶部时不滚，新列表从顶部看。设置页「订阅与站点」里的站点行是另一套实现（管理列表：首字母色块、类型徽章、体检/编辑/删除按钮），不是同一行样式，这次没动，只改了搜索页选择器。
- **删掉「切换站点」按钮和「选择站点」页，切换站点统一从顶部手风琴走（用户 2026-12-06 15:33 要求）**：删掉 `showSourcePicker` 与整个 `lib/ui/widgets/source_picker.dart`（479 行；同文件里无调用方的 `showProfilePicker` 选源弹层也随之一并删掉，`repo_picker.dart` 的订阅选择器不动）；加载失败空状态只留「重试」按钮，加载中横条去掉「切换站点」按钮（`_LoadingBanner` 的 `onPickSource` 参数随之删掉），「当前站点暂不支持」空状态去掉切换按钮、改成文字指引。提到切换站点的提示文案改成指向顶部选择器：加载超时文案、加载慢文案、JAR 首页空内容报错（`jar_spider_android.dart`）都改成「请从上方选择器切换站点」。
- **点「清除阿里Token / 清除夸克Cookie / 清除UC盘Cookie」不再闪退回桌面，海报不再裂图「参数错误」（用户 2026-12-06 15:33 反馈，同一根）**：这些条目不是影片，是云盘蜘蛛站（玩偶哥哥 csp_WoGG）首页里混着返回的配置操作项；旧防护只按站点判定，玩偶哥哥本身不是配置源，条目进了详情页，配置伪 id 被送进原生蜘蛛调 `detailContent`，加固壳 payload 让 JVM 原生崩溃（SIGSEGV，Dart try/catch 拦不住，所以不用 try/catch 修，必须不调）。条目级拦截：`_openDetail` 在 `isFolder` 判断之前先按共享规则 `isDriveConfigItem(item)`（名字/id 含「清除/登入/登录/授权/排序/Token/Cookie」且含网盘名「阿里/夸克/UC/百度/115/哔哩」，词表与配置面板 `_isClear` / `_targetProvider` 一致）判定，命中直接走 `showDriveConfigActionSheet`（用当前站点即可）；纵深防御：`SourceService.detail` 对同一规则的 id/name 直接返回 null，详情页走现有「详情为空」错误 UI（搜索结果 / 历史等其他路径进来的兜底）；海报：网格里这类条目不再用海报卡片，改成图标 + 名字的占位卡（不加载海报，图床 HTTP 200 错误图问题随之消失）。
- **「首次使用该 JAR……」不再每次都出现，首页切回站点不再先出横幅（用户 2026-12-06 15:33 反馈）**：原来这行字根本不是按「首次」显示的——`jarSource: site.isJarSpider` 是站点静态属性，加载超 6 秒（`_slowTimer`）就显示；且首页没有缓存，`_loadHome` 每次重拉还先 `_items.clear()`，冷进程每次都要重新加载蜘蛛（几十秒），用户网速又慢，所以每次都超 6 秒。文案按真·首次显示：新增 `JarSpiderService.isJarConverted(site)`（查落盘转换产物 `converted/<key>.v<rev>.jar` 是否存在且 >1KB，或本进程内已完成转换；key 与 `_rawJar` / `_prepare` 共用同一推导：声明 md5 或 jar URL 的 md5）与 `isJarConverting(site)`（本进程内有无在途转换任务），只在 JAR 正在下载/转换、或产物不存在时显示「首次使用该 JAR / 加固壳源会自动转换和解包，可能需要几分钟」，已转换过、只是加载慢时显示通用慢提示「网络较慢或站点无响应，请稍候，或从上方选择器切换站点」。转换状态在加载开始时查一次，慢提示出现（6 秒）时再查一次（6 秒里转换可能已经完成，此时再显示「首次」就是误报）；查询未完成前按通用慢提示，避免误报。首页内容缓存（stale-while-revalidate）：按站点 key（订阅 id | 站点 key | 内容过滤签名）在内存里保留上次的首页结果，切回已加载过的站点先渲染旧内容、后台刷新，刷新完成前不清空、不出加载横幅；刷新完成后按正常流程替换（失败仍显示失败态）。`warmUpSite` 已在启动链路里（切到 JAR 源时按需预热 + 首次搜索时预热，`_jarWarmupStarted` 防重），按任务要求不再重复调。已知遗留：加载超时（5 分钟）后的报错文案仍写「首次加载超时」，只在 5 分钟超时才出现，这次没动。
- **本地操作按钮两列左对齐、字体再小一点（用户 2026-12-06 15:41 反馈「列要左对齐」「字体也别这么大」）**：原来「订阅与站点」展开内容顶部的六个本地操作按钮（本地配置目录 / 本地 PY（可多选）/ 本地包 / 本地包 ZIP / 订阅历史 / 合并导出）放在 `Wrap` 里流式排布，每行第二个按钮从第一个按钮结束的位置开始，三行的第二列 x 起点各不相同。改成 `Table` 两列左对齐：第一列按最长文案定宽（`IntrinsicColumnWidth`），第二列每行从同一个 x 起点开始（`FlexColumnWidth`），单元格里的按钮贴左。行距收紧：行与行之间 2（原来 runSpacing 4），上下各留 4（原来各 8）；字体在任务 3 全局小一号的基础上这三行再小一档（12→11），图标 17→15，按钮 padding 收一收（横 6、竖 2，按钮 32px 高，点按区域仍有 32px）。只改这三行，下面的订阅手风琴不动。
- **设置页站点列表左对齐、去箭头、选中用行底色、多标签（用户 2026-12-06 15:46–15:47 反馈「站点列表优化一下，怎么连左对齐都没有，名字旁那个箭头 icon 有啥用啊去掉，选中状态用条目的背景色区分」）**：左对齐的根因是 `_SiteList` 外层 Column 没写 crossAxisAlignment（默认居中），列表头（提示文字 + 一键体检 / 多选）比内容窄时被居中，与左对齐的行不在一条线上；改成 `CrossAxisAlignment.start`，头部与行共用一个左边缘。删掉名字旁的箭头（`Icons.chevron_right_rounded`，整行本来就可点，箭头是多余装饰），不可用站的 block 图标保留（那是状态，不是箭头）；选中态改用行底色（强调色 8% 透明度，圆角 12，与 InkWell 圆角一致），删掉 `Icons.check_circle_rounded` 对勾图标。状态改用多标签 chips（任务 17 的标签制，取代原来单个健康点）：站点行第三行按 `AppState.siteHealthTags(site)` 挂标签（健康绿 / 异常红字配 Tooltip 原因 / 冷却中琥珀），没探过的站不挂标签；行尾的体检状态点删掉（`_HealthDot` 已删除，无其他调用方）。「删除失败源」改按共享健康度（`siteHealthTags` 含异常的站），不再依赖已删的体检弹窗返回值；一并把 `_checkSites` 改成只弹体检弹窗、结果写共享健康度（弹窗本身由任务 14 删掉），并给每行加直接诊断（`_diagnoseSite`：直接调 `probeSite`，结果用 snackbar 报 `状态 · 原因`，不弹对话框）。`probeSite` 末尾加 `notifyListeners()`，单站探测（行诊断、切站审计）的调用方也需要界面刷新（全量审计本来就逐条通知，多一次通知无害）。核查：displayName 在 name 为空时回退到 key，永远不为空；截图里“只有徽章 + key”是因为该站 name 本来就是空的，不是布局把名字挤掉了，徽章与文字列之间不留多余空隙。
- **收起的摘要去掉「点击展开管理」（用户 2026-12-06 15:47 截图红圈「缩小状态下我圈的地方去掉」）**：`_SubscriptionSiteSummary` 末尾的 `Text('点击展开管理')` 及其前面的 `SizedBox(width: 8)` 删掉，摘要只留「当前 订阅名 · 站点名」。展开态不受影响。（任务 15 拆分时这张摘要卡会随结构调整，届时两个新分组的摘要同样不带这句提示字。）
- **「N / N 可用」收起不显示，展开后在内容顶部显示（用户 2026-12-06 15:44 澄清，覆盖上一条「彻底删掉」的理解）**：删掉 `subscriptionConfigSection` 里 `_Section` 的 trailing（`'${app.usableSites.length} / ${sites.length} 可用'`），同一个数字（当前订阅的可用站点数 / 总站点数，labelSmall 样式）放进展开后的内容 Column 最上方，放在本地配置那三行操作按钮上面；展开时可见、收起时不出现。折叠时的摘要卡不动；其它分组的 trailing 一律不动。（任务 15 拆分时这个数放到新的站点分组展开内容顶部，源分组标题栏不带它。）
- **源审计、导入诊断、源健康合成一个「源审计」分组，一键体检删掉（用户 2026-12-06 15:55 要求）**：原来分开的三块合成一个 `_Section(title: '源审计')`（新文件 `lib/ui/pages/settings/audit_section.dart`，`AuditSection`），里面按顺序放：① 审计运行区（开始审计、复制报告、导出、标签筛选 chips、进度条、结果列表，结果行带多标签 chips）；② 导入诊断块（仅当有非 OK 项时显示，小标题带条数）；③ 源健康块（冷却列表 + 恢复 / 全部恢复，小标题带冷却数；没有冷却中的站时仍显示「当前没有冷却中的源」）。小标题用紧凑的分组内标题区分三块，不另套大卡片。独立的「导入诊断」「源健康」两个 `_Section` 删掉；站点列表头部的「一键体检」按钮和 `_HealthCheckDialog` 弹窗删掉——审计已覆盖它的活：同一条 probeSite 链（`auditSources` 并发 4 个 probeSite），结果写同一份共享健康度（最新探测表 + 熔断器），站点行上的标签直接读它；批量体检不需要第二套入口。站点列表的「删除失败源」早已按共享健康度（任务 12），不依赖已删的弹窗返回值。筛选 chips 从「只看异常」改成按标签筛（全部 / 健康 / 异常 / 冷却中），多标签的站在它每个标签的筛选下都出现；复制/导出报告里带上标签（`auditReportText` 每行末尾加「标签：健康 / 冷却中」这种，源已被删、按 key 找不到站时按本次探测结果回退）。站点列表头部的提示文字改成「站点状态为最近一次审计 / 诊断的结果」。冷却中的「恢复」入口在合并后的源健康块里（每行「恢复」+「全部恢复」）；审计结果行上的冷却中标签本身只是状态展示，恢复操作走下面那块。
- **设置页「订阅与站点」拆成「源」和「站点」两个分组 + 片库只展示健康站（用户 2026-12-06 15:59「全部理解完就开始搞吧」，本次最大的一项）**：原来一个分组里的两级手风琴（点订阅展开它的站点）拆开——**源分组**（新文件 `lib/ui/pages/settings/source_section.dart`）只列源（独立订阅 + 多仓分组），点一个源就是选中它（只选源，不在行内展开站点；多仓仍可展开看子仓，子仓是源，点子仓就是选中它），当前源行用底色 + 强调蓝标题区分（与站点行的选中底色同一口径，任务 12），没有展开箭头（没有可展开的内容，箭头是多余装饰）；**站点分组**（新文件 `lib/ui/pages/settings/site_section.dart`）在源分组下面，展示当前选中源的站点（平铺列表，不再嵌在源行里），切源后自动展示该源的站点，当前站点行底色高亮并自动滚动到可见位置（列表长时不用手动翻；行高不统一——带标签的行多一行——不能像搜索页选择器那样用首行行高算偏移，做法是目标行已建成时用 `Scrollable.ensureVisible` 直接对齐，还没建成时按首行实测行高估算位置先跳过去，下一帧建成后再精确对齐，最多重试 5 次；只在站点集合或当前站点真的变了时触发，健康度刷新时不乱跳）。旧的 `_SubscriptionAccordion` 删掉（`subscriptionConfigSection` 与 `_SubscriptionSiteSummary` 一并删掉，`settings_page.dart` 只保留组装）。之前任务的调整：任务 10 反转——源行保留刷新、重命名、删除三个按钮，并核查它们真的生效（刷新重新拉取并更新「上次刷新」，重命名改名并持久化，删除删掉并二次确认），不要留三个摆设；任务 9 的本地操作按钮放进源分组（列表上方），做法不变；任务 11 的「N / N 可用」放到站点分组展开内容顶部（源分组标题栏不带它）；任务 13 的摘要随拆分调整——源分组收起只写当前源，站点分组收起只写当前站点，都不要「点击展开管理」；任务 14 的统一源审计分组不变，位置在源/站点分组之后（同一设置页内）。审计分类按任务 17 的多标签制（健康 / 异常 / 冷却中），已在统一的源审计分组里落，不再按三类排他分组。**片库只展示健康站**：健康口径用已有状态（可用且未冷却、未被标记失败；没审计过、无失败记录的站按健康算）。落到两处：自动跳转候选（`findNextContentfulSite` 只取健康站，底层已在任务 15 前置提交里做）；片库当前站内容加载（`HomePage._loadHome` 加守卫：当前站不健康——冷却中 / 最近失败 / 不可用——时不拉首页，直接走失败自动跳转的路子跳到下一个健康站，报错文案写清原因）；只改片库浏览，不管搜索（搜索仍按选择器和搜索全部站开关走，不走 `_loadHome`）。
- **needs-ext 只判 JS 蜘蛛，JAR 蜘蛛空首页不再误判「可修复」（用户 2026-12-06 16:08「能修的为什么不现在直接修，导入的时候直接修」）**：`SourceHealth.fromHome` 原来只要 `type == 3 且 ext 为空` 就判 needs-ext，对 JAR 蜘蛛是误判——JAR 蜘蛛 ext 本来就是空的，空首页是蜘蛛或目标站坏了，不是缺配置。改为只有 JS 蜘蛛（`isJsSpider`）且 ext 为空、首页为空时才判 needs-ext；JAR / PY 蜘蛛 ext 为空是正常的，首页为空判 `empty`（异常）。needs-ext 的文案保留（「在站点编辑里补上 ext（通用站点填 {"siteUrl": ...}）」）。导入时不自动填 ext：实测 ccdyd 0821.json（80 个站、71 个 type-3；ext 为空的 16 个站全是 JAR 蜘蛛，api 是 `csp_` 类名，homePage 为空；37 个 JS 蜘蛛的 ext 全是非空规则文件路径），源文件里根本没有要填的 siteUrl——JAR 蜘蛛的网址写在 jar 包的蜘蛛代码里，JS 蜘蛛的 ext 是规则文件路径，都不是网址；App 在导入时无法凭空补出正确的 siteUrl，瞎填只会把蜘蛛指到错的站，比不填更坏。结论已写进 `fromHome` 的 needs-ext 分支注释。（任务 21 已拿掉「可修复」标签；needs-ext 判定本身不变。）
- **健康多标签与片库健康口径（底层，任务 15/17 的共用基础；标签的审计列表 / 站点行 / 选择器 UI 在下一版）**：新增 `SiteHealthTag`（健康 / 异常 / 冷却中）：一个站符合几个挂几个，不是单选——健康/异常来自最近一次探测（没探过就不挂），冷却中来自熔断器记录（叠加维度，可与健康或异常同时挂）；健康与异常互斥，最多同时挂两个（异常 + 冷却中）。「冻结」改叫「冷却中」（只改用户可见文案，标识符不动）。标签计算收敛到一处：`AppState.siteHealthTags(site)`（最新探测结果 + 熔断器记录），审计列表、设置页站点行、搜索页选择器的健康过滤都用它；`probeSite` 的每次结果都记到最新探测表（`_latestProbe`，片库探测缓存也同步记），审计/体检/自动跳转都走同一条 `probeSite` 链，不再开第二条探测链。片库健康口径：`isSiteHealthyForLibrary`（可用且未冷却、未被标记失败；没审计过、无失败记录的站按健康算），`healthyLibrarySites` 供自动跳转候选与选择器过滤共用；`findNextContentfulSite` 的候选改成只取健康站点（异常与冷却中的站不进片库）。用户主动切站后的单站审计：`AppState.probeSiteAfterUserSwitch(site)`（只给用户主动切换的入口调，不放进 `setActiveSite`——自动跳转、首次加载、恢复选中这些程序切换不要重复触发；只探新选中的一个站，异步不阻塞切换；探出来不健康时按片库规则跳到下一个健康站，返回结果供界面明确提示，不要悄悄跳；没有健康站可跳时留在原站）。
- **拿掉「可修复」标签，只留三个标签（用户 2026-12-06 16:19「拿掉，只留三个标签」）**：`SiteHealthTag` 删掉 `fixable`，站点最多挂两个标签（异常 + 冷却中）；标签计算辅助只算三个标签；审计筛选回到全部 / 健康 / 异常 / 冷却中（不带可修复筛选）；复制/导出报告不带可修复标签。保留不动：任务 19 的 needs-ext 判定收紧（只有 JS 蜘蛛才判需补 ext，JAR/PY 蜘蛛空首页判 empty）；任务 20 的 needs-ext 修复操作（刷新订阅和删除站点，编辑填 ext 只作高级入口）随审计/站点行 UI 在下一版一起落；任务 18（二）的小梳理随设置页重构在下一版一起落。
- **搜索页选择器只切站点、切站自动单站审计（用户 2026-12-06 16:01 要求）**：搜索页片库区顶部的两级手风琴选择器改成只切站点——去掉源切换那一级，不再能从这里换源（源的切换只在设置页的「源」分组里做，任务 15）；选择器只列当前源下的健康站点（`AppState.healthyLibrarySites`，与自动跳转候选同一份列表；健康口径与任务 15 一致：可用且未冷却、未被标记失败，没审计过、无失败记录的站按健康算）。选择器头部仍显示当前源（只作标识，不可点切换）+ 当前站点；副标题写该源的站点数（健康 / 可用：H = 健康站数，N = 可用站数——不可用的站本来也不进片库，不计入总数）。设置页的「站点」分组不受这条限制：那里是管理列表，展示该源的全部站点并带健康标签。选中行高亮（底色 + 对勾）与展开自动定位（任务 5）保留，仍对健康列表生效（选中站不在健康列表里时不滚，列表保持在顶部）。**切站自动单站审计**：触发点放在用户主动切换站点的入口（搜索页站点选择器的选站、设置页站点分组的选站），调已有的 `AppState.probeSiteAfterUserSwitch(site)`（底层在任务 15 前置提交里已做）；不放进 `setActiveSite`——自动跳转、首次加载、恢复选中这些程序切换不要重复触发（自动跳转本身就是探测，会死循环 / 重复请求）。只探新选中的那一个站，异步不阻塞切换；探完更新健康状态（probeSite 本来就写最新探测表 + 熔断器），探出来不健康时按片库规则跳到下一个健康站，并明确提示「「B」原因，已切换到「C」」，不要悄悄跳；没有健康站可跳时留在原站。「搜索全部站」开关、类型 chips、搜索行为都不动。
- **needs-ext 站点的修复操作改成刷新订阅和删除站点（用户 2026-12-06 16:09「那我也不知道应该填啥啊」）**：手动填 ext 对普通用户不可行——ext 是蜘蛛的内部配置（规则文件或目标站地址），只有源的维护者知道，用户不知道该填什么。所以 needs-ext 站的修复入口不再只指到编辑页让人手填，改成两个能直接点的操作，做到审计结果行和站点行两处 needs-ext 展示里：**刷新订阅**（重新拉取该源的最新配置，维护者修好了 ext 就会带回来；用已有的 `app.refreshProfile` 能力，审计结果行上刷当前激活的订阅，站点行上同理）和**删除站点**（二次确认后从当前配置里移除，订阅刷新后不会自动恢复）。「编辑填 ext」保留为高级入口（站点行上的编辑按钮仍在，编辑页里还能填 ext），但文案上不作为主推；needs-ext 的展示文案（探测原因本身仍写「在站点编辑里补上 ext（通用站点填 {"siteUrl": ...}）」，任务 19 已保留）现在同时给出刷新 / 删除两个直接操作，不再只有一句「去编辑里补 ext」。审计结果行上站已被删时不显示这两个操作（按 key 在当前配置里找不到站）。任务 19 的判定收紧不变（只有 JS 蜘蛛才判需补 ext），任务 21 拿掉的「可修复」标签不恢复。
- **测试**：新增 `test/site_health_tags_test.dart`（没探过不挂标签；探测 ok 挂健康、失败挂异常；健康 + 冷却中、异常 + 冷却中可同时挂；needs-ext（JS 蜘蛛）只挂异常，JAR 蜘蛛空首页同样只挂异常；「可修复」标签不存在；片库健康口径：失败 1 次就不健康、恢复后又健康；自动跳转候选跳过失败与冷却站且不发请求；用户切站后单站审计：健康站不跳、不健康站跳到下一个健康站）；`test/playback_guard_test.dart` 的 needs-ext 用例改成 JS 蜘蛛，新增 JAR 蜘蛛与 PY 蜘蛛空首页判 `empty`（不是 needs-ext）；新增 `test/settings_action_buttons_test.dart`（两列各自左边缘一致、第二列起点在第一列右侧；行距 < 改前的 4；按钮文字 11、图标 15）；新增 `test/jar_first_use_and_home_cache_test.dart`（`isJarConverted`：产物不存在 false、512 字节不算、2048 字节 true、`isJarConverting` 无在途任务时 false；慢提示三态：未转换显示「首次使用该 JAR」、已转换显示通用慢提示、正在转换显示「首次使用该 JAR」；切回已加载过的站点先显示旧内容、不出加载横幅）；新增 `test/settings_site_list_test.dart`（选中行有强调色 8% 底色、无对勾；无名字旁箭头；列表头提示文字与行首字方块左边缘一致；站点行展示多标签：异常站挂异常、健康 + 冷却站同时挂健康与冷却中、没探过的站不挂；删除失败源按共享健康度：计数 1、确认后只删异常站；收起的摘要里不再有「点击展开管理」，只留「当前 订阅名 · 站点名」；「N / N 可用」收起不显示，展开后在内容顶部显示（3 / 3 可用，在本地配置按钮上面）；needs-ext 站点行里有刷新订阅和删除站点两个操作，刷新真的重新拉取并成功）；新增 `test/settings_audit_section_test.dart`（统一的源审计分组同时包含审计运行区、导入诊断块、源健康块；筛选 chips 按标签筛；冷却中站点可恢复；复制/导出报告里带上标签；文案里没有「冻结」；站点列表头部无「一键体检」按钮；needs-ext 审计结果里有刷新订阅和删除站点两个操作，刷新真的重新拉取并成功，删除二次确认后真的删掉）；新增 `test/settings_source_site_sections_test.dart`（源分组只选源、不在行内展开站点；重命名真的改名并持久化；删除真的删掉并二次确认；刷新真的重新拉取并更新「上次刷新」；站点分组展示选中源的站点、切源后跟着变；切源后当前站点行自动滚动到可见位置）；新增 `test/library_healthy_only_test.dart`（不健康的当前站不拉首页、自动跳到下一个健康站；健康的当前站正常加载）；`test/player_no_auto_landscape_test.dart` 的两个测试写法问题已修：copyWith 往返改用 speed（bufferMinSec 只在 bufferTuned 为 true 时才采纳存盘值，见 user_data.dart:637，用它测往返会误判），平台通道改用原始消息 handler（MaterialApp 初始化时 Title 调 setApplicationSwitcherDescription，在测试 mock 下解码会抛 FormatException，改用带 try/catch 的原始 handler 后方向锁调用仍可正常记录）。新增 `test/empty_state_test.dart`（75px 盒子、SliverFillRemaining 剩余 75px、高屏完整样式）；新增 `test/bottom_nav_icons_test.dart`（三项图标名义尺寸都是 24；逐个切 tab 断言选中实心 / 未选中描边的成对图标）；`test/source_site_accordion_test.dart` 改成任务 16 的只切站点、只列健康站（197 个站展开当前源后选中行居中可见且带底色 + 对勾；只列健康站点、不健康的站不出现且副标题写健康 / 可用；没有源切换：展开后只有站点行；选中站不在健康列表里时不滚动，列表保持在顶部）；新增 `test/switch_site_probe_test.dart`（搜索页切站后新站点被探一次、不健康时跳到下一个健康站并明确提示「已切换到」；程序切换 `setActiveSite` 不重复触发探测；设置页站点分组切站后同样探一次、不健康时跳走）；新增 `test/home_error_no_source_picker_test.dart`（加载失败态只有重试按钮、没有切换站点按钮）；新增 `test/drive_config_item_test.dart`（规则命中/不命中、SourceService.detail 对配置项返回 null 且正常条目仍走请求、网格里配置项不是海报卡片、点配置项进网盘配置面板不进详情页、点正常影片仍进详情页）；`test/apple_tokens_test.dart` 与 `test/danmaku_test.dart` 的字号默认值断言同步改成新值（28/16/14/12/11、弹幕 22）。CI 修复轮（run 47634679529，20 个失败，全是测试写法 / harness 问题 + 一处生产遗留）：任务 12 的外层 Column 当时只留了注释、没写上 `crossAxisAlignment: CrossAxisAlignment.start`，本次生产侧补上这一行；直接泵分组函数的 harness 在 Builder 里显式调一次 `AppScope.of(context)` 订阅 AppState，否则 notifyListeners 后界面不重建（真实设置页的 build 会订阅）；刷新测试改用 `tester.runAsync` 在真时间里等 compute 隔离线程的解析结果写回 `lastRefreshAt` 后再断言 snackbar；审计结果行标题是复合串「名字 · 状态」，断言改用完整标题的 `textContaining`；`drive_config_item_test.dart` 的 SharedPreferences mock 放到文件级 setUp（纯 `test()` 组也会碰 LocalStore）；播放器测试的平台通道编解码改用 `JSONMethodCodec`（`flutter/platform` 是 JSON 编码，之前 Standard 编解码两头都错：方向锁调用记不下来、回包解码抛 FormatException），并在用例里关掉 FFmpeg 内核（`useFfmpeg: false`），不让 fvp 的延迟 `_setupMdk` 回调在 Windows CI 上因缺 `fvp.dll` 在测试结束后抛错；JAR 慢提示测试不用 `pumpAndSettle`（它每轮推进 100ms 假时间，加载挂起 + 横幅 spinner 会让假时间一路推到 5 分钟加载超时、横幅被错误态换掉），改成显式 pump 两帧再推 7 秒，并排空挂起的加载定时器（5 分钟超时 + 10 分钟首页结果，末尾推 11 分钟）；设置页切站的第二条 snackbar（跳走提示排在「已切换到」后面）先推 5 秒等第一条走完；片库测试末尾推 2 分钟排空挂起的定时器，避免 dispose 时偶发 pending Timer 报错。

## [3.0.3] — 2026-12-06


三个根页面（搜索 / 追片 / 设置）的大标题固定住，不再随页面滚动：用户 2026-12-06 14:21 反馈，设置页「设置」两个字跟着内容一起滚走了，其他两页也一样处理。只固定标题栏，字号、间距、颜色、布局与各页行为一律不动。

- **新增通用标题栏组件 `PageTitleBar`（`lib/ui/widgets/page_title_bar.dart`）**：大标题用 `theme.textTheme.headlineLarge`（34pt 加粗），视觉与原来各页手写的标题完全一致；支持每页自己的副标题 / 右侧内容作为参数传进去（搜索页右侧的计数文字、结果态的返回按钮；追片页标题旁的分段选择器；设置页标题下的副标题「所有数据都只保存在这台设备上」）。左右边距保持各页现状（窄屏 18 / 宽屏 28，设置页 Android 14），由调用方传 `padding`。
- **设置页：标题移出 ListView**：改成 Column 上方固定标题栏 + 下方 Expanded ListView；ListView 的 controller（`_scroll`，切分页时 `jumpTo(0)`）、底部 padding（96/120，给底栏留位）、所有分组内容一律不动。标题与第一组之间的 18px 间距改成 ListView 的顶部 padding，滚动到顶时位置与原来完全一致，往下滚内容从标题栏下方滑过。
- **追片页：现成的固定标题行换成通用组件**：分段选择器保留在标题旁边（标题不占满剩余宽度，间距 14 不变），下面 IndexedStack 不动。
- **搜索页：标题行固定**：改成 Column（固定标题栏）+ Expanded（CustomScrollView 滚动区），不用 pinned Sliver；搜索框、开关、选择器、类型筛选、最近搜索、搜索结果的行为一律不动，标题与搜索框之间的 14px 间距改成滚动区的顶部 padding，滚动到顶时位置与原来完全一致。
- **SafeArea 保持**：根 Tab 页仍由 AppShell 包 `SafeArea(top: true, bottom: false)`（v3.0.1 的修复不退化）；Apple 检查单继续适用（新 UI 无 emoji、热区 44px、语义、次要文字 #8E8E93 与强调蓝 #007AFF 保持苹果原值）。
- **测试**：新增 `test/page_title_bar_test.dart`（三个根页面都用同一个 `PageTitleBar`；标题栏不在任何滚动区里；设置页滚到底标题仍可见、位置不动；`PageTitleBar` 用 `headlineLarge` 渲染大标题）；`test/safe_area_test.dart` 的搜索页断言同步改成从 `SearchPage` 里找标题（标题已不在 CustomScrollView 里）。

## [3.0.2] — 2026-12-06

搜索页加「搜索全部站」开关（默认关）、播放地址先校验再交给播放器、CMS 搜索与请求的小修；源 / 站点选择器与设置页订阅列表统一改成两级手风琴（视觉稿 v3.0.2 已确认）。

- **搜索页「源 / 站点」合成一个两级手风琴选择器**：原来搜索栏右边的「源」「站点」两个胶囊、以及片库顶部的「源」「站点」两张卡片，合成搜索页顶部的一行（当前源 · 当前站点 + 副标题「源：X（N 个订阅）/ 站点：Y · M 个可用」）。点一行在原地展开：先选源（独立订阅与多仓子仓，当前源默认展开），再选这个源下面的站，点站名选定并收起；一次只展开一个源；展开时箭头旋转 90°。点一个源先激活它（懒加载子仓此时拉取，失败弹提示且不展开），再展开它的站点；站点行带状态点（可用绿 / 暂无内容或暂不支持搜索橙）。搜索全部站打开时整行置灰、不可点，标题变成「全部源 · 全部站点」。新组件 `lib/ui/widgets/source_site_accordion.dart` 与设置页共用 `lib/ui/widgets/accordion_row.dart`；搜索范围、N 个站点提示、类型快捷筛选、最近搜索、@ 置顶、自动跳有内容站都不变。
- **设置页订阅列表也改成两级手风琴**：订阅不再平铺成大卡片。`subscriptionConfigSection` 里只剩一行行紧凑的订阅：名字（14px 粗体）+ 站点数与状态（10px，刷新时间单独换一行），前面没有选中圆圈；点一下激活该源并展开它的站点列表（原来底部的「站点」分组直接并进展开区域，体检 / 多选 / 删除 / 切换站点都在），再点收起；一次只展开一个。点多仓展开它的子仓，再点子仓展开它的站点。刷新 / 编辑 / 删除还在行尾（与旧卡片同款逻辑）。顶部的本地导入 / 历史 / 合并导出按钮和顶部的「导入」组不动。新组件 `_SubscriptionAccordion`（`lib/ui/pages/settings/source_widgets.dart`），旧的 `_ProfileTile` / `_DepotGroupTile` 已删除。
- **「搜索全部站」开关（搜索栏下面，默认关闭）**：关着只搜当前源，和以前完全一样；打开后搜所有已导入订阅的可用且 searchable==1 的站点。同一站点出现在多个源里只搜一次（按 api 去重）；已确认「暂不支持搜索」的站跳过；沿用现有并发上限（Android CMS 8 / 蜘蛛 10）分批跑，进度条与取消按钮和以前一样，全量约 700 个站，慢是正常的。开关状态持久化（`juju.searchAllSites`），下次打开搜索页还记得。打开开关即在后台汇总全部站点（逐条解析各订阅 rawJson，未加载的多仓子仓不计入；同一会话内缓存，订阅增删 / 刷新后自动重新汇总）；刚打开就搜会等汇总完再开始，标题栏会显示「正在汇总全部站点…」再变成「同时搜索全部源 N 个站点」。源/站点选择器在开关打开时置灰不可点（随两级手风琴选择器一并实现）。
- **Apple Native Experience 检查单（实现层）**：刷新 / 编辑 / 删除小图标本来就是图标字体（无 emoji），热区从 34×34 扩到 44×44pt（`_RowIconButton`）；搜索页与设置页的站点行高提到 44px 以上（内边距 14px）；搜索栏写死上下 12px 内边距（≥44px）；结果筛选 chip（`_SourceChip`）minHeight 36→44；类型 chip（ChoiceChip）不用改——`materialTapTargetSize` 默认 padded，渲染尺寸已按 48pt 兜底（测试里断言 ≥44）。开关（`Switch.adaptive`）与选择器 / 列表行（InkWell）都是原生语义控件，不用裸 GestureDetector 包 Container 当按钮：最近搜索「清空」改 TextButton（44×44 热区），主题分段与强调色圆点改 InkWell + Semantics（暴露选中态），「搜索全部站」行用 MergeSemantics 合并标题与开关（读屏报开关名 + 开/关态），手风琴头用 Semantics 暴露展开 / 收起态。Windows 键盘导航：AccordionRow、站点行、chip、主题分段、色点、底栏按钮都加 `focusColor`（强调色 18% 透明，`AppleTokens.focusHighlight`）。减弱动效：隐式动画（AnimatedRotation / AnimatedContainer）默认 `AnimationBehavior.normal`，系统减弱动效开着时自动跳到终态，无需改代码；减弱透明度：Flutter 不暴露系统开关，底栏毛玻璃与 GlassPanel 用同一组减弱视觉效果信号（`MediaQuery.disableAnimations`）作兜底触发器——开着就去掉 BackdropFilter、底色变完全不透明。警告文字按视觉稿改深：浅色 #A85400（`AppleTokens.warningText`，过 4.5:1），圆点保持亮橙；次要文字 #8E8E93 与强调蓝 #007AFF 是苹果系统色本身不到 4.5:1，已记为已知偏差，保持原值。SafeArea 保持（v3.0.1 修复不退化，`test/safe_area_test.dart` 仍在）；分隔线与按压态深浅两套可区分；Dynamic Type 放大后行高跟着长（minHeight 约束 + maxLines 省略，不裁切）。测试：新增 `test/apple_a11y_test.dart`（手风琴头热区 / 展开语义 / 焦点、Dynamic Type 2 倍不断版、chip 与搜索栏热区、减弱动效时底栏无模糊、警告文字色值）。
- **测试修（CI 47610717738 的 4 个失败全是测试写法问题，不是生产代码问题）**：`http.Response` 的 String 体无 charset 时默认 latin1 编码，中文体直接抛错——mock 的中文体必须写 `charset=utf-8`（`cms_source_test` 的「暂不支持搜索」体、`play_page_unwrap_test` 备忘用例的 HTML 体）；测试站 `type: 0` 是 CMS XML，JSON 体要用 `type: 1`（否则解析得 0 条）；`expect(() => Future, throwsA(...))` 不等待，断言调用次数前改用 `await expectLater(...)`。
- **播放地址先校验再交给播放器（用户 2026-12-06 11:05 遇到的「播放器打开失败：invalid or unsupported media」）**：新增 `AppHttp.probeMedia`（`lib/core/net/app_http.dart`），Range 只取 1KB 就断开，按状态码与内容类型把地址分成可播 / 已失效（404/403/410）/ 是网页 / 未知四种；403 时改用浏览器 UA 重试一次（部分资源站只拦 okhttp UA）；超时、网络异常、本机中继地址一律判「未知」原样放行，不把本来能播的地址拦掉。`SourceService._resolvePlayInner`（`lib/services/source_service.dart`）对直链先探测：已失效或返回 HTML 页面的直接失败并提示「请换线路或换源」，播放页会触发原有的自动换线路；云播播放页（/play/、/share/ 等）跳过探测，交给后续 `unwrapPlayPage`。`PlayPageUnwrap.unwrap`（`lib/services/play_page_unwrap.dart`）也改成先探测：404/403 直接失败；页面里取不出直链时不再把 HTML 页面交给播放器，而是明确失败并提示换线路/换源；失败原因按地址记在本会话备忘里。正常播放只多一次轻量探测。
- **CMS 搜索跳过「暂不支持搜索」的站**：有的 CMS 站配置写 searchable=1，实际接口回「暂不支持搜索」（索尼 / 无印 / 天涯等 5 个站）。`CmsSource.search` 识别到这句就抛专用异常 `SearchUnsupportedException`（`lib/models/vod.dart`）；`SearchService` 捕获后记入本会话备忘，后续搜索直接跳过该站，不计入熔断，本轮记一条带「暂不支持搜索」原因的空结果。@ 置顶到这种站时直接提示「暂不支持搜索」不再空跑。
- **CMS 请求也走 UA 阶梯**：`CmsSource._fetch`（`lib/services/cms_source.dart`）在 403 时用浏览器 UA 重试一次（极速资源对 okhttp UA 回 403、浏览器 UA 回 200），和订阅拉取同款阶梯；浏览器 UA 集中到 `AppHttp.browserUserAgent`。
- **导入默认源的初始进度不再写死 0/17**：`runImportDefaultSources`（`lib/ui/widgets/import_defaults_action.dart`）开始前先读清单算真实总数（新增 `BuiltinSources.importableCount`），13 条源显示「正在导入默认源 0/13」。
- **测试**：新增 `test/app_http_probe_media_test.dart`（本机 HTTP 服务：m3u8 / mp4 / HTML 页 / 404 / 403+浏览器 UA 重试 / 超时）；`test/play_page_unwrap_test.dart` 追加解不出直链与 404 的明确失败；新增 `test/cms_source_test.dart`（「暂不支持搜索」抛专用异常、403 走浏览器 UA 重试）；`test/search_service_test.dart` 追加备忘：不支持搜索的站第二次搜索不再请求。

## [3.0.1] — 2026-12-06

安全区修复：v3.0.0 实机反馈，Android 手机上根 Tab 页大标题被画到状态栏下面（「搜索」顶部被裁、与通知图标重叠），原因是三个根 Tab 页都没有留状态栏安全区。

- **AppShell 给根 Tab 页包 `SafeArea(top: true, bottom: false)`**（`lib/ui/shell/app_shell.dart`）：搜索 / 追片 / 设置三个页面的大标题全部下移到状态栏下面；bottom 交给底栏自己的 `SafeArea(top: false)`，不双倍留白；桌面端 insets 为 0，无视觉变化。
- **宽屏左侧栏同样包 `SafeArea(top: true, bottom: true)`**：大平板横屏时 Logo 与底部源 / 站点不贴状态栏 / 手势区；Windows 上无变化。
- **已确认本来就没问题的部分**：详情页已有 `SafeArea`；播放器顶栏用 `MediaQuery.paddingOf(context).top + 8`、底栏用 `padding.bottom + 10`，控制条不压系统栏；带 `AppBar` 的子页面（下载 / 同步 / 文件夹等）由 AppBar 自己处理顶部；底部 Tab 栏的 `SafeArea(top: false)` 负责导航栏。
- **导入入口提到设置页最上面**：原来埋在「订阅与站点」分组里，用户装完半天找不到，页面一直「暂无内容」；现在内容分页第一组就是单独的「导入」组（「导入默认源」「导入订阅」两行，默认展开），标题行右侧显示状态：没导入是「未导入」，导入后是「已导入 N 个源」（顶级订阅数，一个多仓只算一个源；13 条默认源导完显示「已导入 13 个源」）。仍遵守：导入入口只有一个、只在设置里，片库 / 搜索页不加按钮、不弹窗引导。
- **卸载重装不再还原旧订阅**：`AndroidManifest.xml` 没写 `android:allowBackup`，默认 true，系统自动备份会把 SharedPreferences（订阅 `juju.profiles` 等）备份到用户谷歌账号，卸载重装后旧订阅（含已失效的源）被还原回来。现在 `<application>` 加 `android:allowBackup="false"`，以后卸载重装就是真正干净的新安装。只影响以后新装 / 重装；已装旧数据的仍需在设置 → 订阅里手动删。
- **测试**：新增 `test/safe_area_test.dart`（模拟 390×844 刘海屏手机，状态栏 47dp、手势区 34dp）：三页大标题顶部 ≥ 47dp，底栏底边 ≤ 810dp。新增 `test/settings_import_test.dart`：导入组在「内置源」组之上、未导入显示「未导入」、导入行全应用只有一个、导入后状态计数（多仓只算一个）。新增 `test/android_manifest_test.dart`：`<application>` 必须写 `android:allowBackup="false"`。
- **内置源清单 v3.0.1：14 → 13 条，删 ccdyd 0707**：深度核查证实 0707 是多仓配置，应用只加载首仓，而首仓就是 0821.json，与 0821 订阅内容完全相同，其余 5 个子仓永远不会被加载——作为独立订阅是纯重复，删掉后用户在应用里看不到任何内容减少。其余 13 条不动（0827、小马、老刘备的去留用户还在定，蜘蛛站要真机验证，不擅自删）。

## [3.0.0] — 已发布 2026-12-06

第二次重构：导航、设置与视觉整体重做。用户在 2026-12-06 连续确认：搜索与片库合一、功能 tab 删除、沉浸 / TV 版删除、导入只留设置一个入口、订阅与站点联动选择、Apple 视觉风格（视觉稿已确认）；2026-12-06 09:30 用户定版「直接大版本 3」。

### 导航与结构

- **底部只剩 3 个 Tab：搜索、追片、设置**。搜索与片库合为一个 Tab（搜索框在上，片库浏览内容在下，标签「搜索」）；「功能」Tab 整体删除（一起看 / 接收设备流转 / 内容过滤三个功能的入口随之删除——一起看面板仍在播放页内使用，流转与内容过滤的服务与持久化设置保留但暂无界面入口）。
- **沉浸 / TV 版整体删除**：`lib/ui/immersive/`（13 个文件）、`lib/ui/tv_detail_page.dart`、`detail_tv.dart`、`detail_opener.dart`、`detail_full.dart`、`lib/core/app_variant.dart`（`kJuJuLite` 开关）全部删除；`immersiveMode` 设置、沉浸字体、沉浸相关测试与截图一并删除；CI 里没有 lite 构建任务（之前就没有），无需改工作流。只剩一个常规版 + 常规外壳。
- **底部横条设置删除**：毛玻璃底栏常驻（Apple 视觉），「底部横条常驻 / 自动隐藏」与「横条大小」设置、`navBarSize` / `navBarAutoHide` 字段与本地存储键一并删除。

### Apple 视觉（视觉稿 `juju-ui-mockup-v2.1.0.html` 定稿）

- **设计 token 集中在 `lib/core/theme/apple_tokens.dart`**：分组底 #F2F2F7 / 纯黑、卡片白 / #1C1C1E、强调色 #007AFF / #0A84FF、成功绿 #30D158、次要文字 #8E8E93、细分隔线 #C6C6C8 / #38383A；大标题 34pt 加粗、标题 17、正文 16、脚注 13、备注 12；分组 14 圆角、卡片 12 圆角、弹层 20 圆角、搜索框 12 圆角；浅色 / 深色各一套，页面不再硬编码色值。
- **底栏**：窄屏为全宽毛玻璃 Tab 栏（半透明 + 20 模糊 + 0.5px 顶线），选中为强调色；宽屏（≥ 900dp，Windows / 大平板横屏）为左侧栏导航（Logo + 搜索 / 追片 / 设置 + 底部当前源 / 站点），内容区在右，同一套 token，不另起 Windows 设计；窗口按钮保持系统样式。
- **设置页**：分组改为 iOS 设置式圆角分组（标题在卡片外的 13pt 说明灰小字，行间只有 0.5px 细线）；分页条改为 iOS 分段控件；设置内容居中列收窄到 660dp；开关改为 iOS 绿；按钮 12 圆角。
- **搜索页**：大标题「搜索」、胶囊形灰底搜索框、类型快捷筛选（全部 / 电影 / 电视剧 / 综艺 / 动漫，往框里写 `type:X` 前缀）；宽屏时搜索栏右上角是「源 / 站点」两个胶囊。
- **追片**：分段由「历史 / 收藏」改名为「在追 / 收藏」（iOS 分段样式）；在追卡片改为 14 圆角实色卡；收藏海报无更新时显示「★ 已收藏」角标。
- **详情页**：选集选中态改为实心强调色底 + 白字（14pt 半粗体，9 圆角）。
- **主题色**：默认强调色改为苹果蓝 #007AFF（调色板首位，6 色可选）；浅色主题前景色不再压暗，白字压蓝底。

### 导入只留设置一个入口

- **片库 / 搜索页不再有任何导入按钮、导入入口与导入引导**（空态只显示「暂无内容」）；源站选择器、追片页等处也没有第二入口。导入只在设置 → 订阅与站点里：两行「导入订阅」「导入默认源」，与其它行同款分组行。
- **设置页顶栏的两个按钮（+ 导入源、导入默认源）删除**；「订阅配置」与「站点」合并为一个「订阅与站点」分组：先选订阅，下面就是该订阅的站点（联动选择，切换订阅后站点跟着变），附当前订阅与站点摘要；内置源分组不再重复放导入按钮。

### 搜索页源 / 站点双切换

- 片库浏览区顶部两行分组行：**源**（当前订阅，点开选源弹层）与**站点**（当前站点，点开选站弹层），联动——切源换订阅并按自动跳转规则选有内容的站，切站点只换本站。共用设置与选站弹层同一套 `activateProfileWithFeedback` / `showRepoPicker` 逻辑，不另起实现；宽屏时这两行收起，改由搜索栏右上角的两个胶囊承担。

### 内置源与片库内容

- **内置源清单 v3.0.0：17 → 14 个**（`assets/builtin-sources.json`，已用应用内解析器逐条重验）：ccdyd ×4 的 URL 由 `main` 分支改为 `master`（0821=80 站、0827=33 站、0826=50 站、0707 多仓 6 子仓）；王二小换为 https://9280.kstore.vip/wex.json（98 站）；摸鱼儿与肥猫保留（复验可用：摸鱼儿 104 站、肥猫 CBC 解码 41 站，此前调查表误判为失效）；删除已确认失效的 meowcf（空回复）、小盒子 4K（文件损坏无法解析）、创享影视（404）。其余 7 个不变（饭太硬 50、小盒子多仓 18 子仓、拾光多仓 54 子仓、挺好分享多仓 32 子仓、小马 62、老刘备 234、smallniangao 46）。
- **片库自动跳转**：打开片库且当前站点无内容时，按站点顺序串行探测下一个站（只用已有的 `probeSite` / `SourceHealth.fromHome`，会话内缓存结果，失败站进冷却），直到找到有内容或有分类的站；全部为空才显示「暂无内容」。绝不在启动时全量探测、绝不并行（上游 #44 的教训）；候选选择抽成纯函数 `AppState.nextContentfulCandidate` 以便单测。
- **选站弹层增加「暂无内容」角标**：本次会话已探测出主页无内容的站点标灰色角标（与不可用灰置是两回事）。
- **非点播过滤**：导入 / 解析时按 api 与名称过滤直播 / 音乐 / 网盘 / 推送 / 应用市场等非点播站（`ConfigParser.isNonVodSite`，跳过原因 `NON_VOD`）；只按类型与名称判定，不误删 `searchable==1` 的点播站、磁力站与通用蜘蛛。
- **多仓加载失败可见**：子仓后台加载失败时，订阅列表该子仓显示「加载失败，点按重试」（`ConfigProfile.loadError`），点按即重试；成功刷新后清除。

### 测试

- 新增 `test/non_vod_filter_test.dart`（过滤器 + 解析集成）、`test/home_auto_jump_test.dart`（自动跳转候选选择、探测结果分类、`loadError` 往返）、`test/apple_tokens_test.dart`（token 取值）。另有 `fix/tests-v2.0.1` 分支（PR #1）修好此前 12 个失败用例，与本分支一起合并发布 v3.0.0。

### Windows 样式决策

- Windows 用常规外壳 + 左侧栏导航（≥ 900dp），不做单独的 Windows 导航范式；搜索 / 追片 / 设置三页与手机同一套 token，宽屏下内容居中、海报列数按宽度自适应（已有 `responsive.dart` 断点）；设置页居中列 660dp；窗口标题栏与最小化 / 最大化 / 关闭按钮保持 Windows 系统样式，内容区为 Apple 风格。

## [2.0.0] — 未发布（`refactor/vod-only` 分支开发中）

### 改动

- **直播全部移除**：直播源、直播页、EPG、回看、TVBus（含 Go 引擎与 Java 包装）、自定义直播 UA、直播导出、TV 风味（Gradle `tv` flavor、`main_tv.dart`、`build-android-tv.yml`）全部删除；点播代码不动（Phase 1）。
- **改名为聚剧（JuJu）**：应用名、Android 包名 `com.juju.player`、Dart 包名 `juju`、版本号 2.0.0；新图标（深红底白「聚」字）；旧版数据不迁移（Phase 3）。
- **内置源清单 v2.0.0**：`assets/builtin-sources.json` 成为唯一事实来源，只留 17 个剧集 / 电影 / 综艺点播源（Phase 2）。
- **启动不再自动导入**：改为设置 → 内置源手动点「导入默认源」，逐条上报进度，失败的源名逐条列出，永不静默跳过；导入后每 6 小时自动更新（Phase 2）。
- **启动自动清理旧直播订阅残留**：只删无点播站点的纯直播档案，混合配置与内置点播源保留（Phase 2）。
- **多仓懒加载**：多仓订阅只启用第一个子仓，其余子仓切换时才拉取（Phase 2；原项目 #44 的 ANR 根因）。
- **123pan 更新链接删除**：更新只走 GitHub Releases，更新弹窗与设置页里的网盘入口一并删除（Phase 3）。
- **旧版数据迁移删除**：不再搬运旧版应用数据目录；v2.0.0 是全新安装，旧版请卸载后重装（Phase 3）。
- **循环依赖解除**：`AppState` 与内置源模块之间的循环 import 已拆开，依赖改为单向（Phase 3）。
- **Firebase Crashlytics 接入**（含 Android NDK 原生崩溃上报）：未配置 Firebase 时静默关闭，不影响启动与使用；启用步骤见 README「崩溃上报」（Phase 3）。
- **README 重写，CHANGELOG.md 新增**；`FORK-NOTES.md` 与 `PUSH_TO_GITHUB.md` 删除，历史合并到本文件；macOS 构建工作流删除，macOS / Web 不在发布范围（Phase 3）。
- **包名带版本号**：`JuJu-windows-v2.0.0-x64.zip`、`JuJu-android-v2.0.0-arm64.apk`，CI 直接按 `pubspec.yaml` 的版本生成；Actions artifact 名同样带版本号，发版后不用再手动改名（Phase 4B）。
- **启动与搜索（Phase 4A）**：JAR 预热改为按需懒启动、`ConfigParser` 移出主 isolate、`loadNative` 移出平台主线程；聚合搜索超时取消、结果流式回填、内存水位限流；中继 `do=pan` 缺 shareId 时报 400 而不是 Cookie 错误；代理 CONNECT 隧道一侧 abrupt 关闭后仍能服务新隧道。
- **播放器与嗅探（Phase 4A）**：悬停不再自动隐藏播放控制、按钮文字不再被裁；嗅探改为手动确认的 WebView；蜘蛛错误直接展示而不是静默失败；首页加搜索入口。
- **广告与入口（Phase 4A）**：过滤配置注入的横幅广告；WebDAV / 备份入口常驻可见。
- **平板适配（Phase 4A）**：首页海报网格按平板列数自适应、详情页双栏、播放器按钮加大点击区、设置页内容宽度放宽到 1160dp；完整的设置页双栏布局仍是后续项（见下）。
- **测试（Phase 4A）**：补了 `parseAsync` 与 `parse` 一致性、多仓探测、平板断点与列数、搜索 All 计数与过滤、JAR 超时取消与内存水位、文件夹源端到端、中继 `do=pan`、代理隧道、备份导出回环等用例。
- **CI 与发布（Phase 4B）**：`flutter analyze` 在 Android 构建里改为阻塞（之前 `|| true` 不阻塞）；打 tag 建 Release 改用 `RELEASE_PAT` secret（fine-grained PAT，Contents 读写）——`GITHUB_TOKEN` 建的 Release 不会触发构建工作流，之前 Release 会一直空着挂不上包；缺失 secret 时工作流直接失败并提示补 secret（见 README「开发」一节）。
- **R8 与 16KB（Phase 4B）**：R8 宿主类检查清单从 11 个扩到 18 个（补上 `PythonHostPlugin`、`MainActivity` 等 proguard 有 keep 但 CI 没查的类；`catvod.spider.Proxy` / `Init` / `DexNative` 只在加固壳 dex 里，不在 APK dex 里，故不列）；新增 16KB 页大小校验（`tool/verify_16kb_alignment.py`，CI 对每个新包重验；v0.1.2 APK 实测 22 个 `.so` 全过，`p_align` 均为 `0x4000` / `0x10000`）。
- **设置页拆分与导入归一（Phase 4B）**：`settings_page.dart` 从 2549 行拆到 2210 行，「订阅配置」分组移到 `settings/import_section.dart`、「数据（备份）」分组移到 `settings/backup_section.dart`；「导入默认源」只剩一份实现（设置页顶部按钮与「内置源」分组共用）；本地导入（JSON / PY / 本地包）的选文件与反馈逻辑只剩一份（导入弹窗与设置页按钮共用，成功提示文案统一）；删掉 `_loadImportUrl` 里从未被使用的 jsDelivr 探测循环（镜像回退本来就在 `AppHttp.getText` 里）。
- **未删的东西（Phase 4B 核实过）**：`gbk_codec` 与 `charset` 都在用（前者供网络 / JS 蜘蛛解 GBK，后者供字幕解码），两个依赖都保留；`MiSans-Demibold` / `Heavy` 字重文件仍保留在仓库里（有意为之，见 `pubspec.yaml` 注释）；`assets/jvm/shell-real/` 里没有 jar，只有说明文件，无可删。
- **残留直播字样清理（Phase 4B）**：删掉无人调用的 `FileDialogService.liveType`；导入弹窗与首次启动协议不再提直播源（蜘蛛层的 `live()` / `liveContent` 保留，供游戏直播分类用；标题去前缀与源发现里的「直播源」匹配是点播逻辑，保留）。

## [0.1.2] — 2026-12-05

- 内置源精简到 17 个点播源，删除全部直播源与 `live_import_urls`；只留剧集 / 电影 / 综艺。
- 随机闪退修复（8 项）：首启导入错峰、导入后跳过刷新、JAR 预热延后懒启动、聚合搜索并发下调、更新检查指回本仓库、本地中继启动失败不阻塞启动、空列表崩溃修复、镜像订阅去重。
- 包名带版本号：Android 与 Windows 安装包的文件名开始带版本号（`android-v0.1.2-arm64.apk` / `windows-v0.1.2-x64.zip`）。

## [0.1.1] — 2026-12-05

- Lint 修复（`builtin_source_tiles.dart` 的异步 `BuildContext` 使用加 `mounted` 检查）；Windows 与 Android 包重新挂到 Release 上。

## [0.1.0] — 2026-12-05

- 首版：fork 落地，28 个内置源，Windows 与 Android 安装包发布。
