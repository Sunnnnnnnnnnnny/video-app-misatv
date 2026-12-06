import 'package:flutter/material.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxH = constraints.maxHeight;
        // 完整内容约 183px 高；可用高度不足 200px 时自动用紧凑样式
        //（小图标、小 padding），让内容更可能一次放得下。
        final tight = maxH.isFinite && maxH < 200;
        final useCompact = compact || tight;
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: useCompact ? 46 : 64,
              height: useCompact ? 46 : 64,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(
                icon,
                size: useCompact ? 24 : 30,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (message != null && message!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
                  height: 1.5,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        );
        // 再矮也包一层内部滚动，保证任何高度都不溢出：
        // 高度够时 SingleChildScrollView 按内容自适应，观感与原来一样；
        // 横屏矮屏（剩余约 75px）时在框内滚动，而不是报溢出。
        // 外层 padding 也放进滚动区，避免固定 padding 把可用高度吃成负数。
        return Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 28,
                vertical: useCompact ? 12 : 48,
              ),
              child: content,
            ),
          ),
        );
      },
    );
  }
}
