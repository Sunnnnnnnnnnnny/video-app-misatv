import 'package:material_ui/material_ui.dart';

import '../../core/theme/apple_tokens.dart';

/// 两级手风琴的一行：标题 + 多行小字副标题 + 右侧操作 + 旋转箭头，
/// 点一下展开 / 收起下面的内容。
///
/// 搜索页「源 / 站点」选择器与设置页「订阅与站点」列表共用同一组件：
/// 外层一行是当前选择（收着的），点开展开下一级；下一级里一次只展开一个。
class AccordionRow extends StatelessWidget {
  const AccordionRow({
    super.key,
    this.icon,
    this.iconColor,
    required this.title,
    this.titleSize = AppleTokens.bodySize,
    this.titleWeight = FontWeight.w600,
    this.titleColor,
    this.subtitleLines = const [],
    this.subtitleSize = AppleTokens.captionSize,
    this.trailing,
    required this.expanded,
    required this.onTap,
    this.body,
    this.enabled = true,
    this.bodyPadding = const EdgeInsets.fromLTRB(14, 4, 14, 10),
  });

  final IconData? icon;
  final Color? iconColor;
  final String title;
  final double titleSize;
  final FontWeight titleWeight;
  final Color? titleColor;

  /// 副标题每行单独一行显示（如「68 站点 · 68 可用」「上次刷新 12:28」）。
  final List<String> subtitleLines;
  final double subtitleSize;

  /// 标题行右侧的操作（如刷新 / 编辑 / 删除小按钮）；给了也不影响箭头。
  final Widget? trailing;

  final bool expanded;
  final VoidCallback onTap;

  /// 展开时显示的内容；为空时只做展开 / 收起，不显示额外区域。
  final Widget? body;

  /// 关闭时整行置灰、点按无反应（搜索全部站打开时源 / 站点选择器用）。
  final bool enabled;

  final EdgeInsets bodyPadding;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final secondary = AppleTokens.secondaryText(brightness);
    // 无障碍：整行是一个按钮，并把展开 / 收起状态暴露给读屏
    // （aria-expanded 的 Flutter 等价处理）。InkWell 自带按钮语义与按压态，
    // 不用裸 GestureDetector 包 Container。
    // 键盘焦点：InkWell 可 Tab 聚焦，focusColor 是 Windows 上可见的焦点高亮。
    final content = Semantics(
      button: true,
      expanded: expanded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            focusColor: AppleTokens.focusHighlight(brightness),
            onTap: enabled ? onTap : null,
            // 点击热区至少 44pt：标题行本身约 43pt，minHeight 兜底 44；
            // 有副标题时自然更高；字号放大会把行撑高，不裁切。
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: AppleTokens.iconTileSize,
                      height: AppleTokens.iconTileSize,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: iconColor ?? AppleTokens.accent(brightness),
                        borderRadius: BorderRadius.circular(
                          AppleTokens.iconTileRadius,
                        ),
                      ),
                      child: Icon(icon, size: 17, color: Colors.white),
                    ),
                    const SizedBox(width: 11),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: titleSize,
                            fontWeight: titleWeight,
                            color: titleColor,
                          ),
                        ),
                        for (final line in subtitleLines) ...[
                          const SizedBox(height: 1),
                          Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: subtitleSize,
                              color: secondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ],
                  const SizedBox(width: 4),
                  // 减弱动效：AnimatedRotation 是隐式动画，默认
                  // AnimationBehavior.normal，系统减弱动效开着时自动跳到终态。
                  AnimatedRotation(
                    turns: expanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: secondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded && body != null)
            Container(
              width: double.infinity,
              color: AppleTokens.searchField(brightness),
              padding: bodyPadding,
              child: body!,
            ),
        ],
      ),
    );
    return Opacity(opacity: enabled ? 1 : 0.45, child: content);
  }
}
