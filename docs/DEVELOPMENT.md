# 开发约定与实现记录

面向改代码的人。用户向的功能说明、下载与免责声明在根目录 [README](../README.md)。

## 架构一句话

`AppState : ChangeNotifier` + `InheritedNotifier` 管全部状态，`shared_preferences` 管全部持久化，
不引入状态管理框架、路由框架与数据库。页面全部是 `StatefulWidget` / `StatelessWidget`，
跨页面取状态一律 `AppScope.of(context)`。

跨平台能力统一拆成三件套：`foo.dart` 做条件导出
（`export 'foo_io.dart' if (dart.library.js_interop) 'foo_web.dart';`），
`foo_io.dart` 是桌面 / 移动实现，`foo_web.dart` 是 Web 桩。新增涉及 `dart:io` 的能力时照此办理。

## 请求链路

```text
AppState ──> SourceService ──> CmsSource        (type 0 / 1 / 4，MovieParser 解析 XML / JSON)
                          ├──> JsSpiderService   (type 3, .js → QuickJS isolate)
                          ├──> NodeCatVodService (.js.md5 → Node 子进程 + NDJSON)
                          ├──> PySpiderService   (type 3, .py → 桌面外置 / Android Chaquopy)
                          ├──> JarSpiderService  (type 3, jar → 桌面 JVM / Android DexClassLoader)
                          └──> KazumiSource      (type 5, 规则源)
```

播放链路：`SourceService.resolvePlay` → `play_result_parser` 归一化 → `AppState.preparePlay`
（判断是否需要中继）→ `LocalRelay` 生成 `http://127.0.0.1:<port>/play?...` → fvp 播放。


## 本地中继

单例 `LocalRelay`，首选 `127.0.0.1:9978`，被占用时换临时端口（生成的中继地址都带真实端口）。

| 路由 | 作用 |
| --- | --- |
| `/play` | 注入 UA / Referer / Cookie，HLS 清单与分片递归改写，可选 m3u8 去广告 |
| `/file` `/pkg` | 中继应用数据目录内的本地文件（本地包源、字幕、封面） |
| `/img` | 图片兜底中继，补豆瓣要求的 `Referer` |
| `/bt/<infohash>/<index>` | 磁力 Range 取流 + piece 门控（512KB 一片） |
| `/ext/<token>/<index>` | 第三方播放器选集：按需解析后 302 到真实播放地址 |
| `/proxy` `/proxy/<port>` | 通用代理；壳内路由（如 `do=hmys`）原样转发给常驻取流 JVM |

两个必须遵守的约束：

1. **请求头与超长地址要换成短 token**（`hk=` / `p=`）。网盘直链 + Cookie + UA + Referer 全塞进 query
   会超过 FFmpeg 的 `MAX_URL_SIZE`（4096），外部 MPV 直接报「URL too long」；内置 fvp 走 Dart 能忍，
   所以只在外部播放器上暴露。
2. **加固壳播放必须让 JVM 常驻**（`SpiderHost --hold`）。壳返回的播放地址指向该 JVM 自己的
   `127.0.0.1:<port>`，一次性进程退出后地址立即失效。
3. **网盘 CDN 有跨度限速**：夸克 / UC / 百度直链发 `bytes=0-` 或超大跨度会被压到约 0.1 MB/s。
   `/play` 对这三类地址把 Range 夹到首段 8MB、续段 32MB；这是能起播的前提，不能删。
   如果直链能初始化但持续低速/缓冲（实测单连接只有 1~2 MB/s），播放页的
   `DriveSlowSwitchPolicy` 会在 8 秒宽限期后采样，连续 4 个样本中至少 3 个 buffering
   且 3 个低于 2.5 MB/s 时，切到壳内 `/chunk` 取流，并从当前进度续播。

## 独立播放器窗口

设置 → 播放 → 「内置播放器独立窗口」打开后，点播不在主界面里压路由，而是用
`desktop_multi_window` 另起一个窗口播放，主界面保持原样可见。
判定只看 `PlayerSettings.effectivePopOutPlayer`（v3.0.0 起就是 `popOutPlayer`
本身；沉浸观影模式已随沉浸版一起删除）。

| 环节 | 实现 |
| --- | --- |
| 判定 | `ui/open_player.dart` 的 `shouldUseStandalonePlayer`：Windows + `effectivePopOutPlayer`；窗口创建失败回落到内嵌播放器，不能点了没反应 |
| 传参 | `services/player/player_window_session.dart` 把详情 / 线路 / 选集 / 首播地址序列化成一个 JSON 文件，文件路径作为窗口 `arguments`（`juju-player:` 前缀） |
| 子窗口启动 | `main.dart` 先按 `multi_window <id> <arg>` 入口参数分流；`player_window_io.dart` 重建一套 AppState / 服务 / 中继（9978 被主窗口占用时换临时端口）后只渲染播放器页 |
| 原生 | `windows/runner/flutter_window.cpp` 在 `DesktopMultiWindowSetWindowCreatedCallback` 里给子引擎注册插件，缺这步子窗口里 fvp / window_manager 都不可用 |
| 回写 | 子窗口写 shared_preferences 后给主窗口发 `closed` / `search`；主窗口 `AppState.reloadUserDataFromStore` 先让 `PortablePrefsStore` 的缓存失效再重读，否则看到的还是旧进度 |

子窗口和主窗口一样是**无边框**的：播放器页自带顶栏（标题 + 返回 + 画面控制），那一行本来就是
拖拽区（`windowDragArea`），边缘缩放由 `windowFrame` 的 Flutter 边缘层接管，所以不要再给子窗口
挂系统标题栏（会白占一行高度，还多出一套和播放器顶栏重复的按钮）。全屏因此也走主窗口同一套
「`setTitleBarStyle(hidden)` + `setFullScreen` → 退出时 `setAsFrameless`」补丁。

### 竖版视频的窗口形态

独立窗口播放时，播放器页拿到视频分辨率后回调 `fitAppWindowToVideo`（`core/platform/window_service_io.dart`）：
竖版视频（高 > 宽）把窗口按视频比例压成竖版并居中，最小尺寸同步换成 `320 × (320/比例)`；
横版视频再把记住的原尺寸/位置还原。只有**视频分辨率变化**才动手，所以同一段视频里用户自己拖出来的尺寸不会被反复覆盖。
尺寸换算靠 `_workAreaSize()`：`screen_retriever` 的 `visibleSize` 与 `window_manager` 的尺寸接口是同一套逻辑像素，
不要再自己乘除 DPI（多除一次会让窗口缩成巴掌大）。小窗模式也按当前视频的横竖来摆。

