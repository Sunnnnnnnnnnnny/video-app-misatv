part of '../settings_page.dart';

/// 设置页最上面的「导入」分组：导入入口的唯一位置，一眼可见。
///
/// v3.0.1（2026-12-06）：用户装完 v3.0.0 半天找不到导入入口，页面一直
/// 显示「暂无内容」——原来入口埋在「订阅与站点」分组里。改成设置页内容分页
/// 的第一组、单独成组、默认展开；标题行右侧显示导入状态。
/// 仍遵守：导入入口只能有一个，就是设置里；片库 / 搜索页不加导入按钮，
/// 不要弹窗引导。
///
/// 状态口径：顶级订阅数 = 独立订阅 + 多仓分组数（一个多仓只算一个源）；
/// 0 条显示「未导入」，否则「已导入 N 个源」。
/// AppScope 是 InheritedNotifier，导入完成后页面自动重建，状态跟着变。
Widget importTopSection(BuildContext context, AppState app) {
  final theme = Theme.of(context);
  final count = app.standaloneVodProfiles.length + app.depotGroups.length;
  return _Section(
    title: '导入',
    collapsible: false,
    trailing: Text(
      count == 0 ? '未导入' : '已导入 $count 个源',
      style: theme.textTheme.labelSmall?.copyWith(
        color: count == 0
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurface.withValues(alpha: 0.65),
      ),
    ),
    child: const _ImportRows(),
  );
}

/// 设置页「内容与订阅」分页里的「订阅与站点」分组：订阅与站点是联集选择，
/// 不再是两个平级卡片。
///
/// 结构（自上而下）：本地导入与管理操作 → 订阅列表（点按切换当前订阅）
/// → 当前订阅的站点（点按切换当前站点）。
/// 站点列表始终属于当前订阅；切换订阅后下方站点自动跟着变。
/// 导入入口在设置页最上面的「导入」分组（本文件的 importTopSection），
/// 不在这里重复放。导入实现见 lib/ui/widgets/import_sheet.dart 的
/// showImportConfigSheet 与 lib/ui/widgets/import_defaults_action.dart
/// 的 runImportDefaultSources。
Widget subscriptionConfigSection(BuildContext context, AppState app) {
  final theme = Theme.of(context);
  final profile = app.activeProfile;
  final sites = app.config?.sites ?? const <SourceBean>[];
  return _Section(
    title: '订阅与站点',
    collapsible: true,
    initiallyExpanded: false,
    trailing: Text(
      '${app.usableSites.length} / ${sites.length} 可用',
      style: theme.textTheme.labelSmall,
    ),
    summary: _SubscriptionSiteSummary(app: app),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (app.vodProfiles.isEmpty)
          const EmptyState(
            icon: Icons.inbox_outlined,
            title: '还没有配置',
            message: '从上方导入 TVBox JSON 订阅开始使用',
            compact: true,
          )
        else ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              if (!kIsWeb) ...[
                TextButton.icon(
                  onPressed: () => _importLocalJsonFile(context),
                  icon: const Icon(Icons.file_open_outlined, size: 17),
                  label: const Text('本地配置目录'),
                ),
                TextButton.icon(
                  onPressed: () => _importLocalPyFiles(context),
                  icon: const Icon(Icons.code_rounded, size: 17),
                  label: const Text('本地 PY（可多选）'),
                ),
                TextButton.icon(
                  onPressed: () => _importLocalPackage(context),
                  icon: const Icon(Icons.folder_open_rounded, size: 17),
                  label: const Text('本地包'),
                ),
                TextButton.icon(
                  onPressed: () => _importLocalPackage(context, zip: true),
                  icon: const Icon(Icons.archive_outlined, size: 17),
                  label: const Text('本地包 ZIP'),
                ),
                TextButton.icon(
                  onPressed: () => _showProfileHistory(context, app),
                  icon: const Icon(Icons.history_rounded, size: 17),
                  label: Text('订阅历史（${app.profileHistory.length}）'),
                ),
                TextButton.icon(
                  onPressed: app.vodProfiles.length < 2
                      ? null
                      : () => _exportMerged(context),
                  icon: const Icon(Icons.merge_rounded, size: 17),
                  label: const Text('合并导出'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          for (final profile in app.standaloneVodProfiles) ...[
            _ProfileTile(profile: profile, app: app),
            const SizedBox(height: 8),
          ],
          for (final group in app.depotGroups) ...[
            _DepotGroupTile(group: group, app: app),
            const SizedBox(height: 8),
          ],
          const Divider(height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              Text('站点', style: theme.textTheme.titleSmall),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  profile == null ? '' : '（${profile.name}）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '${app.usableSites.length} / ${sites.length} 可用',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (sites.isEmpty)
            const EmptyState(
              icon: Icons.source_outlined,
              title: '没有站点',
              message: '当前订阅没有站点',
              compact: true,
            )
          else
            _SiteList(sites: sites, app: app),
        ],
      ],
    ),
  );
}

/// 「订阅与站点」折叠时的摘要：当前订阅与当前站点一行写清。
class _SubscriptionSiteSummary extends StatelessWidget {
  const _SubscriptionSiteSummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    final profile = app.activeProfile;
    if (profile == null) return Text('还没有配置，点击展开导入订阅', style: hint);
    final site = app.activeSite;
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
        const SizedBox(width: 8),
        Text('·', style: hint),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            site == null ? '未选站点' : site.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text('点击展开管理', style: hint),
      ],
    );
  }
}

