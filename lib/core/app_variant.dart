/// 精简版开关。
///
/// 通过编译期常量控制：`flutter build apk --dart-define=JUJU_LITE=true`。
///
/// 用 `--dart-define` 而不是 productFlavors 的原因：
///   · Dart 侧能直接 `if (kJuJuLite)` 把整块 UI 摇掉（tree-shaking），
///     只改 Gradle 的话不用的页面仍会被编译进 AOT；
///   · 同一个 Flutter 工程不需要维护两套 main 与两份 pubspec。
///
/// 精简版保留：沉浸观影界面、Python 蜘蛛、JS 蜘蛛、jar/DEX 蜘蛛（安卓原生
/// DexClassLoader，不需要 JRE）、网盘、WebDAV、弹幕、流转。
/// 精简版移除：常规 UI 页面、一起看、外部播放器管理、
/// JVM 运行时资源、aria2c、多余字体。
///
/// 历史：TV 风味（Gradle `tv` flavor + `main_tv.dart` 入口）已在
/// v2.0.0 重构时随直播功能一起移除；这里只剩这一个编译期开关。
library;

/// 是否为精简版构建。
const bool kJuJuLite = bool.fromEnvironment('JUJU_LITE');

/// 常规（全功能）版：`!kJuJuLite`。
const bool kJuJuFull = !kJuJuLite;