### 冒烟测试独立窗口

`flutter build windows --release --dart-define=JUJU_TEST_POPOUT=<视频地址或本地 file://>`：
启动 2 秒后自动弹一个独立播放器窗口，用来验证多窗口链路（子引擎插件注册、载荷解析、窗口形态）。
正式构建不带这个 define，`String.fromEnvironment` 取到空串，整段被摇掉，运行时零成本。

## 本地包（ZIP / 目录）的路径改写

`LocalImportService.rewriteLocalPaths` 把订阅里指向包内的相对路径改成 `file://`，
兼容 `./x`、`clan://localhost/<包名>/x`、`assets://`、`pkg://`。

**`ext` 里的 `$` 是分隔符，不是路径字符**。TVBox 生态常见
`"ext": "./config/env.json$闪电"`：脚本自己按 `$` 切开，前半是配置地址、后半是这条
线路的名字（`wanpan.js` 里就是 `const [url, order] = ext.split('$')`）。
`_splitRef` 必须把 `$` 之后的部分当作 `suffix` 保留，否则整串会被当成文件路径
`env.json$闪电` 去找，必然不存在 → 原样退回相对路径 → 脚本请求 404 → 网盘线路全空。

配套的两点：

1. **JS 侧的 `req()` 要能读 `file://`**。脚本拿 ext 后是 `await request(url)`，
   最终走 `__net` → `_handleNet`；curl 不认这个 scheme，所以在 `_handleNet` 里
   先按 `_localFileOf()` 读本地文件（同样要剥掉 `?query` 与 `$suffix`）。
2. **`$` 只在后面确实还有内容时才算分隔符**，避免误伤结尾的单个 `$`。

## WebDAV / 坚果云订阅的凭据（地址内嵌账号密码）

订阅地址常写成 `https://用户名:密码@dav.jianguoyun.com/dav/tvbox/hu/tvbox.json`
（坚果云、Nextcloud、群晖都这么给）。**Dart 的 `HttpClient` 不会把 `Uri.userInfo`
自动转成请求头**，所以只要哪里漏了这一步，服务端就回 401。

实测同一个地址：不带凭据 HTTP 401，带凭据 HTTP 200（正文约 38KB，112 个站点）。

三个必须都带上凭据的入口，改代码时别只修一处：

| 入口 | 位置 | 说明 |
| --- | --- | --- |
| 订阅正文 | `AppHttp._getTextOnce` / `probeText` | 统一走 `AppHttp.authHeadersOf(uri)` |
| jar 下载（桌面） | `JarSpider._downloadJar` | 自建 `HttpClient`，手动 `set('Authorization', …)` |
| jar 下载（Android） | `jar_spider_android.dart` 的 `_download` | 同上 |

两个实现细节：

1. **用户名里的 `%40` 要解码回 `@`**。`Uri.userInfo` 拿到的是编码后的字符串，直接拼
   Basic 串会得到错误凭据。
2. **相对路径解析会继承 userinfo**。`ConfigParser.fixContentPath` 用
   `Uri.resolve` 把 `./custom_spider_cat.jar` 补全成订阅目录下的绝对地址，凭据会
   一起带过来——这正是 jar 下载能成功的前提，别在中间环节把 userinfo 剥掉。

`redactUrl` 本来就只保留 `scheme://host/path`，所以日志与错误提示不会泄露密码。

## 订阅代理规则（`rules[].hosts`）

TVBox 的代理规则：`rules[].hosts` 列出「要由应用代理出去」的域名（支持 `.*workers.dev`
这类正则，非法的正则退回普通包含匹配）。订阅加载时 `AppState._setConfig` 把规则登记到
`services/relay/proxy_rules.dart` 的 `ProxyRules.current`；`AppHttp` 命中后把地址改写成
本机中继 `/proxy?do=proxy&url=…`（额外请求头走 `h=`），由中继带着应用自己的代理设置去取。
中继没起来时规则自动失效，退化为直连。

覆盖范围：所有走 `AppHttp` 的请求（CMS、Dart 侧蜘蛛、封面、字幕接口…）。**不覆盖**
JVM 里的 jar 蜘蛛（自带 OkHttp）与 JS 蜘蛛的 curl 子进程——这两层吃的是系统代理
（`-Dhttp.proxyHost` / 环境变量），桌面端开着全局代理时行为一致。


## 蜘蛛运行时

| 类型 | 实现要点 |
| --- | --- |
| `.js` | QuickJS 在独立 isolate 执行，`req()` 由 curl 子进程提供同步语义；脚本落盘缓存 6 小时，断网回退旧缓存。超时**不能**用 `Isolate.immediate` 强杀（会把原生 runtime 拆掉，之后 native 代码访问已释放内存 → `quickjs_c_bridge.dll` 里 c0000409 闪退），要用 `beforeNextEvent` 等当前原生调用回到事件循环后再终止 |
| `.js.md5` 猫源 | 在订阅入口填写可信的 CatVodOpen / CatPaw 地址。按原始脚本字节核对摘要，通过后启动 Node。Dart 通过标准输入输出发送 NDJSON，宿主在本机回环端口读取 `/config`（404 或 405 时尝试 `/full-config`），再调用各站点的 `/spider/` 接口。桌面端可使用随包或本机安装的 Node，Android 使用 APK 内的 ARM64 Node。摘要仅用于检查文件一致性，无法证明来源可信 |
| `.py` | Windows / macOS：发布包内置 Python 3.11 与 requests/lxml 等依赖，安装目录可写时直连随包目录、否则复制到用户目录，`assets/python_runner/runner.py` 是桥；Android：Chaquopy 内置 CPython 3.12，进程内跑同一份 runner（见下） |
| `jar` / DEX | 桌面：随包 JRE 17 + dex2jar，若含 `classes.dex` 先转换，再反射调用 `stubs.jar` 里的 `SpiderRunner`；Android：ART / DexClassLoader，不需要 JRE。dex2jar 对 R8「去掉构造器」的 `NEW` 误译由 `DexJarRepair` 修正 |
| 加固壳 | Windows / macOS：首次用 unidbg ARM 桥解包，缓存到 `jvm_cache/payloads/<jar>/`；之后用 shell-shim（纯 Java 影子 `DexNative`）加载缓存，不再启动模拟器 |

### Android 的 Python 运行时（Chaquopy）

