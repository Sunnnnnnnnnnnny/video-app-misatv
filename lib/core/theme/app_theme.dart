import 'package:material_ui/material_ui.dart';

import 'apple_tokens.dart';

class AppTheme {
  /// 标题字体。
  ///
  /// 全功能版用 MiSans（小米 HyperOS 默认字体，免费商用），随包只带
  /// 400/500/700 三个字重（每个 TTF 压缩后约 5.2 MB）。代码里写到 600/800
  /// 的地方由字体匹配回退到最近字重。
  static String? get fontFamily => 'MiSans';

  /// MiSans 不含 emoji / 部分生僻符号，交给系统字体兜底。
  static const List<String> fontFamilyFallback = [
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Segoe UI',
    'Segoe UI Emoji',
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  /// 正文 / 控件字体：Windows 自带的「微软雅黑 UI」。
  ///
  /// MiSans 的字面偏细，Windows 又只有灰度抗锯齿（没有 ClearType 的着色渲染），
  /// 在 125% / 150% 这类分数缩放下，13-14px 的笔画常常只剩 1 个物理像素，
  /// 观感就是「虚」。雅黑 UI 是为小字号屏幕阅读设计的字体，同字号下笔画更实、
  /// 字面更紧凑；标题继续用 MiSans 保持品牌观感。
  static const String bodyFontFamily = 'Microsoft YaHei UI';

  static const List<String> bodyFontFamilyFallback = [
    'Microsoft YaHei',
    // 全功能版回退到随包 MiSans；TV 版没有该字体，会继续往后面的系统字体找。
    'MiSans',
    'Segoe UI',
    'Segoe UI Emoji',
  ];

  /// 主题色作**前景**（文字 / 图标 / 描边）时的颜色。
  ///
  /// v3.0.0 起默认强调色是 Apple 蓝 #007AFF，浅色主题直接画在白底上
  /// 也足够清晰，不再压暗。
  static Color accentForeground(ColorScheme scheme) => scheme.primary;

  static ThemeData build(Color seed, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
          // v3.0.0 Apple 视觉：分组底 #F2F2F7 / 纯黑，卡片白 / #1C1C1E。
          surface: AppleTokens.card(brightness),
        ).copyWith(
          primary: seed,
          secondary: seed,
          // 白字压在浅色（粉彩）强调色上看不清，按亮度选字色：
          // Apple 蓝这类饱和色用白字，粉彩用深字。
          onPrimary: seed.computeLuminance() > 0.35
              ? const Color(0xFF10160E)
              : Colors.white,
          outlineVariant: AppleTokens.separator(brightness),
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: AppleTokens.groupedBackground(brightness),
      splashFactory: InkRipple.splashFactory,
    );

    // 标题沿用 MiSans；正文 / 标签在下面换成雅黑 UI（字重更实，小字号更清楚）。
    final applied = base.textTheme.apply(
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
    final text = applied.copyWith(
      // Apple 大标题：28pt 加粗（搜索 / 追片 / 设置三页的页标题）。
      headlineLarge: applied.headlineLarge?.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: AppleTokens.largeTitleSize,
        letterSpacing: -0.4,
        height: 1.2,
      ),
      headlineMedium: applied.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        fontSize: 24,
        letterSpacing: -0.6,
      ),
      headlineSmall: applied.headlineSmall?.copyWith(
        fontWeight: FontWeight.w800,
        fontSize: 22,
        letterSpacing: -0.4,
      ),
      titleLarge: applied.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: 20,
        letterSpacing: -0.2,
      ),
      titleMedium: applied.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        fontSize: 14,
      ),
      titleSmall: applied.titleSmall?.copyWith(
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
      // 正文 / 标签换成雅黑 UI：见 [bodyFontFamily] 的说明。
      bodyLarge: applied.bodyLarge?.copyWith(
        fontFamily: bodyFontFamily,
        fontFamilyFallback: bodyFontFamilyFallback,
        fontWeight: FontWeight.w500,
        fontSize: 14,
        height: 1.5,
      ),
      bodyMedium: applied.bodyMedium?.copyWith(
        fontFamily: bodyFontFamily,
        fontFamilyFallback: bodyFontFamilyFallback,
        fontWeight: FontWeight.w500,
        fontSize: 12,
        height: 1.5,
      ),
      bodySmall: applied.bodySmall?.copyWith(
        fontFamily: bodyFontFamily,
        fontFamilyFallback: bodyFontFamilyFallback,
        fontWeight: FontWeight.w500,
        fontSize: 11,
        height: 1.45,
      ),
      labelLarge: applied.labelLarge?.copyWith(
        fontFamily: bodyFontFamily,
        fontFamilyFallback: bodyFontFamilyFallback,
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
      labelMedium: applied.labelMedium?.copyWith(
        fontFamily: bodyFontFamily,
        fontFamilyFallback: bodyFontFamilyFallback,
        fontWeight: FontWeight.w600,
        fontSize: 11,
      ),
      labelSmall: applied.labelSmall?.copyWith(
        fontFamily: bodyFontFamily,
        fontFamilyFallback: bodyFontFamilyFallback,
        fontWeight: FontWeight.w500,
        fontSize: 10,
      ),
    );

    return base.copyWith(
      textTheme: text,
      primaryTextTheme: base.primaryTextTheme.apply(
        fontFamily: bodyFontFamily,
        fontFamilyFallback: bodyFontFamilyFallback,
      ),
      // v3.0.0 Apple 视觉：按钮 12 圆角。
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppleTokens.radiusCard),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppleTokens.radiusCard),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppleTokens.radiusCard),
          ),
        ),
      ),
      dividerColor: AppleTokens.separator(brightness),
      dividerTheme: DividerThemeData(
        color: AppleTokens.separator(brightness),
        thickness: AppleTokens.hairline,
        space: 1,
      ),
      // iOS 开关：开启态成功绿 #30D158，白色滑块，无描边。
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppleTokens.success
              : (isDark ? const Color(0xFF39393D) : const Color(0xFFE9E9EA)),
        ),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: AppleTokens.card(brightness),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppleTokens.radiusCard),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      dialogTheme: DialogThemeData(
        // material_ui 1.12 起弹窗遮罩默认 54%→32%，钉回迁移前 black54 保零变化。
        barrierColor: Colors.black54,
        backgroundColor: AppleTokens.card(brightness),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppleTokens.radiusSheet),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        // 同上：底栏遮罩钉回迁移前 black54。
        modalBarrierColor: Colors.black54,
        backgroundColor: AppleTokens.card(brightness),
        modalBackgroundColor: AppleTokens.card(brightness),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppleTokens.radiusSheet),
          ),
        ),
        showDragHandle: true,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppleTokens.searchField(brightness),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppleTokens.radiusSearch),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppleTokens.radiusSearch),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppleTokens.radiusSearch),
          borderSide: BorderSide(color: seed, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFF2B3327)
            : const Color(0xFF25301F),
        contentTextStyle: const TextStyle(
          fontFamily: bodyFontFamily,
          fontFamilyFallback: bodyFontFamilyFallback,
          color: Colors.white,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        side: BorderSide.none,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        // v3.0.0 Apple 视觉：未选中 chip 用系统灰 #E5E5EA / #2C2C2E。
        backgroundColor: AppleTokens.chip(brightness),
        selectedColor: isDark ? null : scheme.secondaryContainer,
        labelStyle: isDark
            ? const TextStyle(
                fontFamily: bodyFontFamily,
                fontFamilyFallback: bodyFontFamilyFallback,
                fontWeight: FontWeight.w600,
                fontSize: 12,
              )
            : TextStyle(
                fontFamily: bodyFontFamily,
                fontFamilyFallback: bodyFontFamilyFallback,
                fontWeight: FontWeight.w600,
                fontSize: 12,
                color: WidgetStateColor.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? scheme.onSecondaryContainer
                      : scheme.onSurface,
                ),
              ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(seed.withValues(alpha: 0.28)),
        radius: const Radius.circular(8),
        thickness: const WidgetStatePropertyAll(5),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.windows: _SoftFadePageTransitionsBuilder(),
          TargetPlatform.linux: _SoftFadePageTransitionsBuilder(),
          TargetPlatform.macOS: _SoftFadePageTransitionsBuilder(),
          TargetPlatform.android: _SoftFadePageTransitionsBuilder(),
          TargetPlatform.iOS: _SoftFadePageTransitionsBuilder(),
        },
      ),
    );
  }
}

/// 只做透明度过渡，避免整页位移带来的逐帧重绘。
class _SoftFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const _SoftFadePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: Curves.easeOut,
        reverseCurve: Curves.easeIn,
      ),
      child: child,
    );
  }
}
