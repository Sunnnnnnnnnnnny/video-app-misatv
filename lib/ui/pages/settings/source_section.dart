part of '../settings_page.dart';

/// 设置页「内容与订阅」分页里的「源」分组（任务 15，2026-12-06）：
/// 原来「订阅与站点」一个分组里的两级手风琴（点订阅展开它的站点）拆开——
/// 这里只列源，点一个源就是选中它（只选源，不在行内展开站点）；
/// 站点在下面的「站点」分组里平铺展示（见 site_section.dart）。
/// 多仓分组仍可展开看子仓（子仓是源，点子仓就是选中它）。
///
/// 任务 10 已反转（用户 2026-12-06 15:59「之前的刷新重命名啥的功能要
/// 保留」）：源行行尾保留刷新、重命名、删除三个按钮，并核查它们真的生效
/// （刷新重新拉取并更新「上次刷新」，重命名改名并持久化，删除删掉并二次
/// 确认），不要留三个摆设。行本身点按只做选中，不展开站点。
Widget sourceSection(BuildContext context, AppState app) {
  return _Section(
    title: '源',
    collapsible: true,
    initiallyExpanded: false,
    summary: _SourceSummary(app: app),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 任务 9 的本地操作按钮（订阅级操作，放进源分组、列表上方）：
        // 两列左对齐的 Table（第一列按最长文案定宽，第二列每行同一起点），
        // 字体 11、图标 15、行距 2、上下各留 4；做法与原来一致，只换位置。
        if (!kIsWeb)
          Table(
            columnWidths: const {
              0: IntrinsicColumnWidth(),
              1: FlexColumnWidth(),
            },
            children: [
              TableRow(
                children: [
                  _LocalActionCell(
                    icon: Icons.file_open_outlined,
                    label: '本地配置目录',
                    onPressed: () => _importLocalJsonFile(context),
                    bottomPadding: 2,
                  ),
                  _LocalActionCell(
                    icon: Icons.code_rounded,
                    label: '本地 PY（可多选）',
                    onPressed: () => _importLocalPyFiles(context),
                    bottomPadding: 2,
                  ),
                ],
              ),
              TableRow(
                children: [
                  _LocalActionCell(
                    icon: Icons.folder_open_rounded,
                    label: '本地包',
                    onPressed: () => _importLocalPackage(context),
                    bottomPadding: 2,
                  ),
                  _LocalActionCell(
                    icon: Icons.archive_outlined,
                    label: '本地包 ZIP',
                    onPressed: () => _importLocalPackage(context, zip: true),
                    bottomPadding: 2,
                  ),
                ],
              ),
              TableRow(
                children: [
                  _LocalActionCell(
                    icon: Icons.history_rounded,
                    label: '订阅历史（${app.profileHistory.length}）',
                    onPressed: () => _showProfileHistory(context, app),
                  ),
                  _LocalActionCell(
                    icon: Icons.merge_rounded,
                    label: '合并导出',
                    onPressed: app.vodProfiles.length < 2
                        ? null
                        : () => _exportMerged(context),
                  ),
                ],
              ),
            ],
          ),
        const SizedBox(height: 4),
        _SourceList(app: app),
      ],
    ),
  );
}

/// 「源」分组折叠时的摘要：只写当前源，不要「点击展开管理」这种提示字。
class _SourceSummary extends StatelessWidget {
  const _SourceSummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    final profile = app.activeProfile;
    if (profile == null) return Text('还没有配置', style: hint);
    return Row(
      children: [
        Text('当前', style: hint),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            profile.isLazy ? '${profile.name}（未加载）' : profile.name,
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

/// 「源」分组里的本地操作按钮（Table 两列里的一个单元格）。
/// 任务 9（2026-12-06）：原来六个按钮放在 Wrap 里流式排布，每行第二个
/// 按钮的 x 起点各不相同；改成 Table 两列，第一列按最长文案定宽（Intrinsic），
/// 第二列每行从同一个 x 起点开始，两列都左对齐。字体比全局字号再小一档
/// （11），图标 17→15，按钮 padding 与行距同步收紧（按钮 32px 高、
/// 行距 2、上下各留 4）；点按区域仍有 32px 高。
class _LocalActionCell extends StatelessWidget {
  const _LocalActionCell({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.bottomPadding = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            minimumSize: const Size(0, 32),
          ),
          icon: Icon(icon, size: 15),
          label: Text(label, style: const TextStyle(fontSize: 11)),
        ),
      ),
    );
  }
}

/// 「源」分组里的源列表（从旧的 _SubscriptionAccordion 拆出来，站点展开
/// 的部分删掉，只剩选源 + 多仓展开子仓）。
///
/// 源行点按 = 只选中该源（activateProfileWithFeedback；已是当前源时不做
/// 事），不在行内展开站点——站点在下面的「站点」分组里。多仓行点按展开 /
/// 收起它的子仓，子仓行与独立订阅行一样，点按只选中。
class _SourceList extends StatefulWidget {
  const _SourceList({required this.app});
  final AppState app;

  @override
  State<_SourceList> createState() => _SourceListState();
}

class _SourceListState extends State<_SourceList> {
  /// 当前展开子仓列表的多仓 id。
  String? _expandedGroupId;