/// 「导入」分组里的两行导入入口（与其它行同款 ListTile，不是悬浮按钮）。
/// 导入入口全应用只有一个，就在这个分组里（设置页最上面）。
///
/// 导入默认源共用 lib/ui/widgets/import_defaults_action.dart 的唯一实现；
/// 进行中行内显示进度（「正在导入默认源 n/17」），完成后 SnackBar 报结果。
class _ImportRows extends StatefulWidget {
  const _ImportRows();

  @override
  State<_ImportRows> createState() => _ImportRowsState();
}

class _ImportRowsState extends State<_ImportRows> {
  bool _importingDefaults = false;
  String _importDefaultsProgress = '';

  Future<void> _importDefaults(AppState app) async {
    if (_importingDefaults) return;
    final messenger = ScaffoldMessenger.of(context);
    await runImportDefaultSources(
      app: app,
      messenger: messenger,
      onProgressState: (loading, progress) {
        if (!mounted) return;
        setState(() {
          _importingDefaults = loading;
          _importDefaultsProgress = progress;
        });
      },
      isMounted: () => mounted,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final brightness = Theme.of(context).brightness;
    // 行直接落在外层 _Section 卡片里，不再另套一层分组卡片。
    return Column(
      children: [
        AppleGroupRow(
          icon: Icons.add_rounded,
          iconColor: const Color(0xFF5856D6),
          title: '导入订阅',
          subtitle: '导入 TVBox JSON 订阅（链接 / 本地文件）',
          showChevron: true,
          onTap: () => showImportConfigSheet(context),
        ),
        Divider(
          height: AppleTokens.hairline,
          thickness: AppleTokens.hairline,
          color: AppleTokens.separator(brightness),
        ),
        AppleGroupRow(
          icon: Icons.download_rounded,
          iconColor: const Color(0xFFFF9500),
          title: '导入默认源',
          subtitle: _importingDefaults
              ? _importDefaultsProgress
              : '导入聚剧内置的点播源订阅',
          trailing: _importingDefaults
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          showChevron: !_importingDefaults,
          onTap: _importingDefaults ? null : () => _importDefaults(app),
        ),
      ],
    );
  }
}

Future<void> _showProfileHistory(BuildContext context, AppState app) async {
  final snapshots = app.profileHistory;
  final messenger = ScaffoldMessenger.of(context);
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('订阅历史（${snapshots.length}）'),
      content: SizedBox(
        width: 560,
        child: snapshots.isEmpty
            ? const Text('还没有历史快照。刷新或重新导入订阅时会自动保存上一版本。')
            : SizedBox(
                height: 360,
                child: ListView.separated(
                  itemCount: snapshots.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final snapshot = snapshots[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history_rounded),
                      title: Text(snapshot.name),
                      subtitle: Text(
                        '${_formatSnapshotTime(snapshot.savedAt)} · '
                        '${snapshot.siteCount} 源',
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          try {
                            await app.restoreProfileSnapshot(snapshot);
                            messenger.showSnackBar(
                              const SnackBar(content: Text('已回滚到该订阅版本')),
                            );
                          } catch (e) {
                            messenger.showSnackBar(
                              SnackBar(content: Text('回滚失败：$e')),
                            );
                          }
                        },
                        child: const Text('回滚'),
                      ),
                    );
                  },
                ),
              ),
      ),
      actions: [
        if (snapshots.isNotEmpty)
          TextButton(
            onPressed: () async {
              await app.clearProfileHistory();
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('清空历史'),
          ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

String _formatSnapshotTime(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
