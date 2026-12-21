import 'package:material_ui/material_ui.dart';

import '../../core/theme/apple_tokens.dart';

/// Apple 视觉共享组件（v3.0.0 视觉稿）：分组列表、分组行、分组标题、胶囊按钮。
///
/// 颜色 / 圆角 / 字号一律取 [AppleTokens]，页面不再各自拼样式。

/// 分组标题：13pt 半粗体说明灰，如「订阅与站点」「内容」。
class AppleSectionHeader extends StatelessWidget {
  const AppleSectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: AppleTokens.footnoteSize,
          fontWeight: FontWeight.w600,
          color: AppleTokens.caption(brightness),
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

/// iOS 设置式圆角分组：卡片底、14 圆角，行与行之间只有 0.5px 细线。
class AppleGroup extends StatelessWidget {
  const AppleGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final separated = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        separated.add(
          Divider(
            height: AppleTokens.hairline,
            thickness: AppleTokens.hairline,
            color: AppleTokens.separator(brightness),
          ),
        );
      }
      separated.add(children[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: AppleTokens.card(brightness),
        borderRadius: BorderRadius.circular(AppleTokens.radiusGroup),
      ),
      clipBehavior: Clip.antiAlias,
      // 透明 Material 隔开卡片底色与行内 InkWell/ListTile：
      // 否则水波纹画在更外层 Material 上被卡片底色盖住，
      // ListTile 还会触发 framework 断言（B1 smoke 暴露）。
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: separated,
        ),
      ),
    );
  }
}

/// 分组里的一行：30×30 彩色图标块 + 标题 + 说明 + 右侧值 / 箭头。
class AppleGroupRow extends StatelessWidget {
  const AppleGroupRow({
    super.key,
    this.icon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.value,
    this.onTap,
    this.trailing,
    this.showChevron = false,
  });

  final IconData? icon;

  /// 图标块底色；不传则用强调色。
  final Color? iconColor;

  final String title;
  final String? subtitle;

  /// 右侧值（如当前订阅 / 站点名），说明灰 16pt。
  final String? value;
  final VoidCallback? onTap;

  /// 自定义右侧控件（如开关）；给了就不再画箭头。
  final Widget? trailing;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return InkWell(
      onTap: onTap,
      child: Padding(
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
                    style: const TextStyle(
                      fontSize: AppleTokens.bodySize,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppleTokens.captionSize,
                        color: AppleTokens.secondaryText(brightness),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  value!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppleTokens.bodySize,
                    color: AppleTokens.secondaryText(brightness),
                  ),
                ),
              ),
            ],
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ] else if (showChevron) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: AppleTokens.secondaryText(brightness),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 胶囊按钮（宽屏搜索栏右上角的「源 / 站点」切换）：卡片底、细线描边、999 圆角。
class ApplePill extends StatelessWidget {
  const ApplePill({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: AppleTokens.card(brightness),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: AppleTokens.separator(brightness),
            width: AppleTokens.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: AppleTokens.footnoteSize,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 17,
              color: AppleTokens.secondaryText(brightness),
            ),
          ],
        ),
      ),
    );
  }
}
