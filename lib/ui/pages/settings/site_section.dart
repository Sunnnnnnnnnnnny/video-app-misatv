part of '../settings_page.dart';

/// 设置页「内容与订阅」分页里的「站点」分组（任务 15，2026-12-06）：
/// 在「源」分组下面，展示当前选中源的站点（平铺列表，不再嵌在源行里）。
/// 切换源后这里自动展示该源的站点，当前站点行底色高亮并自动滚动到可见
/// 位置（列表长时不用手动翻，见 _SiteList 的自动定位）。
///
/// 这是管理列表，展示该源的全部站点并带健康标签（健康 / 异常 / 冷却中，
/// 任务 17），不要只列健康的——只列健康的是搜索页片库区的选择器
/// （任务 16），不是这里。
Widget siteSection(BuildContext context, AppState app) {
  final theme = Theme.of(context);
  final sites = app.config?.sites ?? const <SourceBean>[];
  return _Section(
    title: '站点',
    collapsible: true,
    initiallyExpanded: false,
    summary: _SiteSummary(app: app),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 任务 11 修正版的数（当前选中源的站点：可用 / 总数）放这里：
        // 站点分组展开后的内容顶部一行小字；源分组标题栏不带它。
        Text(
          '${app.usableSites.length} / ${sites.length} 可用',
          style: theme.textTheme.labelSmall,
        ),
        const SizedBox(height: 4),
        if (app.vodProfiles.isEmpty)
          const EmptyState(
            icon: Icons.inbox_outlined,
            title: '还没有配置',
            message: '从上方导入 TVBox JSON 订阅开始使用',
            compact: true,
          )
        else
          _SiteList(sites: sites, app: app),
      ],
    ),
  );
}

/// 「站点」分组折叠时的摘要：只写当前站点，不要「点击展开管理」这种提示字。
class _SiteSummary extends StatelessWidget {
  const _SiteSummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    final site = app.activeSite;
    if (site == null) return Text('未选站点', style: hint);
    return Row(
      children: [
        Text('当前', style: hint),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            site.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
