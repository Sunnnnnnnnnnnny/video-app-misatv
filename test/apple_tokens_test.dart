import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/theme/apple_tokens.dart';

void main() {
  group('AppleTokens（v2.1.0 视觉稿定稿）', () {
    test('强调色：浅色 #007AFF，深色 #0A84FF', () {
      expect(AppleTokens.accentLight, const Color(0xFF007AFF));
      expect(AppleTokens.accentDark, const Color(0xFF0A84FF));
      expect(AppleTokens.accent(Brightness.light), const Color(0xFF007AFF));
      expect(AppleTokens.accent(Brightness.dark), const Color(0xFF0A84FF));
    });

    test('分组底：浅色 #F2F2F7，深色纯黑', () {
      expect(
        AppleTokens.groupedBackground(Brightness.light),
        const Color(0xFFF2F2F7),
      );
      expect(
        AppleTokens.groupedBackground(Brightness.dark),
        const Color(0xFF000000),
      );
    });

    test('卡片：浅色白，深色 #1C1C1E', () {
      expect(AppleTokens.card(Brightness.light), const Color(0xFFFFFFFF));
      expect(AppleTokens.card(Brightness.dark), const Color(0xFF1C1C1E));
    });

    test('浅色与深色 token 不重合（除文字黑白互换外）', () {
      expect(
        AppleTokens.secondaryText(Brightness.light),
        isNot(AppleTokens.secondaryText(Brightness.dark)),
      );
      expect(
        AppleTokens.separator(Brightness.light),
        isNot(AppleTokens.separator(Brightness.dark)),
      );
      expect(
        AppleTokens.chip(Brightness.light),
        isNot(AppleTokens.chip(Brightness.dark)),
      );
    });

    test('搜索框灰底透明度：浅色 12%，深色 24%', () {
      expect(AppleTokens.searchField(Brightness.light).a, closeTo(0.12, 0.001));
      expect(AppleTokens.searchField(Brightness.dark).a, closeTo(0.24, 0.001));
    });

    test('毛玻璃底栏 82% 不透明', () {
      expect(AppleTokens.navBar(Brightness.light).a, closeTo(0.82, 0.001));
      expect(AppleTokens.navBar(Brightness.dark).a, closeTo(0.82, 0.001));
    });

    test('圆角：分组 14，卡片 12，弹层 20', () {
      expect(AppleTokens.radiusGroup, 14);
      expect(AppleTokens.radiusCard, 12);
      expect(AppleTokens.radiusSheet, 20);
    });

    test('字号层级：大标题 28 > 标题 16 > 正文 14 > 脚注 12 > 备注 11', () {
      expect(AppleTokens.largeTitleSize, 28);
      expect(AppleTokens.titleSize, 16);
      expect(AppleTokens.bodySize, 14);
      expect(AppleTokens.footnoteSize, 12);
      expect(AppleTokens.captionSize, 11);
    });
  });
}
