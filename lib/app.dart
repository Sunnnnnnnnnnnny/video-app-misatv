import 'package:material_ui/material_ui.dart';
// #88 迁移后 GlobalMaterial/GlobalCupertino 用 material_ui/cupertino_ui 的实现
//（与上游写法一致）；flutter_localizations 只留 GlobalWidgets，避免同名类冲突。
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;

import 'core/platform/window_service.dart';
import 'core/theme/app_theme.dart';
import 'state/app_scope.dart';
import 'state/app_state.dart';

import 'ui/shell/app_shell.dart';
import 'ui/widgets/app_backdrop.dart';
import 'ui/widgets/app_title_bar.dart';
import 'ui/widgets/update_gate.dart';

// B2 断环：AppScope/appTitleBarVisible/appNavigatorKey 已挪到
// state/app_scope.dart；此处 export 兼容既有测试 import 与上游对位，
// lib 内新代码请直接 import state/app_scope.dart。
export 'state/app_scope.dart';

class _AppTitleBarObserver extends NavigatorObserver {
  final Set<Route<dynamic>> _pages = <Route<dynamic>>{};

  void _sync() => appTitleBarVisible.value = _pages.length <= 1;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) {
      if (route.isFirst) {
        // 初始化 / 状态恢复时可能一次塞多条历史：以首条为根页面重算。
        _pages
          ..clear()
          ..add(route);
      } else {
        _pages.add(route);
      }
      _sync();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_pages.remove(route)) _sync();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_pages.remove(route)) _sync();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _pages.remove(oldRoute);
    if (newRoute is PageRoute) _pages.add(newRoute);
    _sync();
  }
}

final NavigatorObserver _titleBarObserver = _AppTitleBarObserver();

/// 业务数据变化仍通过 AppScope 通知页面，只有窗口配置变化才重建
/// MaterialApp（上游 94b532f 选择性合并；流光无沉浸模式，元组去掉该项）。
class WindowSettingsBuilder extends StatefulWidget {
  const WindowSettingsBuilder({
    super.key,
    required this.state,
    required this.builder,
  });

  final AppState state;
  final WidgetBuilder builder;

  @override
  State<WindowSettingsBuilder> createState() => _WindowSettingsBuilderState();
}

class _WindowSettingsBuilderState extends State<WindowSettingsBuilder> {
  (Color, ThemeMode, bool) get _settings {
    final app = widget.state;
    return (
      app.accentColor,
      app.themeMode,
      app.playerSettings.checkUpdatesOnStartup,
    );
  }

  late (Color, ThemeMode, bool) _previous;

  @override
  void initState() {
    super.initState();
    _previous = _settings;
    widget.state.addListener(_changed);
  }

  @override
  void didUpdateWidget(WindowSettingsBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.removeListener(_changed);
      widget.state.addListener(_changed);
    }
    _previous = _settings;
  }

  void _changed() {
    final next = _settings;
    if (_previous != next) setState(() => _previous = next);
  }

  @override
  void dispose() {
    widget.state.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class JuJuApp extends StatelessWidget {
  const JuJuApp({super.key, required this.state, this.rootBuilder});

  final AppState state;

  /// 根界面构造器。
  ///
  /// 默认为 [AppShell]。历史：TV 精简版曾有独立入口（已删除的 `main_tv.dart`），
  /// v3.0.0 起只剩这一个常规外壳。
  final Widget Function()? rootBuilder;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: WindowSettingsBuilder(
        state: state,
        builder: (context) {
          final seed = state.accentColor;
          return MaterialApp(
            title: '流光',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.build(seed, Brightness.light),
            darkTheme: AppTheme.build(seed, Brightness.dark),
            themeMode: state.themeMode,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            // 自绘标题栏放在 Navigator 之上：页面与弹窗都不会盖住窗口按钮。
            // 背景用 CustomPaint 直接画在内容之下（同一绘制层），见 AppBackdropPainter 注释。
            navigatorObservers: [_titleBarObserver],
            navigatorKey: appNavigatorKey,
            builder: (context, child) {
              final theme = Theme.of(context);
              Widget frame = CustomPaint(
                painter: AppBackdropPainter(
                  dark: theme.brightness == Brightness.dark,
                ),
                child: Column(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: appTitleBarVisible,
                      builder: (context, visible, _) => visible
                          ? const AppTitleBar()
                          : const SizedBox.shrink(),
                    ),
                    Expanded(child: child ?? const SizedBox.shrink()),
                  ],
                ),
              );
              return windowFrame(frame);
            },
            // 启动后检查 GitHub release，有新版本就弹窗（见 UpdateGate）。
            home: UpdateGate(
              enabled: state.playerSettings.checkUpdatesOnStartup,
              child: rootBuilder?.call() ?? const AppShell(),
            ),
          );
        },
      ),
    );
  }
}
