import 'package:material_ui/material_ui.dart';

/// Apple HIG 视觉 token（v3.0.0 视觉稿定稿，见 `~/workspace/juju-ui-mockup-v3.0.0.html`）。
///
/// 所有颜色都有浅色 / 深色两个值，按语义命名；页面里禁止硬编码色值，
/// 需要颜色时一律从这里取。字体沿用 AppTheme 的 MiSans / 雅黑 UI，
/// 字号层级按苹果规范：大标题 28、标题 16、正文 14、脚注 12、备注 11。
class AppleTokens {
  const AppleTokens._();

  /// 强调色：浅色 #007AFF，深色 #0A84FF。
  static const Color accentLight = Color(0xFF007AFF);
  static const Color accentDark = Color(0xFF0A84FF);

  /// 成功绿（开关开启态）：#30D158。
  static const Color success = Color(0xFF30D158);

  /// 警告文字：浅色用深橙 #A85400（白底 5.34:1，浅灰底 4.65:1，均过 4.5:1），
  /// 深色用亮橙 #FF9F0A（深色底 8.27:1）。
  /// 警告圆点保持亮橙（装饰性，不承载文字信息）。
  /// 浅色次要文字 #8E8E93 与强调蓝 #007AFF 是苹果系统色本身不到 4.5:1，
  /// 已记为已知偏差，不擅自加深，保持原值。
  static Color warningText(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0xFFFF9F0A)
      : const Color(0xFFA85400);

  /// 键盘焦点高亮：强调色 18% 透明（Windows Tab 导航的 :focus-visible 等价处理）。
  static Color focusHighlight(Brightness brightness) =>
      accent(brightness).withValues(alpha: 0.18);

  /// 分组背景：浅色 #F2F2F7，深色纯黑 #000000。
  static const Color groupedBackgroundLight = Color(0xFFF2F2F7);
  static const Color groupedBackgroundDark = Color(0xFF000000);

  /// 卡片 / 分组底色：浅色白，深色 #1C1C1E。
  static const Color cardLight = Color(0xFFFFFFFF);
  static const Color cardDark = Color(0xFF1C1C1E);

  /// 主文字：浅色黑，深色白。
  static const Color textLight = Color(0xFF000000);
  static const Color textDark = Color(0xFFFFFFFF);

  /// 次要文字：浅色 #8E8E93，深色 #98989D。
  static const Color secondaryLight = Color(0xFF8E8E93);
  static const Color secondaryDark = Color(0xFF98989D);

  /// 分组标题 / 说明文字：浅色 #6C6C70，深色 #A1A1A6。
  static const Color captionLight = Color(0xFF6C6C70);
  static const Color captionDark = Color(0xFFA1A1A6);

  /// 细分隔线：浅色 #C6C6C8，深色 #38383A。
  static const Color separatorLight = Color(0xFFC6C6C8);
  static const Color separatorDark = Color(0xFF38383A);

  /// 未选中 chip 底：浅色 #E5E5EA，深色 #2C2C2E。
  static const Color chipLight = Color(0xFFE5E5EA);
  static const Color chipDark = Color(0xFF2C2C2E);

  /// 搜索框灰底（系统灰 118,118,128）：浅色 12% 透明，深色 24%。
  static Color searchField(Brightness brightness) =>
      const Color(0xFF767680)
          .withValues(alpha: brightness == Brightness.dark ? 0.24 : 0.12);

  /// 毛玻璃底栏底色：浅色 #F9F9F9，深色 #1C1C1E，均为 82% 不透明。
  static Color navBar(Brightness brightness) =>
      (brightness == Brightness.dark ? cardDark : const Color(0xFFF9F9F9))
          .withValues(alpha: 0.82);

  /// Windows 侧栏底色：浅色 #F5F5F7，深色 #1C1C1E。
  static Color sidebar(Brightness brightness) =>
      brightness == Brightness.dark ? cardDark : const Color(0xFFF5F5F7);

  /// 侧栏选中项底色：浅色黑 7%，深色白 8%。
  static Color sidebarSelected(Brightness brightness) =>
      (brightness == Brightness.dark ? Colors.white : Colors.black).withValues(
        alpha: brightness == Brightness.dark ? 0.08 : 0.07,
      );

  static Color accent(Brightness brightness) =>
      brightness == Brightness.dark ? accentDark : accentLight;

  static Color groupedBackground(Brightness brightness) =>
      brightness == Brightness.dark
      ? groupedBackgroundDark
      : groupedBackgroundLight;

  static Color card(Brightness brightness) =>
      brightness == Brightness.dark ? cardDark : cardLight;

  static Color text(Brightness brightness) =>
      brightness == Brightness.dark ? textDark : textLight;

  static Color secondaryText(Brightness brightness) =>
      brightness == Brightness.dark ? secondaryDark : secondaryLight;

  static Color caption(Brightness brightness) =>
      brightness == Brightness.dark ? captionDark : captionLight;

  static Color separator(Brightness brightness) =>
      brightness == Brightness.dark ? separatorDark : separatorLight;

  static Color chip(Brightness brightness) =>
      brightness == Brightness.dark ? chipDark : chipLight;

  // ---------- 圆角 ----------
  /// 分组列表圆角 14。
  static const double radiusGroup = 14;

  /// 内容卡片 / 海报圆角 12。
  static const double radiusCard = 12;

  /// 弹窗 / 弹层圆角 20。
  static const double radiusSheet = 20;

  /// 搜索框圆角 12。
  static const double radiusSearch = 12;

  /// 分段控件容器圆角 10，选中段圆角 8。
  static const double radiusSegmented = 10;
  static const double radiusSegmentedSelected = 8;

  /// 设置行图标色块：30×30，圆角 7。
  static const double iconTileSize = 30;
  static const double iconTileRadius = 7;

  // ---------- 字号 ----------
  /// 大标题 28 加粗。
  static const double largeTitleSize = 28;

  /// 标题 16。
  static const double titleSize = 16;

  /// 正文 14。
  static const double bodySize = 14;

  /// 脚注 12。
  static const double footnoteSize = 12;

  /// 备注 11。
  static const double captionSize = 11;

  /// 细分隔线 0.5px。
  static const double hairline = 0.5;

  /// 毛玻璃模糊半径 20。
  static const double blurRadius = 20;
}
