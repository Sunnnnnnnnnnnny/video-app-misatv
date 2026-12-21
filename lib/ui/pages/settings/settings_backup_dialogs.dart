// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../../state/app_scope.dart';
import '../../../models/site_config.dart';
import '../../../services/backup_data.dart';
import '../../../services/drive_login_service.dart';
import '../../../services/file_dialog_service.dart';
import '../../../state/app_state.dart';
import 'settings_dialog_common.dart';

Future<void> exportMerged(BuildContext context) async {
  final app = AppScope.of(context);
  final picked = await showDialog<Set<String>>(
    context: context,
    builder: (_) => _MergeExportDialog(profiles: app.vodProfiles),
  );
  if (picked == null || picked.isEmpty) return;
  try {
    final text = app.exportMergedConfig(picked);
    final path = await FileDialogService.saveText(
      suggestedName: 'juju-merged.json',
      text: text,
      type: FileDialogService.jsonType,
    );
    if (!context.mounted) return;
    settingsSnack(context, path == null ? '已取消导出' : '合并配置已保存到 $path');
  } catch (e) {
    if (context.mounted) settingsSnack(context, '合并导出失败：$e');
  }
}

Future<void> exportBackup(BuildContext context) async {
  final app = AppScope.of(context);
  try {
    final data = app.buildBackupData();
    final text = const JsonEncoder.withIndent('  ').convert(data);
    final stamp = DateTime.now();
    final name =
        'juju-backup-${stamp.year}'
        '${stamp.month.toString().padLeft(2, '0')}'
        '${stamp.day.toString().padLeft(2, '0')}-'
        '${stamp.hour.toString().padLeft(2, '0')}'
        '${stamp.minute.toString().padLeft(2, '0')}.json';
    final path = await FileDialogService.saveText(
      suggestedName: name,
      text: text,
      type: FileDialogService.backupType,
    );
    if (!context.mounted) return;
    settingsSnack(context, path == null ? '已取消导出' : '设置备份已保存到 $path');
  } catch (e) {
    if (context.mounted) settingsSnack(context, '导出备份失败：$e');
  }
}

Future<void> restoreBackup(BuildContext context) async {
  final app = AppScope.of(context);
  try {
    final path = await FileDialogService.pickFile(
      types: [FileDialogService.backupType],
    );
    if (path == null) return;
    final text = await FileDialogService.readText(path);
    final data = BackupData.parse(text);
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入设置备份？'),
        content: const Text(
          '会用备份内容覆盖当前的订阅档案、收藏、历史、播放设置与网盘 Cookie。\n'
          '备份文件里的网盘凭据是明文，请只导入你信任的文件。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('覆盖导入'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await app.restoreBackupData(data);
    if (!context.mounted) return;
    settingsSnack(context, '设置备份已导入');
  } catch (e) {
    if (context.mounted) settingsSnack(context, '导入备份失败：$e');
  }
}

String driveAccountsSubtitle(AppState app) {
  bool ready(String key) {
    final account = app.driveAccounts[key];
    return (account?.cookie ?? '').trim().isNotEmpty &&
        account?.extra['guest'] != 'true';
  }

  final signed = [
    for (final entry in driveProviderNames.entries)
      if (ready(entry.key)) entry.value,
  ];
  if (signed.isEmpty) {
    final stale = [
      for (final entry in driveProviderNames.entries)
        if (!AppState.isOptionalDriveProvider(entry.key) &&
            (app.driveAccounts[entry.key]?.cookie ?? '').trim().isNotEmpty &&
            app.driveAccounts[entry.key]?.extra['guest'] == 'true')
          entry.value,
    ];
    return stale.isEmpty
        ? '未登录 · 点击扫码或粘贴 Cookie/Token 配置夸克 / UC / 百度 / 115 / 哔哩 / 迅雷 / 光鸭'
        : '${stale.join(' / ')} 登录已失效，点击重新配置';
  }
  final usernames = [
    for (final entry in driveProviderNames.entries)
      if (ready(entry.key))
        (app.driveAccounts[entry.key]?.username ?? '').trim(),
  ].where((name) => name.isNotEmpty).toList();
  return '${signed.join(' / ')} 已登录'
      '${usernames.isEmpty ? '' : ' · ${usernames.join(' / ')}'}';
}

class _MergeExportDialog extends StatefulWidget {
  const _MergeExportDialog({required this.profiles});
  final List<ConfigProfile> profiles;

  @override
  State<_MergeExportDialog> createState() => _MergeExportDialogState();
}

class _MergeExportDialogState extends State<_MergeExportDialog> {
  late final Set<String> _selected = {
    for (final p in widget.profiles)
      if (p.rawJson.trim().isNotEmpty) p.id,
  };

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('合并导出配置'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '把勾选档案的源合并去重成一份 TVBox 订阅 JSON；不同档案的 jar / flags / 直播线路会一并带上。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final profile in widget.profiles)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _selected.contains(profile.id),
                        onChanged: profile.rawJson.trim().isEmpty
                            ? null
                            : (v) => setState(() {
                                if (v == true) {
                                  _selected.add(profile.id);
                                } else {
                                  _selected.remove(profile.id);
                                }
                              }),
                        title: Text(profile.name),
                        subtitle: Text('${profile.siteCount} 站点'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selected),
          child: const Text('导出'),
        ),
      ],
    );
  }
}
