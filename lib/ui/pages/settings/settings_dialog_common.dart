// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'package:material_ui/material_ui.dart';

void settingsSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// 列表行尾的紧凑图标按钮（编辑 / 删除）。
class SettingsRowIconButton extends StatelessWidget {
  const SettingsRowIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      color: theme.colorScheme.onSurface.withValues(alpha: 0.70),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      // 图标本身 18px，但点击热区必须 ≥44×44pt（检查单第 1 条）。
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    );
  }
}
