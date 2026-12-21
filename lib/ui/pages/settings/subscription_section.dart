part of '../settings_page.dart';

/// 设置页「内容与订阅」分页里的「订阅与站点」分组（v3.0.5，用户 2026-12-06
/// 22:18–22:19 重新设计；v3.0.6 选择器改版：源和站点用一个联级手风琴选择
/// （源行展开后下面是标签分组，再下面是标签下的站点），与搜索页的选择器
/// 是同一个组件（lib/ui/widgets/source_site_accordion.dart）。
///
/// 选中某个源时：导入该源下的站点，同时后台自动检测该源全部站点的状态，
/// 检测完每个站点后面带上标签（健康 / 异常 / 冷却中 / 过滤）。用户不感知
/// 检测这一步：只看到选中源之后加载，加载完成后站点上自然带标签；没有
/// 「审计」字样、没有检测进度 UI。检测由 AppState.autoCheckCurrentSource
/// 跑（JAR 蜘蛛站不主动探测，见那里的注释——原来点「源审计」闪退的根因），
/// 两小时内重复选源不重新检测（用最近一次的结果）；每个源行上的小刷新
/// 按钮（「刷新站点状态」）点一下立即重新检测，不受两小时节流限制。
///
/// 本分组顶部仍保留任务 9 的本地操作按钮（本地配置目录 / 本地 PY /
/// 本地 JS / 本地包 / 本地包 ZIP / 订阅历史 / 合并导出），源行行尾保留刷新、重命名、删除
/// （任务 10 已反转：用户要求保留这三个功能）。
Widget subscriptionSection(BuildContext context, AppState app) {
  return _Section(
    title: '订阅与站点',
    collapsible: true,
    initiallyExpanded: false,
    summary: _SubscriptionSummary(app: app),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 任务 9 的本地操作按钮（订阅级操作，放进本分组、列表上方）：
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
                    icon: Icons.javascript,
                    label: '本地 JS（可多选）',
                    onPressed: () => _importLocalPyFiles(context, script: 'JS'),
                    bottomPadding: 2,
                  ),
                  _LocalActionCell(
                    icon: Icons.folder_open_rounded,
                    label: '本地包',
                    onPressed: () => _importLocalPackage(context),
                    bottomPadding: 2,
                  ),
                ],
              ),
              TableRow(
                children: [
                  _LocalActionCell(
                    icon: Icons.archive_outlined,
                    label: '本地包 ZIP',
                    onPressed: () => _importLocalPackage(context, zip: true),
                    bottomPadding: 2,
                  ),
                  _LocalActionCell(
                    icon: Icons.history_rounded,
                    label: '订阅历史（${app.profileHistory.length}）',
                    onPressed: () => _showProfileHistory(context, app),
                    bottomPadding: 2,
                  ),
                ],
              ),
              TableRow(
                children: [
                  _LocalActionCell(
                    icon: Icons.merge_rounded,
                    label: '合并导出',
                    onPressed: app.vodProfiles.length < 2
                        ? null
                        : () => exportMerged(context),
                  ),
                  const SizedBox.shrink(),
                ],
              ),
            ],
          ),
        const SizedBox(height: 4),
        SourceSiteAccordion(
          detailedSourceRows: true,
          siteListBuilder: (context, sites) =>
              _TagGroupedSiteSelector(sites: sites, app: app),
          sourceTrailingBuilder: (context, profile) =>
              _sourceManagementButtons(context, app, profile),
          groupTrailingBuilder: (context, group) =>
              _groupManagementButtons(context, app, group),
        ),
      ],
    ),
  );
}

