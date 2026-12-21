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
import 'package:juju/ui/pages/search_page.dart';
import 'package:juju/ui/shell/app_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in safe-area test: $url');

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

/// v3.0.0 实机反馈：搜索页大标题「搜索」被画到状态栏下面，顶部被裁、
/// 与通知图标重叠；根 Tab 页（搜索 / 追片 / 设置）都没有留状态栏安全区。
/// v3.0.1 在 AppShell 给根 Tab 页包 SafeArea（top），底栏本来就有
/// SafeArea（top: false）负责底部导航栏。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-safe-area-');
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

  /// 模拟一台刘海屏手机：390×844，状态栏 47dp、手势导航区 34dp。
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

  testWidgets('搜索大标题在状态栏下面，不被裁切', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    // v3.0.3：标题栏固定在滚动区外面，不再是 CustomScrollView 的后代。
    final title = find.descendant(
      of: find.byType(SearchPage),
      matching: find.text('搜索'),
    );
    expect(title, findsOneWidget);
    expect(tester.getTopLeft(title).dy, greaterThanOrEqualTo(47.0));
  });

  testWidgets('追片大标题在状态栏下面，不被裁切', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    await tester.tap(tabButton('追片'));
    await tester.pumpAndSettle();

    final titles = find.text('追片');
    expect(titles, findsNWidgets(2)); // 页标题 + 底栏标签
    expect(tester.getTopLeft(titles.first).dy, greaterThanOrEqualTo(47.0));
  });

  testWidgets('设置大标题在状态栏下面，不被裁切', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    await tester.tap(tabButton('设置'));
    await tester.pumpAndSettle();

    final titles = find.text('设置');
    expect(titles, findsWidgets);
    expect(tester.getTopLeft(titles.first).dy, greaterThanOrEqualTo(47.0));
  });

  testWidgets('底部 Tab 栏在系统导航栏上面，不贴底边', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    final searchTab = tabButton('搜索');
    expect(searchTab, findsOneWidget);
    // 844 高 − 34 手势区 = 底栏底边最深到 810。
    expect(tester.getBottomRight(searchTab).dy, lessThanOrEqualTo(810.0));
  });
}
