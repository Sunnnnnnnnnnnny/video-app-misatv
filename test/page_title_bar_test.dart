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
import 'package:juju/ui/pages/library_page.dart';
import 'package:juju/ui/pages/search_page.dart';
import 'package:juju/ui/pages/settings_page.dart';
import 'package:juju/ui/shell/app_shell.dart';
import 'package:juju/ui/widgets/page_title_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in title-bar test: $url');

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

/// v3.0.3：三个根页面共用一个固定标题栏组件（PageTitleBar），标题栏
/// 固定在滚动区外面，不随页面滚动。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-title-bar-');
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

  testWidgets('三个根页面都用同一个 PageTitleBar 组件', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    // IndexedStack 里三个根页面都已构建（非当前页是 offstage，
    // 默认 finder 会跳过，所以这里显式不过滤）。
    expect(find.byType(PageTitleBar, skipOffstage: false), findsNWidgets(3));
    expect(
      find.descendant(
        of: find.byType(SearchPage, skipOffstage: false),
        matching: find.byType(PageTitleBar, skipOffstage: false),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(LibraryPage, skipOffstage: false),
        matching: find.byType(PageTitleBar, skipOffstage: false),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(SettingsPage, skipOffstage: false),
        matching: find.byType(PageTitleBar, skipOffstage: false),
      ),
      findsOneWidget,
    );
  });

  testWidgets('标题栏不在任何滚动区里', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    expect(
      find.descendant(
        of: find.byType(Scrollable, skipOffstage: false),
        matching: find.byType(PageTitleBar, skipOffstage: false),
      ),
      findsNothing,
    );
  });

  testWidgets('设置页滚动后标题仍可见，位置不动', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    await tester.tap(tabButton('设置'));
    await tester.pumpAndSettle();

    final title = find.descendant(
      of: find.byType(PageTitleBar),
      matching: find.text('设置'),
    );
    expect(title, findsOneWidget);
    final topBefore = tester.getTopLeft(title).dy;

    await tester.fling(
      find.byType(ListView).first,
      const Offset(0, -800),
      2000,
    );
    await tester.pumpAndSettle();

    expect(title, findsOneWidget);
    expect(
      tester.getTopLeft(title).dy,
      moreOrLessEquals(topBefore, epsilon: 0.5),
    );
  });

  testWidgets('PageTitleBar 用 headlineLarge 渲染大标题', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(useMaterial3: true),
        home: const Scaffold(
          body: PageTitleBar(
            title: '测试标题',
            subtitle: Text('副标题'),
            trailing: Text('右侧'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = find.text('测试标题');
    expect(title, findsOneWidget);
    // 大标题必须走主题 token，不写死字号 / 粗细（应用里 AppTheme 把
    // headlineLarge 定成 28pt 加粗，组件直接用它）。
    final context = tester.element(find.byType(PageTitleBar));
    expect(
      tester.widget<Text>(title).style,
      Theme.of(context).textTheme.headlineLarge,
    );
    expect(find.text('副标题'), findsOneWidget);
    expect(find.text('右侧'), findsOneWidget);
  });
}