Android 10（API 29）起，targetSdk ≥ 29 的应用不能 `exec()` 应用数据目录里的文件
（Termux 为此长期停在 targetSdk 28），所以 Windows 的「复制内置 python.exe 再
`Process.run`」在 Android 上必然失败。Android 端改为 Chaquopy：

- CPython 3.12 与 pip 依赖在构建期打进 APK（`android/app/build.gradle.kts` 的
  `chaquopy` 块），运行时不下载；
- `PythonHostPlugin.kt` 通过 MethodChannel `com.juju.player/python` 在应用进程内
  调用 `runner.py` 的 `inproc_*` 入口，信封格式与桌面进程版一致；
- `PyRuntime` 在 Android 上只负责把 `runner.py` / `base/spider.py` 落到
  应用私有目录 `python/android`，`installed()` 恒为 true；
- **只支持 64 位 ABI**：Python 3.12 没有 armeabi-v7a。Gradle 按 Flutter 的
  `target-platform` 只保留 arm64-v8a / x86_64，显式指定 `android-arm` 会构建失败；
- 构建机需要 Python 3.12（Chaquopy 的 `buildPython` 要求同主次版本），CI 已配置。

进程内模式的两个限制，改代码时不要假设桌面端那套隔离仍然存在：

1. Python 段错误会带崩整个 App（桌面端是独立进程，最多失败一次调用）；
2. 调用超时只能让 Dart 侧先返回，Python 线程本身没有安全的强杀手段。
   `_PyHost` 在 Android 上的实现只是让 Python 丢弃实例并尽量调 `destroy()`。

jar 系蜘蛛**不读 `ext` 里的网盘凭据**，必须由应用主动落盘到固定位置（`.quarkcookie`、prefs 种子、Pizazz、`Cloud-drive.txt`、`TVBox/*.txt`），缺一个就会显示「还没有配置夸克 Cookie」。

## 网盘 / 站点凭据（`driveAccounts`）

五家凭据统一存在 `juju.driveAccounts`，`AppState._syncDriveTokens` 把 Cookie 注入
`driveTokens`（provider 名即蜘蛛 `ext` 键名），`SpiderEnv.sync` 再落盘成各蜘蛛家族期望的文件：

| provider | 登录方式 | 落盘通道 | 缺凭据的后果 |
| --- | --- | --- | --- |
| `quark` / `uc` / `baidu` | 网页扫码（WebView2） | 四条通道全写 | 蜘蛛报「还没有配置 XX Cookie」，取不到流 |
| `115` | 手动粘贴 `UID` / `CID` / `SEID` | `.115cookie`、`Wex_115_cookie` 种子、`TVBox/115.txt` | `api.115.com` 判登录失败，播放地址为空 |
| `bili` | 手动粘贴 `SESSDATA` | 仅 `TVBox/bili_cookie.txt`（订阅里 `cookie` 就指向这个中继地址） | **仍可播 360P / 480P**，只是没有高清 / 大会员画质 |

三条容易踩的约束：

1. **`bili` 是可选增强**（`AppState.isOptionalDriveProvider`）。它不能弹登录窗、不能拦播放、
   不能因为 `guest` 标记就被 `_syncDriveTokens` 丢掉 —— 没 Cookie 也能取到低画质 `durl`，
   B 站 CDN 只要求 Referer（中继的 `/play` 已经补了 `https://www.bilibili.com/`）。
2. **`TVBox/*.txt` 解绑时写空文件**，不能删：中继对缺失文件回 404 + 正文「文件不存在」，
   蜘蛛不校验状态码，会把那段中文当 Cookie 拼进请求头，比空 Cookie 更糟。
3. **`115` 与 `quark` / `uc` / `baidu` 一样是硬门槛**：确认访客态后要从 `driveTokens` 里过滤掉，
   否则蜘蛛拿半个会话去取流只回空数据。

## 网盘免登录直链（游客态，默认关）

设置页「网盘免登录直链」开关（`PlayerSettings.driveGuestLinks`，默认关）。开启后，
没绑夸克 / UC 账号、或账号链路解链失败时，改用**游客态**取链：全程不带任何 Cookie，
只读分享、不转存、不写用户网盘。实现：`lib/services/drive/quark_guest.dart` /
`uc_guest.dart`（公共件 `drive_guest.dart`），接线在 `JarSpiderService.resolveGuestDrivePlay`、
中继 `do=pan`；fork 未合入上游的推送功能，推送面板相关部分已剔除，开关放在
设置页「网盘账户」区（fork 无功能页）。

| 环节 | 夸克 | UC |
| --- | --- | --- |
| token / detail | `drive-pc.quark.cn`（`pr=ucpro&fr=pc`，浏览器 UA） | `pc-api.uc.cn`（`pr=UCBrowser&fr=pc`，UC 客户端 UA） |
| 直链 | `drive.quark.cn` 的 `share/sharepage/rich_text/preview`（`fr=h5`，Referer/Origin `vt.quark.cn`，`x-clouddrive-st: null`）；失败回退三组 `video/preview` | `file/download?pr=UCBrowser&fr=wechat`（字段 `fids_token`）；失败回退 `fr=pc` 与 `fid_token_list` |
| 播放头 | 游客 UA，**不带 Cookie、不带 Referer** | UC 客户端 UA + `Referer: https://drive.uc.cn/`，**不带 Cookie** |

不能退回的约束：

1. **播放请求头绝不能带账号 Cookie**。中继靠 `playUrl(guest: true)` 打的 `ng=1`
   标记跳过 provider Cookie 注入与播放期 Cookie 会话；`PlayResult.guest` 一路传到
   `AppState.preparePlay`。漏掉任何一环，CDN 直接 403。
2. **游客直链只做兜底**。已绑账号时夸克仍优先走蜘蛛多线程 `/chunk` 代理；
   只有「没绑账号」或「账号解链失败」才试游客。
3. **失败要进会话级负缓存**（`_guestDriveDead`）：游客接口无 SLA，同一份分享参数
   失败一次后再打只会再失败一次。
4. **游客直链限速更狠**（单连接可能只有 100KB/s 级），中继 Range 夹取仍按 host 生效；
   大文件缓冲严重属预期，不是 bug。
5. 游客接口无保障（可能改签名、失效、限频），所以默认关闭、不做自动回退。
   单测：`test/drive_guest_test.dart`（假传输层覆盖 token/detail/直链/回退/护栏）。

## 底部导航与追片分页

