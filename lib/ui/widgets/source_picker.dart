import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/site_config.dart';
import 'empty_state.dart';
import 'glass.dart';
import 'repo_picker.dart';

Future<void> showSourcePicker(BuildContext context) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => const _SourcePickerSheet(),
  );
}

/// 选源弹层：只列订阅（点播订阅 + 多仓），点一个就切过去。
///
/// 与选站弹层顶部的快捷切换、设置里的订阅配置共用同一套
/// [activateProfileWithFeedback] / [showRepoPicker]，不另起实现。
/// 切源后片库按现有逻辑重载当前站，空站再按自动跳转规则串行探测。
Future<void> showProfilePicker(BuildContext context) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => const _ProfilePickerSheet(),
  );
}

class _ProfilePickerSheet extends StatelessWidget {
  const _ProfilePickerSheet();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final profiles = app.standaloneVodProfiles;
    final groups = app.depotGroups;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('选择源', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            if (profiles.isEmpty && groups.isEmpty)
              // 导入入口只在设置里：这里没有订阅时只给中性提示，不放导入按钮。
              const EmptyState(
                icon: Icons.subscriptions_outlined,
                title: '还没有订阅',
                message: '暂无可用订阅',
                compact: true,
              )
            else ...[
              if (profiles.isNotEmpty) ...[
                Text(
                  '点播订阅',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.76),
                  ),
                ),
                const SizedBox(height: 6),
                for (final p in profiles)
                  _ProfileRow(
                    name: p.name,
                    detail: '${p.siteCount} 个站点',
                    active: p.id == app.activeProfileId,
                    onTap: () async {
                      await activateProfileWithFeedback(context, p.id);
                      if (context.mounted) Navigator.of(context).pop();
                    },
                  ),
              ],
              if (groups.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  '多仓',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.76),
                  ),
                ),
                const SizedBox(height: 6),
                for (final g in groups)
                  _ProfileRow(
                    name: g.name,
                    detail: '${g.children.length} 个子仓',
                    active: g.id == app.activeProfile?.depotId,
                    // 与选站弹层一致：多仓点开再选子仓，弹层叠在上面。
                    onTap: () => showRepoPicker(
                      context,
                      initialDepotId: g.id,
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({
    required this.name,
    required this.detail,
    required this.active,
    required this.onTap,
  });

  final String name;
  final String detail;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: 18,
      color: active ? theme.colorScheme.primary.withValues(alpha: 0.14) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.70,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (active)
              Icon(
                Icons.check_circle_rounded,
                color: theme.colorScheme.primary,
                size: 22,
              ),
          ],
        ),
      ),
    );
  }
}

class _SourcePickerSheet extends StatefulWidget {
  const _SourcePickerSheet();

  @override
  State<_SourcePickerSheet> createState() => _SourcePickerSheetState();
}