/// 「订阅与站点」分组折叠时的摘要：只写当前源 · 当前站点，不要
/// 「点击展开管理」这种提示字。
class _SubscriptionSummary extends StatelessWidget {
  const _SubscriptionSummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    final profile = app.activeProfile;
    final site = app.activeSite;
    if (profile == null) return Text('还没有配置', style: hint);
    return Row(
      children: [
        Text('当前', style: hint),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            '${profile.isLazy ? '${profile.name}（未加载）' : profile.name}'
            ' · ${site?.displayName ?? '未选择站点'}',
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

/// 「订阅与站点」分组里的本地操作按钮（Table 两列里的一个单元格）。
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

/// 源行行尾的管理按钮：刷新、重命名、删除（任务 10 已反转：用户要求保留）。
/// 远程源才有刷新（本地源没有 URL 可拉取）。
Widget _sourceManagementButtons(
  BuildContext context,
  AppState app,
  ConfigProfile profile,
) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (profile.url.startsWith('http'))
        SettingsRowIconButton(
          icon: Icons.refresh_rounded,
          tooltip: profile.isLazy ? '加载子仓' : '刷新订阅',
          onPressed: () => _refreshProfile(context, app, profile),
        ),
      SettingsRowIconButton(
        icon: Icons.edit_outlined,
        tooltip: '编辑',
        onPressed: () => _editProfile(context, app, profile),
      ),
      SettingsRowIconButton(
        icon: Icons.delete_outline_rounded,
        tooltip: '删除配置',
        onPressed: () => _deleteProfile(context, app, profile),
      ),
    ],
  );
}

/// 多仓分组行行尾的管理按钮：刷新仓库列表、删除多仓。
Widget _groupManagementButtons(
  BuildContext context,
  AppState app,
  ConfigDepotGroup group,
) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (group.url.isNotEmpty)
        SettingsRowIconButton(
          icon: Icons.refresh_rounded,
          tooltip: '刷新仓库列表',
          onPressed: () => _refreshGroup(context, app, group),
        ),
      SettingsRowIconButton(
        icon: Icons.delete_outline_rounded,
        tooltip: '删除多仓',
        onPressed: () => _deleteGroup(context, app, group),
      ),
    ],
  );
}

/// 编辑订阅档案：名称 + 订阅地址（上游 71b7726，_RenameDialog 改为编辑弹窗）。
///
/// 地址有变化且档案正在使用时，先确认再按新地址刷新；刷新失败时名称已保存，
/// 地址与内容保持原样。
Future<void> _editProfile(
  BuildContext context,
  AppState app,
  ConfigProfile profile,
) async {
  final result = await showDialog<_ProfileEditResult>(
    context: context,
    builder: (_) => _ProfileEditDialog(profile: profile),
  );
  if (result == null) return;
  if (!context.mounted) return;
  final urlChanged = result.url.trim() != profile.url.trim();
  final active = app.activeProfileId == profile.id;
  if (urlChanged && active) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('按新地址刷新当前订阅？'),
        content: Text(
          '「${profile.name}」正在使用中。保存后会立即按新地址重新拉取内容；'
          '失败时保留原地址与原内容。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    if (ok != true) return;
  }
  try {
    final outcome = await app.updateProfile(
      profile.id,
      name: result.name,
      url: result.url,
      activate: active,
    );
    if (!context.mounted) return;
    settingsSnack(
      context,
      outcome == null
          ? '已保存「${result.name}」'
          : '已按新地址刷新「${outcome.profile.name}」：${outcome.profile.siteCount} 个站点',
    );
  } catch (e) {
    if (context.mounted) settingsSnack(context, '保存失败：$e');
  }
}

Future<void> _refreshProfile(
  BuildContext context,
  AppState app,
  ConfigProfile profile,
) async {
  try {
    final outcome = await app.refreshProfile(
      profile.id,
      activate: app.activeProfileId == profile.id,
    );
    if (context.mounted) {
      settingsSnack(
        context,
        '已刷新「${outcome.profile.name}」：${outcome.profile.siteCount} 个站点',
      );
    }
  } catch (e) {
    if (context.mounted) settingsSnack(context, '刷新失败：$e');
  }
}

Future<void> _deleteProfile(
  BuildContext context,
  AppState app,
  ConfigProfile profile,
) async {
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

Future<void> _refreshGroup(
  BuildContext context,
  AppState app,
  ConfigDepotGroup group,
) async {
  try {
    final outcome = await app.refreshDepot(group.id);
    if (context.mounted) {
      settingsSnack(
        context,
        outcome.profile.isLazy
            ? '已刷新多仓「${group.name}」：正在后台加载「${outcome.profile.name}」'
            : '已刷新多仓「${group.name}」：当前子仓 ${outcome.profile.name}',
      );
    }
  } catch (e) {
    if (context.mounted) settingsSnack(context, '刷新多仓失败：$e');
  }
}

Future<void> _deleteGroup(
  BuildContext context,
  AppState app,
  ConfigDepotGroup group,
) async {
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
