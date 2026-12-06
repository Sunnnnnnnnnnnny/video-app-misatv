import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/widgets/source_site_accordion.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in accordion test: $url');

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

List<SourceBean> _sites(
  String prefix,
  int count, {
  int specialIndex = -1,
  String specialName = '',
}) => List.generate(
  count,
  (i) => SourceBean(
    key: '$prefix-$i',
    name: i == specialIndex ? specialName : '$prefix$i',
    type: 1,
    api: 'https://example.com/$prefix/$i',
  ),
);

ConfigProfile _profile({
  required String id,
  required String name,
  required List<SourceBean> sites,
}) => ConfigProfile(
  id: id,
  name: name,
  url: '',
  rawJson: jsonEncode(SiteConfig(sites: sites).toJson()),
  importedAt: DateTime.now(),
  siteCount: sites.length,
);

/// 用户 2026-12-06 15:31 反馈：搜索页选择器展开老刘备 197 个站时，选中
/// 站（例如樱花）在下面很远处，要自己翻很久；且选中行只有加粗 + 强调蓝，
/// 不够明显。改成：选中行加强调色 8% 底色 + 行尾对勾；展开当前源时
/// 列表自动滚到选中行（选中行居中可见）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-accordion-');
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

  Future<void> pumpAccordion(WidgetTester tester, AppState app) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: const Scaffold(body: SourceSiteAccordion()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 选择器头（一行当前源 · 当前站点）的点按区。
  Finder headerButton(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(InkWell),
  );

  /// 选中行高亮底色的断言：强调色 8% 透明的圆角容器，只选中行有。
  Finder highlightBox() {
    final primary = ThemeData.light(useMaterial3: true).colorScheme.primary;
    return find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color ==
              primary.withValues(alpha: 0.08),
    );
  }

  testWidgets('展开当前源自动滚到选中站，选中行高亮', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    final sites = _sites('站点', 197, specialIndex: 150, specialName: '樱花');
    app.profiles = [
      _profile(id: 'laoliubei', name: '老刘备', sites: sites),
    ];
    await app.activateProfile('laoliubei');
    await app.setActiveSite('站点-150');
    await pumpAccordion(tester, app);

    // 展开前深处站点还没建出来。
    expect(find.text('樱花'), findsNothing);

    // 点选择器头，展开当前源。
    await tester.tap(headerButton('老刘备 · 樱花'));
    await tester.pumpAndSettle();

    // 选中行已滚进视口、居中可见。
    expect(find.text('樱花'), findsOneWidget);
    final listRect = tester.getRect(find.byType(ListView).first);
    expect(
      listRect.contains(tester.getCenter(find.text('樱花'))),
      isTrue,
    );
    // 选中行高亮：底色 + 行尾对勾，只此一行。
    expect(highlightBox(), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    // 已滚走：首行不在视口里。
    expect(find.text('站点0'), findsNothing);
  });

  testWidgets('选中站不在当前源列表里时不滚动，列表保持在顶部', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    final sites = _sites('站点', 197, specialIndex: 150, specialName: '樱花');
    app.profiles = [
      _profile(id: 'laoliubei', name: '老刘备', sites: sites),
    ];
    await app.activateProfile('laoliubei');
    // 选中站 key 不属于当前源：activeSite 回落到首站，不该滚。
    await app.setActiveSite('site-from-other-source');
    await pumpAccordion(tester, app);

    await tester.tap(headerButton('老刘备 · 站点0'));
    await tester.pumpAndSettle();

    expect(find.text('站点0'), findsOneWidget);
    expect(find.text('樱花'), findsNothing);
    // 回落的选中行（首站）仍有高亮对勾。
    expect(highlightBox(), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('切到别的源后新列表从顶部看，不追旧的选中位置', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    final sitesA = _sites('站点', 197, specialIndex: 150, specialName: '樱花');
    final sitesB = _sites('乙站', 197, specialIndex: 150, specialName: '乙站樱花');
    app.profiles = [
      _profile(id: 'laoliubei', name: '老刘备', sites: sitesA),
      _profile(id: 'xiaoma', name: '小马', sites: sitesB),
    ];
    await app.activateProfile('laoliubei');
    await app.setActiveSite('站点-150');
    await pumpAccordion(tester, app);

    await tester.tap(headerButton('老刘备 · 樱花'));
    await tester.pumpAndSettle();
    expect(find.text('樱花'), findsOneWidget);

    // 点小马行：先激活再展开；新源的选中站是首站，列表应从顶部看。
    await tester.tap(
      find.ancestor(of: find.text('小马'), matching: find.byType(InkWell)),
    );
    await tester.pumpAndSettle();
    expect(find.text('乙站0'), findsOneWidget);
    expect(find.text('乙站樱花'), findsNothing);
  });
}
