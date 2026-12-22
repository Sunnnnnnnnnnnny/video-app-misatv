# 流光 v3.5.0 开发日志与问题处理留痕

> 版本：3.5.0+45 · 分支 `main` · 2026-12-22
> 事实来源：Boss 2026-12-22 批准上游 v1.7.1 分三批合并
> （「就按你的分三批」），本版为第 2 批 #97 安卓 JS 蜘蛛
> curl 通道。研判见 hidden_files/upstream-check-2026-12-22.md，
> 合并记录见 hidden_files/merge-v171-batch2-2026-12-22.md。
> 选择性合并，非全量 merge；覆盖安装即可。

## 1. 前置核查：14 内置源 JS 站模块形态（决定是否适配）

核查原始结果：hidden_files/release-v3.5.0/js-module-precheck.json
（逐源拉配置、枚举 type=3 且 api 为 .js 的站、抓入口脚本解析
import），王二小配置当时拉取失败，本版补核。

- JS 站分布：ccdyd 0821 37、0827 1、0826 9、饭太硬 3、肥猫 1、
  smallniangao 8、老刘备 51、小马 6、qist 16；摸鱼儿 0；
  小盒子/拾光/挺好分享为多仓清单，顶层无 JS 站；王二小补核
  98 站全为 JAR（csp_*Guard），无 JS 站。
- 入口脚本形态：绝大多数 https；唯一 http 入口是
  smallniangao 8 站共用的
  `http://5.91091.cn/lib/apiv47apiv43drpy2.min.js`
  （该主机 https 不可用，实测连接失败）。
- 模块 import：抓到的 24 个入口脚本里 16 处 import，全部是
  qist 的相对说明符（`../lib/dual.js`、`./_shanglei.js`），
  解析后全为 https；1 处 `assets://js/lib/cat.js` 命中内置
  lib；http 解析结果 0 处。smallniangao 的 drpy2 入口无
  import。无 `export class` 形态（转换修复属防御性）。
- 旧 `/usr/bin/curl` 失败的影响：安卓上模块下载与 `__net`
  同步请求都走 curl 子进程，旧通道两者全灭——qist dual.js
  形态 JS 站在安卓上此前打不开，普通 JS 站的 req() 同样
  失败。本批是真修复，不是预防性。
- 「模块禁明文 HTTP fail-closed」会否打死现有源：不会。
  闸门只拦 `__module` 通道的远程模块下载；入口脚本走 Dart
  HttpClient 下载（`_scriptFor`，本批未动），smallniangao
  的 http 入口照常；已知模块 import 无 http。残余风险仅
  为未观测到的运行时动态相对 import（http base 继承），
  核查范围内不存在。故**不做放宽适配**，安全策略全量保留：
  模块禁 http、TLS 禁 `-k` 回退、`--proto/--proto-redir`
  限 https、日志脱敏、SHA-256/ELF/DT_NEEDED 校验、cacert
  原子释放回读、系统 curl 回退、`MISA_JS_CURL=0`。

## 2. 本批取了什么

- **`f4e7593` #97 dfa6e65+0c2ec63 手机 arm64 部分**：
  - 新增 `js_curl_http.dart`（curl 定位/argv 编排/`-k` 策略/
    失败分类/脱敏）、`js_android_curl_runtime.dart`（经
    MethodChannel 取 nativeLibraryDir、cacert 原子释放校验、
    临时目录）；worker 改走新通道，模块失败传输不进缓存、
    只收完整 HTTP 200；`js_spider.dart` spawn 前解析内置
    运行时注入；NodeHostPlugin 新增 nativeLibraryDir 查询。
  - `esm_transform.dart` 修 export class / default class
    （字符串/注释掩膜、Unicode 与相邻 class，0c2ec63）。
  - `tool/prepare_android_curl.py`：curl 8.24.0 + mbedTLS
    3.6.8 源码构建（URL/SHA-256 固定，CA 为定版
    cacert-2026-12-03.pem 固定哈希），ELF/解释器/DT_NEEDED
    白名单校验，产物 `libcurl.so` 进 main 源集 jniLibs，
    cacert/许可证/manifest 进 `assets/curl_runtime/`
    （构建期生成，gitignore，仅 .gitkeep 入库；pubspec 声明
    该资产目录）。
  - CI `build-android.yml`：固定 NDK 28.2.13676358 + CMake
    3.22.1，pub get 前构建 curl，APK 内校验 ELF64/AArch64/
    DYN/linker64/DT_NEEDED 白名单/CA/许可证/manifest 无主机
    路径。该 workflow 无 hashFiles 缓存 key（hashFiles 只在
    Windows build.yml 且 key 已钉死），不引发缓存失效。
  - 测试：新增 `js_curl_runner_test.dart`（67 用例），
    `js_catvod_compat_test.dart` 增 ESM class 导出等用例。
