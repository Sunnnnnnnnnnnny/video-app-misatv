import '../core/logging/log_redact.dart';
import 'site_config.dart';
import 'vod.dart';

/// 站点健康标签（多标签制，任务 17；任务 21 拿掉「可修复」，只留三个）：
/// 一个站符合几个挂几个，不是单选。
///
/// - 健康：最近一次探测 ok（ok-content / ok-classes）；
/// - 异常：最近一次探测不 ok（error / empty / needs-ext）；
/// - 冷却中：熔断器正在冷却（叠加维度：可与健康或异常同时挂）；
/// - 过滤：最近一次探测的首页内容命中内容过滤关键词（R18 / 成人，
///   审计时顺带判定，不看过滤开关；叠加维度，可与健康或异常同时挂）。
/// 健康与异常互斥；最多同时挂三个（异常 + 冷却中 + 过滤）。
/// 没探过、也没冷却的站不挂标签。
/// 标签由 [AppState.siteHealthTags] 统一算（最新探测结果 + 熔断器记录），
/// 自动检测、设置页站点行、搜索页选择器都用它，不要各写一套。
enum SiteHealthTag {
  healthy('健康'),
  abnormal('异常'),
  cooling('冷却中'),
  filtered('过滤');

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
/// - `error`：请求或蜘蛛执行抛错。
class SourceHealth {
  const SourceHealth({
    required this.key,
    required this.name,
    required this.status,
    required this.message,
    this.items = 0,
    this.classes = 0,
    this.elapsedMs = 0,
    this.filteredContent = false,
  });

  final String key;
  final String name;
  final String status;
  final String message;
  final int items;
  final int classes;

  /// 本次探测耗时（毫秒）；0 表示未统计（如冷却跳过）。
  final int elapsedMs;

  /// 本次探测的首页内容是否命中内容过滤关键词（v3.0.6「过滤」标签）：
  /// 由调用方用 [ContentFilterSettings.hasFilteredHomeContent] 算好传
  /// 进来（不看过滤开关，只看内容本身）；没算过的探测一律 false，
  /// 不挂「过滤」标签。
  final bool filteredContent;

  bool get ok => status == 'ok-content' || status == 'ok-classes';
  bool get needsExt => status == 'needs-ext';

  SourceHealth withElapsed(int ms) => SourceHealth(
    key: key,
    name: name,
    status: status,
    message: message,
    items: items,
    classes: classes,
    elapsedMs: ms,
    filteredContent: filteredContent,
  );

  factory SourceHealth.fromHome(
    SourceBean site,
    CmsResult result, {
    bool filteredContent = false,
  }) {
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
        filteredContent: filteredContent,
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
        filteredContent: filteredContent,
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
        filteredContent: filteredContent,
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
      filteredContent: filteredContent,
    );
  }

  factory SourceHealth.failure(SourceBean site, Object error) {
    final raw = error is SourceException ? error.message : '$error';
    // 失败原因会显示在站点行（异常标签的 Tooltip）上：先把 URL 里的凭据遮掉。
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
    _ => '不可用',
  };
}

/// 按健康标签分组（纯函数，供设置页选择器与单测共用；v3.0.6）。
///
/// 顺序固定：健康、异常、冷却中、过滤；没挂任何标签的站进最后的「未检测」
/// 组（tag 为 null，JAR 站与还没探过的站都在这里——JAR 站不参与审计，
/// 永远没标签，没有这一组它们在选择器里就选不到了）。一个站有几个标签
/// 就进几个组（健康 + 过滤的站同时出现在健康组与过滤组里，与旧审计筛
/// 选的口径一致）。只有非空组才返回，所以「有几个标签就有几行」。
List<({SiteHealthTag? tag, List<SourceBean> sites})> groupSitesByHealthTag(
  List<SourceBean> sites,
  Set<SiteHealthTag> Function(SourceBean site) tagsOf,
) {
  const order = [
    SiteHealthTag.healthy,
    SiteHealthTag.abnormal,
    SiteHealthTag.cooling,
    SiteHealthTag.filtered,
  ];
  final byTag = {for (final t in order) t: <SourceBean>[]};
  final untagged = <SourceBean>[];
  for (final site in sites) {
    final tags = tagsOf(site);
    var placed = false;
    for (final t in order) {
      if (tags.contains(t)) {
        byTag[t]!.add(site);
        placed = true;
      }
    }
    if (!placed) untagged.add(site);
  }
  return [
    for (final t in order)
      if (byTag[t]!.isNotEmpty) (tag: t, sites: byTag[t]!),
    if (untagged.isNotEmpty) (tag: null, sites: untagged),
  ];
}