v3.0.0 起底部只剩 3 个 Tab（搜索 / 追片 / 设置）：搜索与片库合为一个 Tab，
「功能」页整体删除（一起看 / 接收设备流转 / 内容过滤的入口随之删除），
沉浸外壳（`ImmersiveShell`）也已删除，只剩常规外壳 `AppShell`。
宽屏（≥ 900dp）改用左侧栏导航，同一套 Tab。

| Tab | 说明 |
| --- | --- |
| 搜索 | 搜索框在上，片库浏览内容在下；源与站点两行分组行可切换 |
| 追片 | 由原来的「历史」与「收藏」两个 Tab 合并而成，页内用 `LibraryTab` 分两页（见下） |

### 追片（在追 + 收藏）

两者本来就是同一件事的两面（看过的 / 想看的），拆成两个 Tab 只是让底部横条多一格。
合并后：

- `lib/ui/widgets/library_tabs.dart` 的 `LibraryTab` 枚举统一两个分页的顺序与文案；
- `LibraryPage` 用 iOS 分段控件 `LibrarySegmentedTabs`（带数量），分页为「在追 / 收藏」；
- 两个分页（history 与 favorites）都有 `embedded` 参数：作为分页
  嵌入时**不再画自己的大标题**，也**不再加自己的 gutter / contentTop** —— 外层已经
  加过一次，重复会把窄屏内容挤出边界（实测 390px 宽溢出 8~9px）；
- 窄屏（< 720）标题与胶囊分两行，胶囊区可横向滚动；宽屏同一行且胶囊区用
  `Expanded` 兜底，窗口被拖窄也不会溢出。

### 接收设备流转

与播放器里的「流转」方向相反：那个是**推送**（要有正在播的那一集，所以在播放器里），
这里是**接收**（只需要一个局域网端点）。在「功能」页显式开关，默认关闭。

```
FlowReceiver（启动时全局安装，走 appNavigatorKey）
  ← LanServer 的 /flow 端点（常驻）
  ← LanDiscovery 被动应答 probe（只应答，不广播）
```

两个坑：

1. **`LanDiscovery.listenOnly()` 不能顺手起 probeNow 定时器**。那样会把「被动就绪」
   变成应用一启动就每 5 秒往 255.255.255.255 常驻广播，与「本机点流转前不会有任何
   外发流量」直接矛盾。
2. **`stopLanSyncServer()` 必须一并 `lanDiscovery.close()`**。只停 HTTP 不停 UDP 时，
   本机会继续应答别人的 probe 并报出一个已关闭的端口，推送方连过来必然超时。

## 设置页折叠规范

设置页里的**每个父分类都必须可折叠**：一律用 `_Section(collapsible: true, initiallyExpanded: false, summary: ...)`
（这两个参数默认值已是「可折叠 + 默认收起」），标题栏 `trailing` 放数量或当前值，`summary` 放收起时的一行摘要。

新增父分类时照此办理，不要留常驻展开的区块：设置页是长列表，任何一块展开都会把其他分类挤出屏幕。
没有合适摘要时至少保留 `trailing` 的计数 / 状态。**唯一例外是「关于」**（`collapsible: false`）。

四个分页与分页下的父分类（新增设置项请放进最贴近的那一类，别再往大类里追加）：

| 分页 | 父分类 |
| --- | --- |
| 内容与订阅 | 内置源 / 订阅配置 / 站点 / 导入诊断 / 源审计 / 源健康 |
| 播放与外观 | 外观 / 界面与首页 / 播放行为 / 解码内核 / 缓冲与缓存 / 画面与播放器 / 下载与网盘 / 协同与媒体 / 网络 / 字幕与弹幕 / 运行时组件 / 性能 |
| 网盘与数据 | 网盘账户 / WebDAV / 数据（备份、清理、运行日志） |
| 安全与关于 | 隐私与快捷键（老板键） / 关于 |

大分组的实现位置：`settings_page.dart` 只留页面骨架与分页；「订阅配置」分组在 `settings/import_section.dart`、「数据（备份）」分组在 `settings/backup_section.dart`（都是 `part` 文件，与主文件同一 library）。新增分组时优先放新 part 文件，别再往主文件里堆。

> 内容过滤**不在设置页**：它是「一次设置、长期生效、状态要一眼可见」的功能，
> 已移到独立的「功能」页（见下面「功能页」一节）。

### 检查更新

启动后 `UpdateGate` 会请求 GitHub 的 `/releases/latest`，只有远端版本高于
`kAppVersion`（`lib/core/app_version.dart`，与 `pubspec.yaml` 的 `version` 保持一致，
有测试守护）才弹窗，两个按钮分别是【下载】（按当前平台精确挑选 Release 资产：安卓
选 `JuJu-android-v<版本>-arm64.apk`，Windows 选 `JuJu-windows-v<版本>-x64.zip`，
macOS 选 `JuJu-macos-v<版本>-arm64.zip`；没有匹配资产就打开发布页，绝不回退下载其他平台的包）
与【稍后提醒】（什么都不持久化，所以下次启动还会再弹）。更新只走 GitHub Releases，
没有网盘下载入口。安卓下载完成后按钮变为【安装更新】，通过 `FileProvider` 调起系统安装器；
首次安装未知来源应用时会先打开系统授权页。
仓库没有 release 时会退回 release 列表、再退回 tag，且只认版本形状的 tag（`v2.0.0`）。

要真正触发提示：在 GitHub 上发布一个 tag 高于当前版本的 release（例如 `v2.0.1`）
并填好更新说明即可。调试弹窗可以用
`flutter build windows --release --dart-define=JUJU_UPDATE_REPO=microsoft/vscode`
把检查指向别的仓库，不传时用本仓库（常量会被 tree-shake）。

## 窗口行为与平台边界

- Windows 使用自绘无边框标题栏，提供最小化、最大化/还原和关闭；详情页与播放器的最小化按钮只在 Windows 常规模式显示，全屏播放器不显示。
- macOS 保留系统标题栏，不绘制 Flutter 的最小化/最大化/关闭按钮；窗口关闭仍由 `window_manager` 拦截并走统一退出清理。
- 播放器睡眠定时只在 Android 显示，Windows、macOS 均无入口。

## Windows 渲染与内存

`windows/runner/main.cpp` 关闭了 Impeller（`flutter::ImpellerSwitch::Disabled`，回退 Skia）。
Flutter 3.47 在 Windows 默认走 Impeller OpenGLESSDF 后端，本项目的圆角、渐变与光晕界面在该后端下
会保留大量整窗尺寸的离屏缓冲，空载提交内存实测 600MB 以上（峰值约 1.4GB）；回退 Skia 后同一界面
空载约 140MB、详情页约 150MB、播放（含 JVM 取流）约 240MB。

