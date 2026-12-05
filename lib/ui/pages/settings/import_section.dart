part of '../settings_page.dart';

/// 设置页「内容与订阅」分页里的「订阅配置」分组（Phase 4B 从
/// settings_page.dart 原样拆出来；行为不变）。
///
/// 订阅列表本身在 settings/source_widgets.dart（_ProfileTile /
/// _DepotGroupTile / _ProfileSummary）；导入入口是
/// lib/ui/widgets/import_sheet.dart 的 showImportConfigSheet，
/// 本地文件按钮走 settings/runtime_tiles.dart 的 _importLocal*，
/// 两者共用同一份选文件 + 导入逻辑。
Widget subscriptionConfigSection(BuildContext context, AppState app) {
  final theme = Theme.of(context);
  return _Section(
    title: '订阅配置',
    icon: Icons.playlist_add_check_rounded,
    collapsible: true,
    initiallyExpanded: false,
    trailing: Text(
      '${app.vodProfiles.length} 个',
      style: theme.textTheme.labelSmall,
    ),
    summary: _ProfileSummary(app: app),
    child: app.vodProfiles.isEmpty
        ? EmptyState(
            icon: Icons.inbox_outlined,
            title: '还没有配置',
            message: '导入 TVBox JSON 订阅开始使用',
            compact: true,
            action: FilledButton.tonalIcon(
              onPressed: () => showImportConfigSheet(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('导入订阅'),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  if (!kIsWeb) ...[
                    TextButton.icon(
                      onPressed: () =>
                          _importLocalJsonFile(context),
                      icon: const Icon(
                        Icons.file_open_outlined,
                        size: 17,
                      ),
                      label: Text(
                        _androidSettingsUi
                            ? '本地配置目录'
                            : '本地 JSON',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _importLocalPyFiles(context),
                      icon: const Icon(
                        Icons.code_rounded,
                        size: 17,
                      ),
                      label: const Text('本地 PY（可多选）'),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _importLocalPackage(context),
                      icon: const Icon(
                        Icons.folder_open_rounded,
                        size: 17,
                      ),
                      label: const Text('本地包'),
                    ),
                    TextButton.icon(
                      onPressed: () => _importLocalPackage(
                        context,
                        zip: true,
                      ),
                      icon: const Icon(
                        Icons.archive_outlined,
                        size: 17,
                      ),
                      label: const Text('本地包 ZIP'),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _showProfileHistory(context, app),
                      icon: const Icon(
                        Icons.history_rounded,
                        size: 17,
                      ),
                      label: Text(
                        '订阅历史（${app.profileHistory.length}）',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: app.vodProfiles.length < 2
                          ? null
                          : () => _exportMerged(context),
                      icon: const Icon(
                        Icons.merge_rounded,
                        size: 17,
                      ),
                      label: const Text('合并导出'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              for (final profile
                  in app.standaloneVodProfiles) ...[
                _ProfileTile(profile: profile, app: app),
                const SizedBox(height: 8),
              ],
              for (final group in app.depotGroups) ...[
                _DepotGroupTile(group: group, app: app),
                const SizedBox(height: 8),
              ],
            ],
          ),
  );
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