  /// 正在切换激活的源 id（行尾转圈）。
  String? _busyProfileId;

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    // 打开时默认展开当前源所在的多仓（子仓时），和搜索页选择器保持一致。
    final depotId = app.activeProfile?.depotId ?? '';
    _expandedGroupId = depotId.isEmpty ? null : depotId;
  }

  Future<void> _selectSource(ConfigProfile profile) async {
    if (app.activeProfileId == profile.id) return;
    setState(() => _busyProfileId = profile.id);
    await activateProfileWithFeedback(context, profile.id);
    if (!mounted) return;
    setState(() => _busyProfileId = null);
  }

  void _toggleGroup(ConfigDepotGroup group) {
    setState(() {
      if (_expandedGroupId == group.id) {
        _expandedGroupId = null;
      } else {
        _expandedGroupId = group.id;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final profile in app.standaloneVodProfiles) _sourceRow(profile),
        for (final group in app.depotGroups) _groupRow(group),
      ],
    );
  }

  /// 源行：只选源，不展开。视觉与旧手风琴行一致（标题 14 粗体、副标题
  /// 10、左右 14 上下 12、行高至少 44），但没有展开箭头（没有可展开的
  /// 内容，箭头是多余装饰）；当前源用行底色 + 强调蓝标题区分（与站点行
  /// 的选中底色同一口径，任务 12）。
  Widget _sourceRow(ConfigProfile profile) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final active = app.activeProfileId == profile.id;
    final secondary = AppleTokens.secondaryText(brightness);
    return Semantics(
      button: true,
      selected: active,
      child: InkWell(
        focusColor: AppleTokens.focusHighlight(brightness),
        onTap: () => _selectSource(profile),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: active
              ? BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                )
              : null,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      profile.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: active ? theme.colorScheme.primary : null,
                      ),
                    ),
                    for (final line in _sourceSubtitleLines(profile)) ...[
                      const SizedBox(height: 1),
                      Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: secondary),
                      ),
                    ],
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_busyProfileId == profile.id)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  if (profile.url.startsWith('http'))
                    _RowIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: profile.isLazy ? '加载子仓' : '刷新订阅',
                      onPressed: () => _refreshProfile(profile),
                    ),
                  _RowIconButton(
                    icon: Icons.edit_outlined,
                    tooltip: '重命名',
                    onPressed: () => _renameProfile(profile),
                  ),
                  _RowIconButton(
                    icon: Icons.delete_outline_rounded,
                    tooltip: '删除配置',
                    onPressed: () => _deleteProfile(profile),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<String> _sourceSubtitleLines(ConfigProfile profile) {
    return [
      profile.isLazy
          ? '未加载 · 点按加载'
          : '${profile.siteCount} 站点 · ${profile.report.ok} 可用'
                '${profile.report.degraded > 0 ? ' / ${profile.report.degraded} 降级' : ''}',
      if (profile.loadError.isNotEmpty) '加载失败，点按重试',
      if (profile.url.isNotEmpty) profile.url,
      if (profile.lastRefreshAt != null)
        '上次刷新 ${_dateLabel(profile.lastRefreshAt!)}',
    ];
  }

  Widget _groupRow(ConfigDepotGroup group) {
    final activeInside = app.activeProfile?.depotId == group.id;
    final expanded = _expandedGroupId == group.id;
    return AccordionRow(
      title: group.name,
      titleSize: 14,
      titleWeight: FontWeight.w700,
      titleColor: activeInside ? Theme.of(context).colorScheme.primary : null,
      subtitleLines: [
        '${group.children.length} 个子仓 · ${group.loadedCount} 已加载'
            '${activeInside ? ' · 当前子仓在此' : ''}',
      ],
      subtitleSize: 10,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (group.url.isNotEmpty)
            _RowIconButton(
              icon: Icons.refresh_rounded,
              tooltip: '刷新仓库列表',
              onPressed: () => _refreshGroup(group),
            ),
          _RowIconButton(
            icon: Icons.delete_outline_rounded,
            tooltip: '删除多仓',
            onPressed: () => _deleteGroup(group),
          ),
        ],
      ),
      expanded: expanded,
      onTap: () => _toggleGroup(group),
      body: expanded
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final child in group.children) _sourceRow(child)],
            )
          : null,
    );
  }

  Future<void> _renameProfile(ConfigProfile profile) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: profile.name),
    );
    if (name == null) return;
    await app.renameProfile(profile.id, name);
  }

  Future<void> _refreshProfile(ConfigProfile profile) async {
    try {
      final outcome = await app.refreshProfile(
        profile.id,
        activate: app.activeProfileId == profile.id,
      );
      if (!mounted) return;
      _settingsSnack(
        context,
        '已刷新「${outcome.profile.name}」：${outcome.profile.siteCount} 个站点',
      );
    } catch (e) {
      if (mounted) _settingsSnack(context, '刷新失败：$e');
    }
  }

  Future<void> _deleteProfile(ConfigProfile profile) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除「${profile.name}」？'),
        content: const Text('只删除本机保存的订阅，不影响源站。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) await app.removeProfile(profile.id);
  }

  Future<void> _refreshGroup(ConfigDepotGroup group) async {
    try {
      final outcome = await app.refreshDepot(group.id);
      if (!mounted) return;
      _settingsSnack(
        context,
        outcome.profile.isLazy
            ? '已刷新多仓「${group.name}」：正在后台加载「${outcome.profile.name}」'
            : '已刷新多仓「${group.name}」：当前子仓 ${outcome.profile.name}',
      );
    } catch (e) {
      if (mounted) _settingsSnack(context, '刷新多仓失败：$e');
    }
  }

  Future<void> _deleteGroup(ConfigDepotGroup group) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除多仓「${group.name}」？'),
        content: Text('将删除本机保存的 ${group.children.length} 个子仓档案，不影响源站。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) await app.removeDepot(group.id);
  }
}
