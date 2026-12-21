import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/shell/app_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in bottom-nav-icons test: $url');

  @override
  Future<HttpResponseText?> probeText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    int maxBytes = 32 << 10,
    bool skipBinaryMedia = false,
    bool useDoh = false,
  }) async => null;
}

Future<AppState> _newApp() async {
  final tokens = <String, String>{};
  final source = SourceService(
    CmsSource(_FakeHttp()),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    JarSpiderService(
      driveTokens: () => tokens,
      driveSeed: () => {},
      http: _FakeHttp(),
    ),
  );
  return AppState(
    store: await LocalStore.create(),
    http: _FakeHttp(),
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
}

/// 用户 2026-12-06 15:26 截图反馈：底栏搜索 / 追片 / 设置三个图标看起
/// 来大小不一样。原因是三项混了两种风格：搜索两边都是实心的
/// `search_rounded`（没有描边态），追片是 `bookmark_rounded` 配
/// `bookmark_outline_rounded`，设置是 `settings_rounded` 配非 rounded
/// 的 `settings_outlined`；实心比描边看着大、看着重。改成默认家族的
/// 实心 / 描边成对（search / bookmark / settings），名义尺寸保持 24，
/// 文字和颜色不动。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-nav-icons-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => supportDir.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    if (await supportDir.exists()) {
      await supportDir.delete(recursive: true);
    }
  });

  Future<void> pumpPhoneShell(WidgetTester tester, AppState app) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 47, bottom: 34),
            ),
            child: AppShell(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 底部 Tab 栏里某 Tab 的按钮（页内同名标题不在 InkWell 里）。
  Finder tabButton(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(InkWell));

  /// 底部 Tab 栏里某 Tab 当前显示的图标。
  IconData tabIcon(WidgetTester tester, String label) {
    final icon = find.descendant(
      of: tabButton(label),
      matching: find.byType(Icon),
    );
    expect(icon, findsOneWidget);
    return tester.widget<Icon>(icon).icon!;
  }

  double tabIconSize(WidgetTester tester, String label) {
    final icon = find.descendant(
      of: tabButton(label),
      matching: find.byType(Icon),
    );
    expect(icon, findsOneWidget);
    return tester.widget<Icon>(icon).size ?? -1;
  }

  testWidgets('三项图标名义尺寸一致，都是 24', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    for (final label in ['搜索', '追片', '设置']) {
      expect(tabIconSize(tester, label), 24);
    }
  });

  testWidgets('选中是实心、未选中是描边，三项是同家族的成对图标', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    // 初始在搜索页：搜索实心，其余描边。
    expect(tabIcon(tester, '搜索'), Icons.search);
    expect(tabIcon(tester, '追片'), Icons.bookmark_outlined);
    expect(tabIcon(tester, '设置'), Icons.settings_outlined);

    // 切到追片：追片变实心，搜索变回描边，设置仍是描边。
    await tester.tap(tabButton('追片'));
    await tester.pumpAndSettle();
    expect(tabIcon(tester, '搜索'), Icons.search_outlined);
    expect(tabIcon(tester, '追片'), Icons.bookmark);
    expect(tabIcon(tester, '设置'), Icons.settings_outlined);

    // 切到设置：设置变实心，其余描边。
    await tester.tap(tabButton('设置'));
    await tester.pumpAndSettle();
    expect(tabIcon(tester, '搜索'), Icons.search_outlined);
    expect(tabIcon(tester, '追片'), Icons.bookmark_outlined);
    expect(tabIcon(tester, '设置'), Icons.settings);

    // 切回搜索，恢复初始态。
    await tester.tap(tabButton('搜索'));
    await tester.pumpAndSettle();
    expect(tabIcon(tester, '搜索'), Icons.search);
    expect(tabIcon(tester, '追片'), Icons.bookmark_outlined);
    expect(tabIcon(tester, '设置'), Icons.settings_outlined);
  });
}