图片解码同时收敛：`imageCache` 上限 48MB / 220 张（`main.dart`），海报 `cacheWidth: 320`、
详情背景 960、收藏封面 200 / 128。首页背景只用一层对角渐变，用 `CustomPainter`
（`AppBackdropPainter`）画在内容之下的同一绘制层，不用溢出视口的 `Stack`。

## 精简变体（JUJU_LITE）——已删除

TV 风味（Gradle `tv` flavor + `main_tv.dart` 入口 + TV 精简包）在 v2.0.0
重构时随直播功能一起移除；剩下的编译期开关 `lib/core/app_variant.dart`
（`kJuJuLite = bool.fromEnvironment('JUJU_LITE')`）与沉浸观影界面在
v3.0.0 第二次重构时一并删除。只剩一个常规版，不再有精简变体。

## 安卓视频输出：SurfaceView（不要回退纹理）

点播（`player_page.dart`）与直播（`live_player_page.dart`）在安卓上都用
`VideoViewType.platformView` 创建控制器，视频由 **SurfaceView** 输出；
fvp 与官方 ExoPlayer 实现都支持这个 viewType。

原因：默认的纹理模式（`textureView`）要把每一帧经 ImageReader 拷进 Flutter 的
GPU 管线，与 UI 合成不同步 —— 帧率被 UI 渲染拖低，画面还会撕裂。SurfaceView 有
独立显示层，由 SurfaceFlinger 按屏幕刷新直接合成，帧率与显示同步、不撕裂。

两条不能退回的约束：

1. **不要为了「兼容」改回纹理**。fvp 侧要求 SurfaceView 走混合合成
   （`initExpensiveAndroidView`），位置与层级它已经处理好了；改回纹理等于把
   掉帧与撕裂一起带回来。
2. **视频外面不要长期套变换层**。全屏过渡的 `Transform.scale` 只在动画进行中
   （`_fsAnim.value < 1`）才包，静止时 scale 恒为 1.0 直接透传 —— 平台视图被
   套变换会多一层 mutator。

## Android APK 体积

1.2.0 的 arm64 发布包约 97 MB，主要构成（压缩后）：

| 内容 | 大小 | 备注 |
| --- | ---: | --- |
| `lib/arm64-v8a/*` | ~42 MB | `libapp` / `libflutter` / `libffmpeg` / `libmdk` 等 |
| `lib/armeabi-v7a/*` + `lib/x86_64/*` | ~25 MB | **不应出现**：Flutter 默认 abiFilters 把插件自带的多 ABI `.so` 一起打进来 |
| `assets/fonts` | ~26 MB | 5 个 MiSans 字重，每个压缩后约 5.2 MB |

两条约束，改动前先看：

1. **Android 只发 64 位 arm64**。`android/app/build.gradle.kts` 按 Flutter 的
   `target-platform` 清空并重设 `ndk.abiFilters`；CI 会断言 APK 的 `lib/` 下
   没有 `armeabi-v7a` / `x86_64`，出现即失败。新增原生插件后如果体积突然变大，
   先检查它是否又带进了别的 ABI。
2. **MiSans 只随包 400 / 500 / 700 三个字重**。Demibold / Heavy 文件仍在
   `assets/fonts/`，但不在 `pubspec.yaml` 的 fonts 列表里；需要时再加回去，
   每个字重约 +5.2 MB（压缩后）。600 / 800 的样式由 Flutter 匹配到最近字重。

Windows 专用的 `assets/jvm/`、`assets/aria2/aria2c.exe`、
`assets/python_runner/windows-ca.pem` 在 Android 上没有读取者；本地构建若把
`aria2c.exe` 放进了 assets，会额外占约 5.4 MB。发布 CI 不包含这些文件。

### 参考 FongMi/TV 的运行时模块

FongMi/TV 的主 APK 用 `splits.abi` 只出 arm64 / armv7，并通过
`AbiApkPackaging` 把 `libmpv` / `libplayer` / `libnode` /
`libquickjs-wrapper` 等从主包排除；Python、Node.js、QuickJS、Thunder、mpv
各自打成独立运行时 APK（`com.fongmi.runtime.*`），主 APK 从 catalog 下载、
安装后用 `DexClassLoader` + `System.load` 加载。它的 Python 运行时 APK
arm64 约 39 MB，按需下载。

如果以后要再把 Python 或 fvp/mpv 这类大运行时移出主包，照这个方向做：
主 APK 只保留 Java/接口与下载/安装器，运行时 APK 用同签名、独立
versionCode，并校验 ABI、SHA-256 与签名。

## 支持库与更新下载线路

GitHub 资产统一走 `https://gh-proxy.com/`（`ghProxyUrl` / `ghProxyCandidates`），
直连只作最后兜底；非 GitHub 镜像（华为云 / 清华 / PyPI / Maven）保持原样。
覆盖 MPV 整合包、标题字体、GitHub API 更新检查与更新包下载。
Windows 发布包的 JRE / dex2jar / Maven 宿主库 / Python 依赖 / Node / unidbg 均由
`tool/prepare_windows_runtimes.ps1` 在构建期放入 `runtime/`。安装目录可写时应用
直连 `runtime/`（shims / runner / 依赖也写在那里），准备完成后清理 userdata 旧副本；
安装目录只读时回落复制到 userdata。两条路都不测速、不联网；下载逻辑仅保留给损坏包
或旧版本安装。macOS 的
`tool/prepare_macos_runtimes.sh` 已实现，但 macOS 不在发布 CI 构建范围内，详见下节。

### Windows 蜘蛛兼容层发布

Windows 打包前运行 `tool/prepare_windows_runtimes.ps1`，脚本会调用
`tool/build_windows_jvm_shims.ps1`，每次从当前 `assets/jvm/src/` 用 Java 17
重新生成 `assets/jvm/` 下的四个兼容层 JAR（即使运行时已经缓存）。

| JAR | 要更新的类 |
|---|---|
| `spider-host.jar` | 蜘蛛宿主、播放请求处理和 Windows 凭据桥 |
| `stubs.jar` | Android UI stub、桌面布局兼容类型和 `UiBridge` / `ViewTree`。保留仓库仅以类文件提供的其他 stub |
| `prefs-shim.jar` | `SharedPreferences` 及其内部类。此 JAR 在 classpath 中优先于 `stubs.jar` |
| `shell-shim.jar` | `DexNative` 及其内部类 |