class _SourcePickerSheetState extends State<_SourcePickerSheet> {
  final TextEditingController _search = TextEditingController();
  final GlobalKey _activeKey = GlobalKey();
  String _query = '';
  bool _scrolledToActive = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final sites = app.config?.sites ?? const <SourceBean>[];
    final activeSite = app.activeSite;
    // 列表用一次性构建（不是懒加载），当前站点一定已被挂载，打开后可以直接滚到它。
    if (!_scrolledToActive && activeSite != null) {
      _scrolledToActive = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _activeKey.currentContext;
        if (target == null) return;
        Scrollable.ensureVisible(
          target,
          alignment: 0.35,
          duration: Duration.zero,
        );
      });
    }
    final query = _query.trim().toLowerCase();
    final filtered = query.isEmpty
        ? sites
        : [
            for (final site in sites)
              if (site.displayName.toLowerCase().contains(query) ||
                  site.key.toLowerCase().contains(query))
                site,
          ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('选择站点', style: theme.textTheme.titleLarge),
                const Spacer(),
                Text(
                  '${app.usableSites.length} 个可用 / ${sites.length} 个已导入',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 12),
            // 快捷切换订阅：单仓用芯片；多仓只露仓库名，点开再选子仓，
            // 避免几十个子仓铺满弹层。
            if (app.standaloneVodProfiles.isNotEmpty) ...[
              _PickerChips(
                label: '点播订阅',
                activeId: app.activeProfileId ?? '',
                options: [
                  for (final p in app.standaloneVodProfiles) (p.id, p.name),
                ],
                onTap: (id) => activateProfileWithFeedback(context, id),
              ),
              const SizedBox(height: 10),
            ],
            if (app.depotGroups.isNotEmpty) ...[
              _PickerChips(
                label: '多仓',
                activeId: app.activeProfile?.depotId ?? '',
                options: [
                  for (final g in app.depotGroups)
                    (g.id, '${g.name}（${g.children.length}）'),
                ],
                onTap: (id) => showRepoPicker(context, initialDepotId: id),
              ),
              const SizedBox(height: 10),
            ],
            // 站点一多就翻半天：按名称边输边筛，可同时匹配 key。
            if (sites.isNotEmpty) ...[
              TextField(
                controller: _search,
                onChanged: (value) => setState(() => _query = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索站点名称',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (sites.isEmpty)
              const EmptyState(
                icon: Icons.source_outlined,
                title: '还没有站点',
                message: '暂无可用站点',
                compact: true,
              )
            else if (filtered.isEmpty)
              const EmptyState(
                icon: Icons.search_off_rounded,
                title: '没有匹配的站点',
                message: '换个关键词试试',
                compact: true,
              )
            else
              Flexible(
                // 用 SingleChildScrollView + Column 一次性挂载所有站点：ListView
                // 的 itemBuilder / children 首屏只建可见项，当前站点太靠下时
                // GlobalKey 没有 context，无法在打开后定位到它。
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < filtered.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        _SiteTile(
                          key: filtered[i].key == activeSite?.key
                              ? _activeKey
                              : null,
                          site: filtered[i],
                          active: filtered[i].key == activeSite?.key,
                          usable: app.isSiteUsable(filtered[i]),
                          probedEmpty:
                              app.homeProbeOf(filtered[i].key)?.status ==
                              'empty',
                          onTap: app.isSiteUsable(filtered[i])
                              ? () async {
                                  await app.setActiveSite(filtered[i].key);
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                }
                              : null,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 选源弹层顶部的订阅快捷切换。
class _PickerChips extends StatelessWidget {
  const _PickerChips({
    required this.label,
    required this.options,
    required this.activeId,
    required this.onTap,
  });

  final String label;

  /// `(订阅 id, 显示名)`
  final List<(String, String)> options;
  final String activeId;
  final Future<void> Function(String id) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.76),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in options)
              ChoiceChip(
                label: Text(option.$2),
                selected: activeId == option.$1,
                onSelected: (_) => onTap(option.$1),
              ),
          ],
        ),
      ],
    );
  }
}

class _SiteTile extends StatelessWidget {
  const _SiteTile({
    super.key,
    required this.site,
    required this.active,
    required this.usable,
    this.probedEmpty = false,
    this.onTap,
  });
  final SourceBean site;
  final bool active;
  final bool usable;

  /// 本次会话已探测过且主页无内容（与不可用灰置是两回事：这个源能跑，
  /// 只是主页没有可浏览的内容）。
  final bool probedEmpty;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: 18,
      color: active ? theme.colorScheme.primary.withValues(alpha: 0.14) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(
                  alpha: usable ? 0.16 : 0.06,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                site.displayName.characters.first,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: usable
                      ? theme.colorScheme.primary
                      : theme.disabledColor,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(site.displayName, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    '${site.kindLabel} · ${site.key}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.70,
                      ),
                    ),
                  ),
                  if (!usable)
                    Text(
                      site.unsupportedReason,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            if (probedEmpty)
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '暂无内容',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.60),
                  ),
                ),
              ),
            if (active)
              Icon(
                Icons.check_circle_rounded,
                color: theme.colorScheme.primary,
                size: 22,
              )
            else if (!usable)
              Icon(Icons.block_rounded, color: theme.disabledColor, size: 20),
          ],
        ),
      ),
    );
  }
}
