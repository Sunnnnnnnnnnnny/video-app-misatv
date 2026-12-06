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
    useDoh = false,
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

/// 任务 16（用户 2026-12-06 16:01）：首页片库不再展示源的切换，只做当前源
/// 下健康站点的切换。
///
/// - 选择器只切站点：去掉源切换那一级，不再能从这里换源（源的切换只在
///   设置页的「源」分组里做，任务 15）。
/// - 选择器只列当前源下的健康站点（健康口径与任务 15 一致：可用且未冷却、
///   未被标记失败；没审计过、无失败记录的站按健康算）。
/// - 选择器头部仍显示当前源（只作标识，不可点切换）+ 当前站点；副标题写
///   该源的站点数（健康 / 可用）。
/// - 设置页的「站点」分组不受这条限制：那里是管理列表，展示该源的全部
///   站点并带健康标签（见 settings_site_list_test）。
/// - 「搜索全部站」开关、类型 chips、搜索行为都不动。
/// - 选中行高亮（底色 + 对勾）与展开自动定位（任务 5）保留，仍对健康列表生效。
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
  Finder headerButton(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(InkWell));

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
    app.profiles = [_profile(id: 'laoliubei', name: '老刘备', sites: sites)];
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
    expect(listRect.contains(tester.getCenter(find.text('樱花'))), isTrue);
    // 选中行高亮：底色 + 行尾对勾，只此一行。
    expect(highlightBox(), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    // 已滚走：首行不在视口里。
    expect(find.text('站点0'), findsNothing);
  });

  testWidgets('只列健康站点，不健康的站不出现', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    final sites = [
      const SourceBean(
        key: 'ok1',
        name: '好站',
        type: 1,
        api: 'https://ok1.example/api',
      ),
      const SourceBean(
        key: 'bad',
        name: '坏站',
        type: 1,
        api: 'https://bad.example/api',
      ),
      const SourceBean(
        key: 'cool',
        name: '冷却站',
        type: 1,
        api: 'https://cool.example/api',
      ),
    ];
    app.profiles = [_profile(id: 'p1', name: '源A', sites: sites)];
    await app.activateProfile('p1');
    await app.setActiveSite('ok1');
    // 片库健康口径只看熔断器：失败 1 次 → 最近失败（不健康）；
    // 失败 2 次 → 冷却中（不健康）；没失败过 → 健康。
    final configSites = app.config!.sites;
    app.searchService.markSiteFailed(
      configSites.firstWhere((s) => s.key == 'bad'),
      'fail 1',
    );
    final coolSite = configSites.firstWhere((s) => s.key == 'cool');
    app.searchService.markSiteFailed(coolSite, 'fail 1');
    app.searchService.markSiteFailed(coolSite, 'fail 2');
    await pumpAccordion(tester, app);

    await tester.tap(headerButton('源A · 好站'));
    await tester.pumpAndSettle();

    expect(find.text('好站'), findsOneWidget);
    expect(find.text('坏站'), findsNothing);
    expect(find.text('冷却站'), findsNothing);
    // 副标题：健康 / 可用。
    expect(find.textContaining('1 / 3 个健康'), findsOneWidget);
  });

  testWidgets('没有源切换：展开后只有站点行', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    final sitesA = _sites('站点', 5);
    final sitesB = _sites('乙站', 5);
    app.profiles = [
      _profile(id: 'laoliubei', name: '老刘备', sites: sitesA),
      _profile(id: 'xiaoma', name: '小马', sites: sitesB),
    ];
    await app.activateProfile('laoliubei');
    await app.setActiveSite('站点-0');
    await pumpAccordion(tester, app);

    await tester.tap(headerButton('老刘备 · 站点0'));
    await tester.pumpAndSettle();

    // 别的源的名字不出现（没有源切换那一级）。
    expect(find.text('小马'), findsNothing);
    // 只有当前源的站点。
    expect(find.text('站点0'), findsOneWidget);
    expect(find.text('站点4'), findsOneWidget);
    expect(find.text('乙站0'), findsNothing);
  });

  testWidgets('选中站不在健康列表里时不滚动，列表保持在顶部', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    final sites = _sites('站点', 197, specialIndex: 150, specialName: '樱花');
    app.profiles = [_profile(id: 'laoliubei', name: '老刘备', sites: sites)];
    await app.activateProfile('laoliubei');
    // 当前站被标失败 → 不健康，不在健康列表里；标题仍显示它。
    final badSite = app.config!.sites.firstWhere((s) => s.key == '站点-150');
    app.searchService.markSiteFailed(badSite, 'fail 1');
    await app.setActiveSite('站点-150');
    await pumpAccordion(tester, app);

    await tester.tap(headerButton('老刘备 · 樱花'));
    await tester.pumpAndSettle();

    expect(find.text('站点0'), findsOneWidget);
    expect(find.text('樱花'), findsNothing);
  });
}
