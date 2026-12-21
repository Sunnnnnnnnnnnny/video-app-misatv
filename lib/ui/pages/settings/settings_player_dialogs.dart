// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../state/app_scope.dart';
import '../../../models/player_fit.dart';
import '../../../models/user_data.dart';
import '../../../services/file_dialog_service.dart';
import '../../../services/mpv_extension.dart';
import '../../../services/player/external_players.dart';
import '../../../state/app_state.dart';
import 'settings_dialog_common.dart';
import 'settings_danmaku_dialogs.dart';
import 'settings_proxy_dialogs.dart';

Future<void> pickPlayerFit(BuildContext context, AppState app) async {
  final current = normalizePlayerFit(app.playerSettings.fit);
  final picked = await showDialog<PlayerFit>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('画面比例'),
      children: [
        for (final fit in playerFits)
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(fit),
            child: Row(
              children: [
                Icon(
                  current == fit
                      ? Icons.check_circle_rounded
                      : Icons.circle_outlined,
                  size: 20,
                  color: current == fit
                      ? Theme.of(ctx).colorScheme.primary
                      : null,
                ),
                const SizedBox(width: 10),
                Text(fit.label),
              ],
            ),
          ),
      ],
    ),
  );
  if (picked == null) return;
  await app.setPlayerSettings(app.playerSettings.copyWith(fit: picked.name));
}

Future<void> editAssrtToken(BuildContext context) async {
  final app = AppScope.of(context);
  final token = await showDialog<String>(
    context: context,
    builder: (_) => TokenDialog(initial: app.assrtToken),
  );
  if (token == null) return;
  await app.setAssrtToken(token);
  if (context.mounted) {
    settingsSnack(
      context,
      token.trim().isEmpty ? '已清空 assrt token' : '已保存 assrt token',
    );
  }
}

String defaultPlayerLabel(AppState app) {
  final id = app.playerSettings.defaultPlayer;
  if (id == kDefaultPlayerYaozhiMpv) return 'Yaozhi MPV';
  final path = app.playerSettings.defaultCustomPlayerPathValue;
  if (path.isNotEmpty) {
    for (final entry in app.playerSettings.externalPlayers) {
      if (entry.path.trim().toLowerCase() != path.toLowerCase()) continue;
      final name = entry.name.trim().isEmpty
          ? externalPlayerDisplayName(entry.path)
          : entry.name.trim();
      return externalPlayerExists(path) ? name : '$name（文件不存在）';
    }
    return externalPlayerDisplayName(path);
  }
  return '内置播放器';
}

Future<void> pickDefaultPlayer(BuildContext context, AppState app) async {
  final mpvInstalled = await MpvExtension.instance.isInstalled;
  if (!context.mounted) return;
  final current = app.playerSettings.defaultPlayer;
  final picked = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('默认播放器'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _DefaultPlayerTile(
                icon: Icons.desktop_windows_outlined,
                title: '内置播放器',
                subtitle: '流光 内置 fvp 内核',
                selected:
                    normalizeDefaultPlayer(current) == kDefaultPlayerBuiltin,
                onTap: () => Navigator.of(ctx).pop(kDefaultPlayerBuiltin),
              ),
              _DefaultPlayerTile(
                icon: Icons.play_circle_outline_rounded,
                title: 'Yaozhi MPV',
                subtitle: mpvInstalled
                    ? '已安装 · 独立 MPV 窗口'
                    : '未安装 · 播放时会回退到内置播放器',
                selected: current == kDefaultPlayerYaozhiMpv,
                onTap: () => Navigator.of(ctx).pop(kDefaultPlayerYaozhiMpv),
              ),
              for (final entry in app.playerSettings.externalPlayers)
                _DefaultPlayerTile(
                  icon: Icons.open_in_new_rounded,
                  title: entry.name.trim().isEmpty
                      ? externalPlayerDisplayName(entry.path)
                      : entry.name.trim(),
                  subtitle: externalPlayerExists(entry.path)
                      ? entry.path
                      : '文件不存在 · ${entry.path}',
                  selected: current == defaultCustomPlayerId(entry.path),
                  enabled: externalPlayerExists(entry.path),
                  onTap: () =>
                      Navigator.of(ctx).pop(defaultCustomPlayerId(entry.path)),
                ),
              if (app.playerSettings.externalPlayers.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '还没有自定义第三方播放器，可在上一项「自定义第三方播放器」里添加。',
                    style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onSurface
                          .withValues(alpha: 0.72),
                      height: 1.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
  if (picked == null || !context.mounted) return;
  await app.setPlayerSettings(
    app.playerSettings.copyWith(defaultPlayer: picked),
  );
  if (!context.mounted) return;
  settingsSnack(context, '默认播放器已设为 ${defaultPlayerLabel(app)}');
}

class _DefaultPlayerTile extends StatelessWidget {
  const _DefaultPlayerTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: enabled,
      leading: Icon(icon, size: 20),
      title: Text(title),
      subtitle: Text(
        subtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall,
      ),
      trailing: selected
          ? Icon(Icons.check_circle_rounded, color: theme.colorScheme.primary)
          : const Icon(Icons.circle_outlined, size: 18),
      onTap: enabled ? onTap : null,
    );
  }
}

