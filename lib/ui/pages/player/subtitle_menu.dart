import 'package:flutter/material.dart';

import '../../../services/subtitle/embedded_subtitle.dart';

/// 桌面内嵌字幕选单（#83）：关闭 / 自动（中文优先）/ 内嵌轨 / 外挂入口。
///
/// fork 适配：上游走 `player_sheet.dart`（绑 immersive/TV 遥控语义，fork 已删），
/// 这里改用与 fork 其他播放面板一致的底部面板 + ListTile，API 与返回契约不变。
Future<Map<String, String>?> showPlayerSubtitleMenu(
  BuildContext context, {
  required List<EmbeddedSubtitle> tracks,
  required String mode,
  required int? activeIndex,
  required String status,
}) {
  return showModalBottomSheet<Map<String, String>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) {
      Widget action(String key, String label, IconData icon, {String? hint}) {
        final selected = mode == key;
        final sub = selected && status.isNotEmpty ? status : hint;
        return ListTile(
          leading: Icon(selected ? Icons.check_circle_rounded : icon),
          title: Text(label),
          subtitle: sub == null ? null : Text(sub),
          onTap: () => Navigator.of(ctx).pop({'mode': key}),
        );
      }

      Widget section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(title, style: Theme.of(ctx).textTheme.titleSmall),
      );

      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('字幕', style: Theme.of(ctx).textTheme.titleMedium),
              ),
              action('off', '关闭字幕', Icons.subtitles_off_outlined),
              action(
                'auto',
                '自动选择',
                Icons.auto_awesome_outlined,
                hint: '优先简体中文、繁体中文',
              ),
              const Divider(),
              section('内嵌字幕'),
              if (tracks.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text('未检测到内嵌字幕'),
                ),
              for (final track in tracks)
                ListTile(
                  leading: Icon(
                    activeIndex == track.index
                        ? Icons.check_circle_rounded
                        : Icons.subtitles_outlined,
                    color: activeIndex == track.index
                        ? Theme.of(ctx).colorScheme.primary
                        : null,
                  ),
                  title: Text(track.displayName(tracks)),
                  subtitle: Text(
                    [
                      '轨道 ${track.index + 1}',
                      if (track.language.isNotEmpty &&
                          track.label != track.language)
                        track.language,
                      if (track.codec.isNotEmpty) track.codec.toUpperCase(),
                      if (track.isDefault) '默认',
                    ].join(' · '),
                  ),
                  onTap: () => Navigator.of(ctx).pop(track.choice(tracks)),
                ),
              const Divider(),
              section('外挂字幕'),
              action('local', '加载本地字幕', Icons.folder_open_rounded),
              action('online', '在线搜索字幕', Icons.search_rounded),
            ],
          ),
        ),
      );
    },
  );
}