- **与上游的差异（适配）**：仅 arm64-v8a（删 armeabi-v7a
  TARGET 与 TV 表述，流光无 TV flavor）；包名/通道
  `com.juju.player`、临时目录 `juju_js`、bootstrap
  `__jujuInitSpider/__jujuInvoke` 命名保留；不带上游
  `live` 动作与 js_bootstrap 的 live 映射（流光无直播）；
  curl 链接显式加 `-Wl,-z,max-page-size=16384`（本仓 CI 有
  16KB 页对齐断言，NDK 28 默认亦为 16K，显式钉死更稳）；
  User-Agent 构建标识改 Liuguang。Windows 路径不变
  （curl.exe 走 PATH，注入参数全 null）。

## 3. 明确跳过（本批）

cf4c329 debug 签名降级、0c2ec63 的 TV 双 ABI curl 与 CI
debug 兜底、build-android-tv.yml、test_tv_apk.py/tv_apk.py、
上游 README 的 https import 说明（流光 README 不随此批改）。
未动：14 内置源、无直播/TV/一起看/推送/预热、导入与选择器
只在设置、审计跳 JAR、直播站过滤、网盘登录、Apple UI；
不改目录/上游同名文件名。第 3 批 a2a82a2/94b532f 非 UI
部分未混入。

## 4. 验证

- 全仓 `dart format --set-exit-if-changed lib test`：0 changed。
- `flutter analyze`（全仓）：No issues found。
- 定向 `js_curl_runner_test` + `js_catvod_compat_test`：
  +77 ~55 全过（skip 为本机缺 quickjs 原生库的 JS 运行时
  用例，CI Windows 跑）。
- 本地全量 `flutter test`：+1600 ~60 −2（基线 1523 + 本版
  77；2 失败为已知 runtime_direct JVM 本机用例，CI Windows
  通过；golden 在全量内本地零 diff，CI 跳过）。系统重启后
  本机 GTK dev 包一度缺失（cnativeapi hook 失败），apt
  replay 恢复后跑通，见合并记录。
- 安卓 curl 产物本身（ELF/DT_NEEDED/CA/manifest）由 CI 的
  prepare + APK 校验步骤验证，本机无 Android SDK/NDK 未
  本地构建；真机 JS 站抽查待 Boss（见第 5 节）。

## 5. 发版与真机待验

- 版本 3.5.0+45（pubspec 与 kAppVersion 同步）。
- 包名 `Liuguang-android-v3.5.0-arm64.apk` /
  `Liuguang-windows-v3.5.0-x64.zip`，打 v3.5.0 tag 自动
  Release + 双端构建。CI 结果、双包大小（安卓预计增大
  curl+CA 约 1–2MB 量级，以实测为准）、直链验证见发版补记。
- 真机待验（本版新项，安卓）：qist 豆瓣/新闪雷/茶杯狐/厂长
  JS 站打开+搜索+播放一集（dual.js 模块下载是本批核心）；
  smallniangao 官源 JS 站（http 入口不回归）；老刘备 JS 站
  抽查 1–2 个；ccdyd 官源 [js] 站抽查 1 个。Windows JS 站
  抽查 1 个确认无回归。既有未验项继续（含删旧订阅重导入
  14 源——不重导入看不到 qist 等新源）。

## 6. 发版补记（2026-12-22）

- tag `v3.5.0` 指向 `ef8189e`（2 个 commit 经 GitHub REST
  Git Data API 复制推送，本地/远端 SHA 逐一一致；main 与
  selective/upstream-features 同步快进）。
- CI 四条全绿：push main（Liuguang build，含 format/
  analyze/全量 test）、Create Release on tag、Build Android
  APK（release，含 NDK/CMake 安装、prepare_android_curl
  源码构建、APK 内 libcurl.so ELF/DT_NEEDED/CA/许可证/
  manifest 校验与 16KB 对齐校验）、Liuguang build
  （release，Windows）。
- Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.5.0
  - 安卓 `Liuguang-android-v3.5.0-arm64.apk` 86,487,998 字节
    （v3.4.9 为 85,563,578，+924,420，内置 curl+CA 的增量）
  - Windows `Liuguang-windows-v3.5.0-x64.zip` 213,198,068 字节
    （v3.4.9 为 213,186,153，+11,915）
  - 双包直链 Range 请求均返回 206 验证通过。
- 合并记录：hidden_files/merge-v171-batch2-2026-12-22.md。
  第 3 批 a2a82a2/94b532f 非 UI 部分待续。