布局兼容签名已在 Android stub 源码中提供，编译时一并生成。打包时保留
`stubs.jar` 原有的 `SharedPreferences` 类和内部类。

脚本随后把四个 JAR 从 `assets/jvm/` 同步到 `runtime/shims/`，再执行 Flutter 构建。
发布包须把这一份 `runtime/` 复制到 `Liuguang.exe` 旁。CI 在 ZIP 上传之前调用
`tool/verify_windows_jvm_shims.ps1 -Zip <发布包.zip>`，核对 ZIP 中 `runtime/shims/`
和 `data/flutter_assets/assets/jvm/` 两处的四个 JAR 与新生成的资产的 SHA-256。
注意重建只发生在 Windows 打包：Android 仍用仓库提交版 jar，改 `assets/jvm/src/`
后仍须提交重编的 jar 并 bump `_shimsRev`，否则双端字节会悄悄分叉（校验器只查
ZIP 内部一致，查不出 Android 侧陈旧）。
验证旧安装时，也要检查 exe 旁实际加载的 `runtime/shims/` 与新 JAR 内容一致。

Windows JAR 线路匹配夸克、夸父或 UC「优汐智」，且当前窗口已注册扫码入口时，
宿主允许蜘蛛保留自己的授权判断。其他线路继续按上游的登录闸门与普通取流超时执行。

Yaozhi MPV：设置项初始化时静默请求 latest release，只有已安装且远端数字版本更高
时才显示「更新」按钮；不弹窗、不强制、不在启动时提醒。更新先下载/解压到
`mpv-yaozhi.new`，全部成功后才替换旧目录，失败保留旧版本。

## macOS arm64 运行时支持（不在发布 CI 构建范围内）

macOS 的运行时加载层和准备脚本已经接入，但 macOS 目标不在发布 CI 构建范围内（`.github/workflows/build-macos.yml` 已删除）。因此目前没有正式 macOS 包，文档和发布说明不能宣称已内置 JRE、Python、Node.js、dex2jar、unidbg 与 aria2。

已实现的准备目标：

| 组件 | macOS 产物 | 目标位置 |
| --- | --- | --- |
| JRE 17 | Temurin 17.0.21.1 aarch64 JRE，保留 `legal/` | `Contents/Resources/runtime/jre` |
| dex2jar | 平台无关的 `dex-tools-v2.4.jar` 与依赖 jar | `Contents/Resources/runtime/d2j` |
| JVM 宿主库 | 9 个 Maven jar | `Contents/Resources/runtime/libs` |
| Python 3.11 | python-build-standalone 3.11.18 arm64 + 16 个依赖 | `Contents/Resources/runtime/python` |
| Node.js 22 | 官方 darwin-arm64 `bin/node` 与 `LICENSE` | `Contents/Resources/runtime/node` |
| unidbg | 18 个 Maven jar；native 库确认包含 `natives/osx_arm64` | `Contents/Resources/runtime/unidbg` |
| aria2 | arm64 `aria2c` 与所需动态库、许可 | `Contents/Resources/runtime/aria2` |

已实现约束：

1. `tool/prepare_macos_runtimes.sh` 只在 Darwin + arm64 上运行，归档下载校验 SHA-256；Maven jar 校验镜像提供的 `.sha1`。
2. `BundledRuntime` 在 macOS 同时查找 `<exe>/runtime` 与 `<app>/Contents/Resources/runtime`，复制时保留 Unix 可执行位。
3. QuickJS 的同步 HTTP 在 Windows 用 `curl.exe`，macOS 用系统 `/usr/bin/curl`。
4. Release 与 DebugProfile entitlements 已开启 `allow-jit` 与 `disable-library-validation`。

要恢复 macOS 发布需补齐：

1. 在 arm64 runner 执行准备脚本，并把 `runtime/` 复制进 `.app`。
2. 删除 Flutter 资源里的 `assets/aria2`（Windows exe）、`assets/node_runtime`（Android Node 授权）和 `assets/python_runner/windows-ca.pem`；`assets/jvm` 的 shim jar 保留。
3. 对所有随包 Mach-O 断言 arm64，冒烟执行 `java -version`、Python import、`node --version`、`aria2c --version`，并确认 aria2 不再引用 `/opt/homebrew`。
4. 修改嵌套二进制后重新 ad-hoc 签名并执行 `codesign --verify --deep --strict`；当前仓库没有 Developer ID / 公证 secret，不冒充已公证包。

## Windows 发布包的 VC++ 运行库

`windows/runner/CMakeLists.txt` 在构建后把 `msvcp140.dll` / `vcruntime140.dll` /
`vcruntime140_1.dll` 复制到 exe 同目录。来源优先取编译器对应的
`VC/Redist/MSVC/<版本>/x64/Microsoft.VC*.CRT`，缺失时回退到工具集自带的
`bin/Hostx64/x64`；不要从 JRE 目录取旧版 `msvcp140.dll`。

Flutter 与各插件 DLL 都以 `/MD` 链接。用户机没装 vc_redist 时，缺这三个 DLL 会在
窗口创建前直接闪退；Windows 优先从 exe 目录加载，所以随包放一份即可，不需要管理员安装。
CI 的打包步骤会断言这三个文件存在，缺失直接失败。

## Windows 关窗退出

关窗分两步：Dart 侧 `window_manager` 拦下关闭消息（`setPreventClose(true)`），先跑
`registerAppShutdown` 注册的收尾（结束常驻取流 JVM），再发 `WM_QUIT`；runner 退出消息循环后
**先销毁窗口**（让 `WM_DESTROY` 在视图还挂着时释放引擎），然后 `TerminateProcess` 直接结束进程。

这两处顺序不能省：窗口晚于 `FlutterViewController` 成员销毁，退出会在 `flutter_windows.dll` 里踩空；
不跳过静态析构 / `DllMain` 卸载，WebView2（`coremessaging.dll`）会 fail-fast。任何一次崩溃都会被
Windows 错误报告留下进程快照克隆，表现为任务管理器里一堆 0 线程的 `JuJu.exe`，既关不掉也锁住 `build` 目录。

## 便携数据目录：原子写与迁移安全

`lib/core/platform/portable_app_data_io.dart`。「重启后 userdata 全部消失」这个
故障由三个缺陷叠加造成，改动时不要退回任何一条：