Future<void> editExternalPlayers(BuildContext context) async {
  final app = AppScope.of(context);
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('自定义第三方播放器'),
      content: SizedBox(
        width: 560,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.6,
          ),
          child: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: app,
              builder: (ctx, _) {
                final entries = app.playerSettings.externalPlayers;
                if (entries.isEmpty) {
                  return Text(
                    '还没有添加播放器。点击下方「添加播放器」选择任意播放器 exe，'
                    '无需安装或在系统中注册；添加后会出现在播放器的「外部播放器」列表最前面。',
                    style: Theme.of(ctx).textTheme.bodySmall
                        ?.copyWith(height: 1.6),
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.play_circle_outline_rounded),
                        title: Text(
                          entry.name.trim().isEmpty
                              ? externalPlayerDisplayName(entry.path)
                              : entry.name,
                        ),
                        subtitle: Text(
                          externalPlayerExists(entry.path)
                              ? entry.path
                              : '文件不存在 · ${entry.path}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: '移除',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () =>
                              _removeExternalPlayer(ctx, app, entry),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('关闭'),
        ),
        FilledButton.tonalIcon(
          onPressed: () => _addExternalPlayers(ctx, app),
          icon: const Icon(Icons.add_rounded),
          label: const Text('添加播放器'),
        ),
      ],
    ),
  );
}

Future<void> _addExternalPlayers(BuildContext context, AppState app) async {
  List<String>? paths;
  try {
    paths = await FileDialogService.pickFiles(
      types: const [FileDialogService.exeType],
      confirmButtonText: '添加播放器',
    );
  } catch (e) {
    if (context.mounted) settingsSnack(context, '无法打开文件选择器：$e');
    return;
  }
  if (paths == null || paths.isEmpty) return;
  final entries = [...app.playerSettings.externalPlayers];
  final seen = {for (final entry in entries) entry.path.trim().toLowerCase()};
  var added = 0;
  for (final raw in paths) {
    final path = raw.trim();
    if (path.isEmpty || !seen.add(path.toLowerCase())) continue;
    entries.add(
      ExternalPlayerEntry(name: externalPlayerDisplayName(path), path: path),
    );
    added++;
  }
  if (added == 0) {
    if (context.mounted) settingsSnack(context, '选择的播放器已经在列表中了');
    return;
  }
  await app.setCustomExternalPlayers(entries);
  if (context.mounted) settingsSnack(context, '已添加 $added 个播放器');
}

Future<void> _removeExternalPlayer(
  BuildContext context,
  AppState app,
  ExternalPlayerEntry entry,
) async {
  final entries = [
    for (final item in app.playerSettings.externalPlayers)
      if (item.path.toLowerCase() != entry.path.toLowerCase()) item,
  ];
  await app.setCustomExternalPlayers(entries);
  if (app.playerSettings.defaultCustomPlayerPathValue.toLowerCase() ==
      entry.path.toLowerCase()) {
    await app.setPlayerSettings(
      app.playerSettings.copyWith(defaultPlayer: kDefaultPlayerBuiltin),
    );
  }
  if (context.mounted) {
    settingsSnack(
      context,
      '已移除 ${entry.name.trim().isEmpty ? externalPlayerDisplayName(entry.path) : entry.name}',
    );
  }
}

Future<void> editSubtitleApis(BuildContext context) async {
  final app = AppScope.of(context);
  final text = await showDialog<String>(
    context: context,
    builder: (_) => _SubtitleApiDialog(initial: app.customSubtitleApis),
  );
  if (text == null) return;
  await app.setCustomSubtitleApis(text);
  if (context.mounted) {
    final n = customLineCount(text);
    settingsSnack(context, n == 0 ? '已清空自定义字幕 API' : '已保存 $n 个自定义字幕接口');
  }
}

class _SubtitleApiDialog extends StatefulWidget {
  const _SubtitleApiDialog({required this.initial});
  final String initial;

  @override
  State<_SubtitleApiDialog> createState() => _SubtitleApiDialogState();
}

class _SubtitleApiDialogState extends State<_SubtitleApiDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('自定义字幕 API'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _ctrl,
                minLines: 6,
                maxLines: 12,
                decoration: const InputDecoration(
                  hintText:
                      '名称@https://example.com/sub?title={title}&ep={episode}',
                  helperText:
                      '每行一个。支持 {title} {year} {season} {episode} {rawName}；'
                      '接口可返回 JSON 候选列表，或直接返回 srt / ass / vtt / zip。',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'JSON 列表字段：url（必填）、title、language、format；'
                '也可以放在 data / results / subtitles / list 下。',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.72),
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 播放缓冲：起播预缓冲 + 最大缓冲（fvp 的 `bufferRange`）。
