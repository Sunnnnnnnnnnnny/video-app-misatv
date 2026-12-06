import 'package:flutter/widgets.dart';

/// 平板 / 大屏断点与响应式布局参数。
///
/// 断点：`shortestSide >= 600dp` = 平板（与 Material 3 的 medium/expanded
/// 档位对齐）。手机布局一律按原逻辑走，只在平板上分支，行为保持一致。
class Responsive {
  const Responsive._();

  /// 平板断点（最短边 dp）。
  static const double tabletShortestSide = 600;

  /// 最短边达到平板断点即平板。
  static bool isTablet(double shortestSide) =>
      shortestSide >= tabletShortestSide;

  /// 按 BuildContext 判断（MediaQuery.sizeOf().shortestSide）。
  static bool isTabletContext(BuildContext context) =>
      isTablet(MediaQuery.sizeOf(context).shortestSide);

  /// 首页海报网格「自动列数」模式下的卡片最大宽度：
  /// 手机 188dp（约 3 列），平板 148dp（800dp 宽约 5 列，
  /// 1180dp 宽约 7 列），不改用户手动设定的固定列数。
  static double homePosterMaxExtent({required bool tablet}) =>
      tablet ? 148.0 : 188.0;

  /// 设置页居中内容的最大宽度：手机 1000dp，平板放宽到 1160dp。
  static double settingsMaxWidth({required bool tablet}) =>
      tablet ? 1160.0 : 1000.0;
}
