import '../core/logging/log_redact.dart';
import 'site_config.dart';
import 'vod.dart';

/// 站点健康标签（多标签制，任务 17；任务 21 拿掉「可修复」，只留三个）：
/// 一个站符合几个挂几个，不是单选。
///
/// - 健康：最近一次探测 ok（ok-content / ok-classes）；
/// - 异常：最近一次探测不 ok（error / empty / needs-ext）；
/// - 冷却中：熔断器正在冷却（叠加维度：可与健康或异常同时挂）。
/// 健康与异常互斥；最多同时挂两个（异常 + 冷却中）。
/// 没探过、也没冷却的站不挂标签。
/// 标签由 [AppState.siteHealthTags] 统一算（最新探测结果 + 熔断器记录），
/// 审计列表、设置页站点行、搜索页选择器都用它，不要各写一套。
enum SiteHealthTag {
  healthy('健康'),
  abnormal('异常'),
  cooling('冷却中');

  const SiteHealthTag(this.label);

  /// 用户可见文案（「冻结」已改叫「冷却中」，只改文案，标识符不动）。
  final String label;
}

/// 单个源的主页体检结果。
///
/// 分类与 winbox 的 `classifyHealth` 对齐：
/// - `ok-content`：主页直接解析到条目；
/// - `ok-classes`：主页没有条目，但有分类可点；
/// - `needs-ext`：蜘蛛主页为空且 ext 未配置（补 ext 后可能可用）；
/// - `empty`：请求成功但既无条目也无分类；
/// - `error`：请求或蜘蛛执行抛错；
/// - `skipped`：本次审计没探测（v3.0.5：JAR 蜘蛛站批量审计不主动探测，
///   见 [AppState.auditSources]；不是「坏了」，只是没探）。
class SourceHealth {
  const SourceHealth({
    required this.key,
    required this.name,
    required this.status,
    required this.message,
    this.items = 0,
    this.classes = 0,
    this.elapsedMs = 0,
  });

  final String key;
  final String name;
  final String status;
  final String message;
  final int items;
  final int classes;

  /// 本次探测耗时（毫秒）；0 表示未统计（如冷却跳过）。
  final int elapsedMs;

  bool get ok => status == 'ok-content' || status == 'ok-classes';
  bool get needsExt => status == 'needs-ext';

  /// 本次审计没探测（JAR 蜘蛛站批量审计跳过）。不是「坏了」：不挂健康/
  /// 异常标签，不写熔断器，不影响片库健康口径。
  bool get skipped => status == 'skipped';

  SourceHealth withElapsed(int ms) => SourceHealth(
    key: key,
    name: name,
    status: status,
    message: message,
    items: items,
    classes: classes,
    elapsedMs: ms,
  );

  factory SourceHealth.fromHome(SourceBean site, CmsResult result) {
    final items = result.items.length;
    final classes = result.classes.length;
    if (items > 0) {
      return SourceHealth(
        key: site.key,
        name: site.displayName,
        status: 'ok-content',
        message: result.homeFallback
            ? '首页无列表，已回退到首个分类（$items 条）'
            : '首页解析到 $items 条内容',
        items: items,
        classes: classes,
      );
    }
    if (classes > 0) {
      return SourceHealth(
        key: site.key,
        name: site.displayName,
        status: 'ok-classes',
        message: '首页无推荐，但有 $classes 个分类可浏览',
        items: items,
        classes: classes,
      );
    }
    // needs-ext 只判 JS 蜘蛛：JAR / PY 蜘蛛的 ext 本来就是空的，空首页是
    // 蜘蛛或目标站坏了，不是缺配置（判 empty，不是 needs-ext）。
    //
    // 为什么导入时不直接把 ext 补上（2026-12-06 实测 ccdyd 0821.json：
    // 80 个站、71 个 type-3；ext 为空的 16 个站全是 JAR 蜘蛛，api 是
    // csp_ 类名，homePage 为空；37 个 JS 蜘蛛的 ext 全是非空规则文件
    // 路径）：源文件里根本没有要填的 siteUrl——JAR 蜘蛛的网址写在 jar 包
    // 的蜘蛛代码里，JS 蜘蛛的 ext 是规则文件路径，都不是网址。App 在导入
    // 时无法凭空补出正确的 siteUrl，瞎填只会把蜘蛛指到错的站，比不填
    // 更坏。所以只在真正缺 ext 的 JS 通用蜘蛛上判 needs-ext，
    // 其余空首页一律 empty。
    if (site.isJsSpider && site.ext.trim().isEmpty) {
      return SourceHealth(
        key: site.key,
        name: site.displayName,
        status: 'needs-ext',
        message: '蜘蛛首页为空且 ext 未配置：在站点编辑里补上 ext（通用站点填 {"siteUrl": ...}）',
      );
    }
    final cms = site.type == 0 || site.type == 1 || site.type == 4;
    return SourceHealth(
      key: site.key,
      name: site.displayName,
      status: 'empty',
      message: cms
          ? '主页请求成功但没有内容（源站可能已失效；部分 CMS 需要 api 后补 ?ac=videolist）'
          : '主页请求成功但没有内容（源站可能已失效或接口结构变化）',
    );
  }

  factory SourceHealth.skipped(SourceBean site, String message) => SourceHealth(
    key: site.key,
    name: site.displayName,
    status: 'skipped',
    message: message,
  );

  factory SourceHealth.failure(SourceBean site, Object error) {
    final raw = error is SourceException ? error.message : '$error';
    // 审计报告会导出给用户 / 贴到反馈里：先把 URL 里的凭据遮掉。
    final message = redactQueryValues(raw.replaceAll('\n', ' ').trim());
    return SourceHealth(
      key: site.key,
      name: site.displayName,
      status: 'error',
      message: message.isEmpty ? '请求失败' : shorten(message, 300),
    );
  }

  String get statusLabel => switch (status) {
    'ok-content' => '有内容',
    'ok-classes' => '有分类',
    'needs-ext' => '需补 ext',
    'skipped' => '未探测',
    _ => '不可用',
  };
}