1. **写入必须原子**（`PortablePrefsStore._save`）。先写 `shared_preferences.json.tmp`
   再 rename 覆盖。直接 `writeAsString` 覆盖时，进程若在写一半被强杀（关窗最终
   走 `TerminateProcess`，见 runner），文件会被截断成 0 字节，下次启动读到空内容
   → 订阅 / 收藏 / 历史 / 登录态全部"消失"。
2. **读不到主文件时从 `.tmp` 恢复**（`_load`）。进程在 rename 前被杀会留下完整的
   `.tmp`，里面才是最新数据；恢复成功后立刻落成正式文件。注意：主文件**正常**时
   绝不能读 `.tmp`，那可能是上一次的陈旧内容。
3. **迁移不删已有数据的目录**（`_moveInto`）。旧实现里 `to.listSync().isEmpty`
   就 `to.delete(recursive: true)` 再 rename —— 只要迁移中途任一步失败（跨盘、
   杀软锁文件、进程被杀），用户看到的就是整个 userdata 消失。现在只允许 rename
   到**不存在**的目标，已存在则走逐文件合并复制。

## 退出清理不能卡死

「卡死闪退」的根因是退出链路上有**无超时的等待**。日志停在
`[app] 开始退出清理` 之后没有任何输出，就是清理没走完进程就被终止了。

三条约束：

- `SpiderHost.killNow()` / `JarServeHost.killNow()` 里 `StreamSubscription.cancel()`
  **必须带超时**：JVM 被 kill 后管道仍可能挂着未读完的数据，无超时的 cancel 会
  永远等下去。
- `main.dart` 的 `appShutdown` 每一步都独立 `timeout(3s)`，任何一步卡住都不能
  拖住整个退出。
- `registerAppShutdown` 用 `finally` 保证日志一定落盘，并额外写一行
  `退出清理完成`——有这一行才说明退出流程真的走通了，排查时直接看它。

## 数据存储

全部 `shared_preferences`，键前缀 `juju.`（键名集中在 `lib/services/local_store.dart`）：

| 键 | 内容 |
| --- | --- |
| `juju.profiles` / `activeProfile` / `activeSite` | 订阅档案与当前站点 |
| `juju.themeMode` / `accentIndex` / `navBarSize` / `homeColumns` / `homeBrowseMode` | 外观与首页布局 |
| `juju.favorites` / `history` / `searchHistory` / `skipSegments` | 收藏、历史、搜索历史、跳过片头片尾 |
| `juju.historyTombstones` | 历史墓碑（见「历史墓碑」一节） |
| `juju.sourceSpeed` | 源搜索耗时档案（见「搜索耗时档案」一节） |
| `juju.playerSettings` / `danmakuSettings` / `contentFilter` | 播放、弹幕、内容过滤设置（键名不变；内容过滤的入口在「功能」页） |
| `juju.driveAccounts` / `xunleiAccount` / `davServers` / `proxy` | 网盘 Cookie（DPAPI 加密）、迅雷、WebDAV 与代理 |
| `juju.assrtToken` | assrt 字幕 token（DPAPI 加密） |
| `juju.customSubtitleApis` / `movieQuotes` / `eulaAccepted` / `windowSize` | 字幕 API、台词缓存、协议标记、窗口尺寸 |

网盘 Cookie、迅雷 Token、WebDAV 密码、代理认证与 assrt token 统一经
`lib/core/platform/credential_vault.dart` 加密后落盘：Windows 走 DPAPI
（`dpapi1:` 前缀，绑定当前 Windows 用户），其他平台 / DPAPI 不可用时退化为
`plain1:` + base64。旧版本明文数据可直接读取，下一次保存自动转为密文。
**DPAPI 密文不能跨电脑 / 跨用户解密**：换机后表现为「未登录」，重新登录即可；
备份导出文件仍是明文，导入后重新加密。

数据目录默认**软件安装目录下的 `userdata`**（`lib/core/platform/portable_app_data_io.dart`，
绿色版可直接搬走），不可写时回落到系统默认应用数据目录。Windows 版自带一个
`shared_preferences` 文件存储实现（`PortablePrefsStore`），因为官方实现固定读 `PathProviderWindows()`，
不跟随 `PathProviderPlatform.instance`。

## 历史墓碑（同步不复活）

观看历史除了正文，还维护一份墓碑（`lib/services/sync/history_sync.dart`）：

- `removeHistory` 写 `<16 位零填充毫秒>|<eventId>` 形式的删除版本；
- `clearHistory` 写全局清空版本，版本早于它的历史一律不再接受；
- 备份导出 / 导入都带上墓碑，导入时与本地墓碑取并集再过滤正文。

没有这层，两个真实问题会冒出来：删除的条目被另一份较旧快照带回来；清空之后再
导入旧备份，历史又满了。多窗口（独立播放器窗口）与未来的局域网同步都要经过
`AppState.mergeExternalHistory`，**不要绕开它直接写 `history`**。

版本号是零填充的字符串，所以字典序 == 时间序；同一毫秒由 eventId 的字典序破平，
各端结果一致。合并前一律按版本升序应用，因此「旧数据后到」与「先到」结果相同。

## 蜘蛛调试口（默认关闭）

`--dart-define=JUJU_SPIDER_DEBUG=true` 构建时，中继会挂上 `/debug/spider`：

```text
POST   /debug/spider/session                     → {session}
POST   /debug/spider?session=<id>  {method,args,timeout}
GET    /debug/spider?session=<id>                → 快照
POST   /debug/spider/cancel?session=<id>
DELETE /debug/spider?session=<id>
```

`method` 只接受 `home / category / detail / search / live / play` 白名单；会话
15 分钟空闲过期、最多 8 个；超时由独立 deadline 终结，旧代际的结果会被丢弃。

安全约束（这个口能执行任意蜘蛛脚本，**不要为了图方便默认打开**）：

1. 默认关闭，关闭时一律 403；关闭开关会让已有会话立即失效。
2. 跨站请求会被拒绝，但注意 **HTTPS 页面发往 `127.0.0.1` 的跨站请求拦不住**
   （目标被当作 potentially trustworthy origin，浏览器不发 `Origin` 也不走混合
   内容检查）。真正的边界是「默认关闭 + 只在本机使用」，不能只靠同源校验。
3. 不落盘任何脚本内容，进程退出即失效。

`requests` 只记录走 `AppHttp` 的请求（CMS 与 Dart 侧 JS / PY）；jar 蜘蛛走 JVM 内的
OkHttp、JS 蜘蛛的 `req()` 走 curl 子进程，这两条路径看不到。

