import 'package:material_ui/material_ui.dart';

class EmptyState extends StatefulWidget {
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
  State<EmptyState> createState() => _EmptyStateState();
}

class _EmptyStateState extends State<EmptyState> {
  /// 可用高度不足 200px 时自动用紧凑样式（小图标、小 padding）。
  bool _tight = false;
  bool _measureScheduled = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final useCompact = widget.compact || _tight;
    // 注意：这里不能用 LayoutBuilder 测可用高度——EmptyState 常是
    // SliverFillRemaining 的直接子级，而 SliverFillRemaining 布局时会向
    // 子级查询内在高度（getMaxIntrinsicHeight），LayoutBuilder 在 debug
    // 下会因此抛异常（LayoutBuilder does not support returning intrinsic
    // dimensions），导致所有泵起相关页面的单测失败。所以改成布局后量一次
    // 本组件实际拿到的约束（constraints.maxHeight），再矮也包一层内部
    // 滚动，保证任何高度都不溢出；高度够时观感与原来一样。
    if (!_measureScheduled) {
      _measureScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _measureScheduled = false;
        _measure();
      });
    }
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
            widget.icon,
            size: useCompact ? 24 : 30,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          widget.title,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
        if (widget.message != null && widget.message!.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            widget.message!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
              height: 1.5,
            ),
          ),
        ],
        if (widget.action != null) ...[
          const SizedBox(height: 18),
          widget.action!,
        ],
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
  }

  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    // 约束的最大高度就是本组件的可用高度（SliverFillRemaining 子级是
    // 紧约束，等于剩余高度；固定高度盒子同理；无界约束是 infinity，不紧凑）。
    final maxH = box.constraints.maxHeight;
    final tight = maxH.isFinite && maxH < 200;
    if (tight != _tight) setState(() => _tight = tight);
  }
}
