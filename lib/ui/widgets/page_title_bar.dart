import 'package:material_ui/material_ui.dart';

/// 三个根页面（搜索 / 追片 / 设置）共用的固定大标题栏（v3.0.3）。
///
/// 标题栏本身不滚动：调用方把它放在滚动区外面（Column 上方固定 +
/// 下方 Expanded 滚动区）。视觉与原来写在各页里的标题完全一致：
/// 大标题用 `theme.textTheme.headlineLarge`（28pt 加粗，见
/// [AppTheme]），字号 / 粗细 / 颜色 / 左右边距都不变。
///
/// 左右边距各页现状不同（窄屏 18 / 宽屏 28，设置页 Android 14），
/// 由调用方通过 [padding] 按现状传进来；组件只管标题行的排布。
///
/// 各页用法：
/// - 搜索页：标题 + 右侧计数文字（[trailing]），结果态前面有返回按钮
///   （[leading]）；
/// - 追片页：标题 + 旁边的分段选择器（[trailing]，[expandTitle] 为
///   false、[trailingGap] 14，分段选择器紧跟标题后面）；
/// - 设置页：标题 + 下面一行副标题（[subtitle]）。
class PageTitleBar extends StatelessWidget {
  const PageTitleBar({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
    this.subtitle,
    this.expandTitle = true,
    this.trailingGap = 0,
    this.padding,
  });

  /// 大标题文字。
  final String title;

  /// 标题前的控件（搜索页结果态的返回按钮）。
  final Widget? leading;

  /// 标题后的控件（搜索页右侧的计数文字、追片页的分段选择器）。
  final Widget? trailing;

  /// 标题下的一行副标题（设置页「所有数据都只保存在这台设备上」）。
  final Widget? subtitle;

  /// 标题是否占满剩余宽度（true 时 [trailing] 顶到右边缘；追片页为
  /// false，分段选择器紧跟标题后面）。
  final bool expandTitle;

  /// 标题与 [trailing] 之间的间距（追片页 14）。
  final double trailingGap;

  /// 标题栏的外边距（含各页的左右边距与顶部 8px），调用方按现状传。
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleWidget = Text(title, style: theme.textTheme.headlineLarge);
    final Widget titleRow = Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 2)],
        if (expandTitle) Expanded(child: titleWidget) else titleWidget,
        if (trailing != null) ...[SizedBox(width: trailingGap), trailing!],
      ],
    );
    final Widget content = subtitle == null
        ? titleRow
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [titleRow, const SizedBox(height: 3), subtitle!],
          );
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(18, 8, 18, 0),
      child: content,
    );
  }
}
