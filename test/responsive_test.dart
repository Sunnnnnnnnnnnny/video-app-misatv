import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/utils/responsive.dart';

/// 平板断点 helper：shortestSide >= 600dp = 平板。
/// 纯函数测试，不依赖 widget 树。
void main() {
  test('断点：600dp 是平板，599dp 不是', () {
    expect(Responsive.isTablet(600), isTrue);
    expect(Responsive.isTablet(800), isTrue);
    expect(Responsive.isTablet(599), isFalse);
    expect(Responsive.isTablet(390), isFalse);
    expect(Responsive.tabletShortestSide, 600);
  });

  test('首页海报：平板卡片更窄，列数更多', () {
    expect(
      Responsive.homePosterMaxExtent(tablet: true),
      lessThan(Responsive.homePosterMaxExtent(tablet: false)),
    );
    expect(Responsive.homePosterMaxExtent(tablet: false), 188.0);
    // 800dp 宽平板：(800 - 2*28 - 14*(n-1)) / n <= 148 → 至少 5 列。
    final width = 800.0;
    final cols =
        ((width - 56 + 14) / (148 + 14)).floor();
    expect(cols, greaterThanOrEqualTo(5));
    // 1180dp 宽平板：至少 7 列。
    final wideCols =
        ((1180.0 - 56 + 14) / (148 + 14)).floor();
    expect(wideCols, greaterThanOrEqualTo(7));
  });

  test('设置页：平板内容更宽，手机不变', () {
    expect(Responsive.settingsMaxWidth(tablet: true), 1160.0);
    expect(Responsive.settingsMaxWidth(tablet: false), 1000.0);
  });
}
