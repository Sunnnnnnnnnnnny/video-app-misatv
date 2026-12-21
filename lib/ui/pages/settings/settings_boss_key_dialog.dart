// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../models/user_data.dart';
import '../../../services/boss_key/boss_key_service.dart';
import '../../../state/app_state.dart';
import 'settings_dialog_common.dart';

Future<void> openBossKeySettings(BuildContext context, AppState app) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) =>
        _BossKeyDialog(initial: normalizeBossKey(app.playerSettings.bossKey)),
  );
  if (result == null) return;
  await app.setPlayerSettings(app.playerSettings.copyWith(bossKey: result));
  final ok = await BossKeyService.instance.applyBossKey(result);
  if (!context.mounted) return;
  // 未设置是正常状态，不是失败。
  if (!isBossKeySet(result)) {
    settingsSnack(context, '老板键已关闭（不再占用任何全局热键）');
    return;
  }
  if (!ok) {
    // 冲突时必须说清楚：用户选了却没生效，比没设置更让人困惑。
    final detail = BossKeyService.instance.lastHotKeyError;
    settingsSnack(
      context,
      detail.isEmpty
          ? '${bossKeyLabel(result)} 不可用（可能被其它软件占用），请换一个组合'
          : '${bossKeyLabel(result)} 不可用：$detail',
    );
    return;
  }
  settingsSnack(context, '老板键已设为 ${bossKeyLabel(result)}');
}

class _BossKeyDialog extends StatefulWidget {
  const _BossKeyDialog({required this.initial});
  final String initial;

  @override
  State<_BossKeyDialog> createState() => _BossKeyDialogState();
}

class _BossKeyDialogState extends State<_BossKeyDialog> {
  late String _value = widget.initial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.60),
      height: 1.5,
    );
    return AlertDialog(
      title: const Text('老板键'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '按下后自动暂停视频并把软件收进系统托盘；再按一次老板键或点托盘图标，'
                '回到之前的播放状态与窗口形态（全屏回全屏、小窗回小窗）。',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
              ),
              const SizedBox(height: 8),
              Text(
                '默认不占用任何全局热键。选择一个组合后才会生效；'
                '若提示不可用，说明该组合已被其它软件占用，换一个即可。',
                style: hint,
              ),
              const SizedBox(height: 8),
              Text('沉浸观影模式下老板键不生效。', style: hint),
              const SizedBox(height: 14),
              for (final item in kBossKeyShortcuts)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(item.$2),
                  trailing: _value == item.$1
                      ? const Icon(Icons.check_circle_rounded, size: 20)
                      : null,
                  onTap: () => setState(() => _value = item.$1),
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
          onPressed: () => Navigator.of(context).pop(_value),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