## JAR 源启动预热

`lib/services/jar_spider/warmup_plan.dart` + `JarSpiderService.warmUpSite`。

JAR 源的**首次**调用要复制随包 JRE、做 jar→dex 转换、起 JVM、蜘蛛 `init()` 解挑战，
几十秒起步。用户点搜索才开始，第一批结果注定慢——这是「第一次搜索特别慢」的
主因，耗时档案（见上节）也救不了，因为那时还没有档案。

启动 3 秒后（避开窗口创建 / 配置解析 / 封面加载）串行预热最多 3 个源：

- **只预热 JAR 源**：`.js` / `.py` 走别的运行时，预热没有收益；
- **只预热参与搜索的源**：用户关掉的源不该占启动开销；
- **按实测耗时升序**：先预热快的，收益最直接；
- **串行**：同时拉多只 JVM 会互相抢 CPU 与磁盘，反而更慢；
- **`runtimeReady == false` 时整段跳过**：不静默复制或下载几十 MB 运行时。

`warmUpSite` 的三个契约：绝不抛错（失败让真正搜索时重试）、不写健康度（不代表
用户可见的失败）、按 `key+jar+api` 幂等（同一源只预热一次，失败会解绑以便重试）。

## 蜘蛛失败归因

`lib/services/jar_spider/spider_failure.dart`。

原来所有蜘蛛失败都收敛成 `SourceException(message)`，界面上是一段英文或堆栈，
用户分不清该做什么。现在按文本归到六类并给出下一步：

| 类别 | 典型原因 | 提示方向 |
| --- | --- | --- |
| `runtimeMissing` | 随包 JRE / Python / 加固壳支持不可用或损坏 | 重新安装应用恢复随包组件 |
| `runtimeInstalling` | 正在复制 / 准备随包运行时 | 等完成即可 |
| `sourceBroken` | HTTP 4xx/5xx、脚本语法错、蜘蛛抛错 | 换源 |
| `network` | 超时、连接失败、证书 | 检查网络与代理 |
| `needsExt` | 站点缺 ext | 补 ext |
| `unknown` | 无法归因 | 对该源单独体检 |

判定**只看文本、不改控制流**：归因失败退回 `unknown`，绝不因为判定不准改变原有
错误处理。完整原文仍写入日志。判定顺序有意义——「下载运行时超时」会同时命中
运行时与网络两组关键词，必须先判运行时，否则用户会去查网络。

## 沉浸模式的大屏操作（D-pad / 焦点）——已删除

沉浸观影界面（`lib/ui/immersive/`，含焦点记忆 `focus_memory.dart` 与
`ImmersiveCard`）在 v3.0.0 第二次重构时随沉浸版一起删除；常规版没有
遥控器 / D-pad 导航需求，本节原内容不再适用。

「追片」分页与「功能」页（卡片状态、窄屏不溢出）、设备发现的被动就绪语义。

不覆盖：真实源站网络、真实 QuickJS / Python / JVM / unidbg / fvp 解码的端到端调用，以及跨平台视觉黄金图。仓库已有 widget 测试（设置页等），Android 另有 JVM 单元测试覆盖广告文本匹配、存储权限声明和网盘登录闸门。

Phase 4A 补的用例：`ConfigParser.parseAsync` 与 `parse` 一致（200 站点）、多仓探测、平板断点与列数、搜索 All 计数与过滤（上游 #46）、JAR 超时只取消当站搜索、内存水位限流、文件夹源端到端搜索、中继 `do=pan` 缺 shareId 报 400、代理 CONNECT 隧道断一侧后继续服务、备份导出回环。

## CI 与发布

| 工作流 | 触发 | 做什么 |
| --- | --- | --- |
| `.github/workflows/build.yml` | push 到 `mod` / `main`、PR、release published、手动 | `analyze + test`（`flutter analyze` 阻塞；`dart format` 检查；`flutter test` 最多重试 3 次）与 Windows release 包 |
| `.github/workflows/build-android.yml` | release published、手动 | Android arm64 APK：签名校验、只含 arm64 库、Node / Python 运行时、R8 宿主类检查、16KB 对齐 |
| `.github/workflows/release-tag.yml` | push tag `v*` | 用 `RELEASE_PAT` 建 Release（见下），触发上面两个构建 |

版本号唯一来源是 `pubspec.yaml`（当前 `2.0.0+19`，`kAppVersion` 与之保持一致，有测试守护）：Windows zip 与 Android APK 的文件名、Actions artifact 名都从它派生（`JuJu-windows-v<版本>-x64.zip` / `JuJu-android-v<版本>-arm64.apk`），发版后不用再手动改名。

Release 必须用 PAT 建：`GITHUB_TOKEN` 建的 Release 不会触发其他工作流（GitHub 刻意如此），包永远挂不上来。仓库 secret `RELEASE_PAT` 是对本仓库有 Contents: Read and write 权限的 fine-grained PAT（classic PAT 用 `repo` scope 也可）；缺失时 `release-tag` 直接失败并提示补 secret。

Android 构建的断言（缺一个即失败）：APK 用固定 keystore 签名（4 个 `ANDROID_*` secret）、`lib/` 下只有 arm64、Node / Python 运行时在包里、R8 检查 18 个宿主类描述符在 `classes*.dex` 里（清单与依据见工作流注释；`catvod.spider.*` 只在壳 dex 里，不在 APK dex 里查）、每个 `.so` 的 LOAD 段 `p_align` 都是 16384 的倍数（`tool/verify_16kb_alignment.py`；v0.1.2 APK 实测 22 个库全过）。

发版步骤：确认 `RELEASE_PAT` 已配 → 打 tag `v2.0.0` 并 push → `release-tag` 建 Release → 两个构建把带版本号的包挂上去。只推 tag 不会直接出包（构建只监听 `release: published`）。

## 已知边界

- 音频源码直通（SPDIF / HDMI 比特流）与超分辨率未实现：libmdk 没有对应接口，不做假开关。
- PUSH 源不支持。
- Web 版仅用于界面预览，播放能力受浏览器编解码与跨域策略限制。
- Linux 没有 Flutter runner 或发布工作流；更新器只匹配明确标注 Linux 的资产。
- macOS 不在 CI 构建与发布范围内；本地可用 `tool/prepare_macos_runtimes.sh` 准备运行时。
- 端口 9978 被占用时会换端口；壳内生成的地址若硬编码 9978 / `-1`，`SpiderHost` 会统一改写成本 JVM 实际端口。
