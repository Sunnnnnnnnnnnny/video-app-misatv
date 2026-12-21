// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../services/file_dialog_service.dart';
import '../../../services/relay/local_relay.dart';
import '../../../state/app_state.dart';
import '../../widgets/xunlei_login_dialog.dart';
import 'settings_dialog_common.dart';

Future<void> editBufferSettings(BuildContext context, AppState app) async {
  var minSec = app.playerSettings.bufferMinSec;
  var maxSec = app.playerSettings.bufferMaxSec;
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialog) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          title: const Text('播放缓冲'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '起播预缓冲 ${minSec.toStringAsFixed(1)} 秒',
                  style: theme.textTheme.bodyMedium,
                ),
                Slider(
                  value: minSec,
                  min: 0.2,
                  max: 10,
                  divisions: 49,
                  label: '${minSec.toStringAsFixed(1)}s',
                  onChanged: (v) => setDialog(() => minSec = v),
                ),
                Text(
                  '最大缓冲 ${maxSec.toStringAsFixed(0)} 秒',
                  style: theme.textTheme.bodyMedium,
                ),
                Slider(
                  value: maxSec,
                  min: 2,
                  max: 60,
                  divisions: 58,
                  label: '${maxSec.toStringAsFixed(0)}s',
                  onChanged: (v) => setDialog(() => maxSec = v),
                ),
                const SizedBox(height: 6),
                Text(
                  '只对内置 fvp 内核生效：预缓冲越大起播越稳，最大缓冲越大越抗卡顿，'
                  '代价是更多内存与流量；保存后立即应用到当前播放。',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('保存'),
            ),
          ],
        );
      },
    ),
  );
  if (saved != true) return;
  final fixedMax = maxSec < minSec + 0.5 ? minSec + 0.5 : maxSec;
  await app.setPlayerSettings(
    app.playerSettings.copyWith(
      bufferMinSec: minSec,
      bufferMaxSec: fixedMax,
      bufferTuned: true,
    ),
  );
  if (context.mounted) settingsSnack(context, '播放缓冲已更新，当前播放已应用');
}

/// 缓存容量上限：给固定档位，避免手填出离谱的值。
Future<void> pickStreamCacheSize(BuildContext context, AppState app) async {
  const options = [256, 512, 1024, 2048, 4096, 8192];
  final current = app.playerSettings.streamCacheMb;
  final picked = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('缓存容量上限'),
      children: [
        for (final mb in options)
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(mb),
            child: Row(
              children: [
                Icon(
                  mb == current
                      ? Icons.check_circle_rounded
                      : Icons.circle_outlined,
                  size: 18,
                  color: mb == current
                      ? Theme.of(ctx).colorScheme.primary
                      : Theme.of(ctx).disabledColor,
                ),
                const SizedBox(width: 10),
                Text(mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB'),
              ],
            ),
          ),
      ],
    ),
  );
  if (picked == null) return;
  await app.setPlayerSettings(
    app.playerSettings.copyWith(streamCacheMb: picked),
  );
  if (context.mounted) {
    settingsSnack(
      context,
      '缓存上限已设为 ${picked >= 1024 ? '${picked ~/ 1024} GB' : '$picked MB'}',
    );
  }
}

/// 清空边播缓存目录。
Future<void> clearStreamCache(BuildContext context) async {
  final bytes = await LocalRelay.instance.streamCacheBytes();
  if (!context.mounted) return;
  final size = bytes >= 1024 * 1024 * 1024
      ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('清空播放缓存'),
      content: Text('当前占用约 $size。清空后已缓存的分片会重新从网络拉取。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('清空'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  await LocalRelay.instance.clearStreamCache();
  if (context.mounted) settingsSnack(context, '播放缓存已清空');
}

Future<void> pickMagnetDownloadDir(BuildContext context, AppState app) async {
  final current = app.playerSettings.magnetDownloadDir;
  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('磁力下载位置'),
      content: Text(
        current.isEmpty
            ? '当前使用默认目录：应用数据目录/bt。\n\n'
                  '可指定其它文件夹；切换后新磁力任务会下载到新位置，'
                  '正在播放的任务会停止并需要重新打开。'
            : '当前目录：\n$current\n\n'
                  '切换后新磁力任务会下载到新位置，正在播放的任务会停止并需要重新打开。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop('reset'),
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop('pick'),
          child: const Text('选择文件夹'),
        ),
      ],
    ),
  );
  if (action == 'reset') {
    await app.setPlayerSettings(
      app.playerSettings.copyWith(magnetDownloadDir: ''),
    );
    if (context.mounted) settingsSnack(context, '已恢复默认磁力下载位置');
    return;
  }
  if (action != 'pick') return;
  final path = await FileDialogService.pickDirectory(
    confirmButtonText: '选择磁力下载目录',
  );
  if (path == null || path.trim().isEmpty) return;
  await app.setPlayerSettings(
    app.playerSettings.copyWith(magnetDownloadDir: path.trim()),
  );
  if (context.mounted) settingsSnack(context, '磁力下载位置已更新');
}

Future<void> editXunlei(BuildContext context, AppState app) async {
  final account = app.xunleiAccount;
  if (!account.loggedIn) {
    final ok = await showXunleiLoginDialog(context, app);
    if (ok && context.mounted) {
      settingsSnack(context, '迅雷云盘登录成功');
    }
    return;
  }
  final logout = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('迅雷云盘'),
      content: Text(
        '已登录：${account.displayName}\n\n'
        '磁力会先提交到迅雷云盘离线下载，云端完成后直接播放；'
        '云端失败或关闭该开关时自动回退 aria2。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('关闭'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('退出登录'),
        ),
      ],
    ),
  );
  if (logout == true) {
    await app.logoutXunlei();
    if (context.mounted) settingsSnack(context, '已退出迅雷云盘');
  }
}
