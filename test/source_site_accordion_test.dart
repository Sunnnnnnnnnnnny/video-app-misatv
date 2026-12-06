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

/// 按 URL 返回写死的 CMS 首页体；不在表里的 URL 直接抛错（模拟请求失败）。
class _ProbeFakeHttp extends AppHttp {
  _ProbeFakeHttp(this.bodies, this.calls);

  final Map<String, String> bodies;
  final Map<String, int> calls;

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    calls[url] = (calls[url] ?? 0) + 1;
    final body = bodies[url];
    if (body == null) throw Exception('probe fake: no body for $url');
    return HttpResponseText(url, body, 200);
  }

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

String _cmsBody(List<String> names) => jsonEncode({
  'list': [
    for (var i = 0; i < names.length; i++)
      {'vod_id': '$i', 'vod_name': names[i], 'vod_pic': ''},
  ],
  'class': [],
});

Future<AppState> _newApp(
  Map<String, String> bodies,
  Map<String, int> calls,
) async {
  final tokens = <String, String>{};
  final http = _ProbeFakeHttp(bodies, calls);
  final source = SourceService(
    CmsSource(http),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    JarSpiderService(
      driveTokens: () => tokens,
      driveSeed: () => {},
      http: http,
    ),
  );
  return AppState(
    store: await LocalStore.create(),
    http: http,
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

/// v3.0.5（用户 2026-12-06 22:18–22:19 重新设计）：源和站点用一个联级
/// 手风琴选择——源行展开后下面就是它的站点；设置页与搜索页共用同一个组件。
///
/// - 顶部一行当前选择（源名 · 站点名），点开展开源列表；点一个源行激活它
///   并展开它的站点（只展开一个源）。
/// - 选源即触发后台自动检测：该源全部站点被探，标签（健康 / 异常 / 冷却中）
///   陆续出现在站点行上；用户只看到「选中源 → 加载 → 站点带标签」，
///   没有「审计」字样、没有检测进度 UI。
/// - 站点列表列全部可用站点（带标签），不只健康站；片库只展示健康站的
///   口径不变（见 library_healthy_only_test）。
/// - 选中行高亮（底色 + 对勾）与展开自动定位（任务 5）保留。
/// - 「搜索全部站」开关、类型 chips、搜索行为都不动。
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

  /// 后台自动检测是 fire-and-forget：等到指定站点的探测记录出现
  /// （真时间轮询，compute 隔离线程与异步探测都跑在真时间里）。
  Future<void> waitForProbe(
    WidgetTester tester,
    AppState app,
    String key,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (app.latestProbeOf(key) == null) {
      if (DateTime.now().isAfter(deadline)) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }
  }

  testWidgets('展开当前源自动滚到选中站，选中行高亮', (tester) async {
    final sites = _sites('站点', 197, specialIndex: 150, specialName: '樱花');
    final calls = <String, int>{};
    final app = await _newApp({
      for (final s in sites) s.api: _cmsBody(['影片']),
    }, calls);
    await app.acceptEula();
    app.profiles = [_profile(id: 'laoliubei', name: '老刘备', sites: sites)];
    await app.activateProfile('laoliubei');
    await app.setActiveSite('站点-150');
    await pumpAccordion(tester, app);

    // 展开前深处站点还没建出来。
    expect(find.text('樱花'), findsNothing);

    // 点选择器头开出源列表，再点当前源行展开它的站点。
    await tester.tap(headerButton('老刘备 · 樱花'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('老刘备'));
    await tester.pumpAndSettle();

    // 选中行已滚进视口、居中可见。
    expect(find.text('樱花'), findsOneWidget);
    final listRect = tester.getRect(find.byType(ListView).first);
    expect(listRect.contains(tester.getCenter(find.text('樱花'))), isTrue);
    // 选中行高亮：底色 + 行尾对勾，只此一行（限定在站点列表内；当前源行
    // 本身也带底色高亮，不计在内）。
    expect(
      find.descendant(of: find.byType(ListView), matching: highlightBox()),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.check), findsOneWidget);
    // 已滚走：首行不在视口里。
    expect(find.text('站点0'), findsNothing);
  });

  testWidgets('列全部可用站点并打标签，不只健康站', (tester) async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok1.example/api': _cmsBody(['影片1']),
    }, calls);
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
    await tester.tap(find.text('源A'));
    // 等后台自动检测跑完（好站 ok、坏站与冷却站请求失败）。
    await waitForProbe(tester, app, 'cool');
    await tester.pumpAndSettle();

    // 三个站都在列表里（不只健康站），标签陆续打上。
    expect(find.text('好站'), findsOneWidget);
    expect(find.text('坏站'), findsOneWidget);
    expect(find.text('冷却站'), findsOneWidget);
    expect(find.text('健康'), findsWidgets);
    expect(find.text('异常'), findsWidgets);
    expect(find.text('冷却中'), findsWidgets);
    // 副标题：健康 / 可用。
    expect(find.textContaining('1 / 3 个健康'), findsOneWidget);
    // 全程没有「审计」字样。
    expect(find.textContaining('审计'), findsNothing);
  });

  testWidgets('联级选择：点别的源切换源并展开它的站点', (tester) async {
    final calls = <String, int>{};
    final app = await _newApp({}, calls);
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

    // 源列表里两个源都在。
    expect(find.text('老刘备'), findsOneWidget);
    expect(find.text('小马'), findsOneWidget);
    // 还没展开任何源：站点行没出现。
    expect(find.text('站点0'), findsNothing);
    expect(find.text('乙站0'), findsNothing);

    // 点小马：激活它并展开它的站点。
    await tester.tap(find.text('小马'));
    await tester.pumpAndSettle();
    expect(app.activeProfileId, 'xiaoma');
    expect(find.text('乙站0'), findsOneWidget);
    expect(find.text('乙站4'), findsOneWidget);
    expect(find.text('站点0'), findsNothing);
  });

  testWidgets('重复点已选中的源不重复检测', (tester) async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://example.com/站点/0': _cmsBody(['影片']),
      'https://example.com/站点/1': _cmsBody(['影片']),
    }, calls);
    await app.acceptEula();
    final sites = _sites('站点', 2);
    app.profiles = [_profile(id: 'p1', name: '源A', sites: sites)];
    await app.activateProfile('p1');
    await app.setActiveSite('站点-0');
    await pumpAccordion(tester, app);

    await tester.tap(headerButton('源A · 站点0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('源A'));
    await waitForProbe(tester, app, '站点-1');
    expect(calls['https://example.com/站点/0'], 1);
    expect(calls['https://example.com/站点/1'], 1);

    // 再点两次（收起、再展开）：会话标记去重，不再发请求。
    await tester.tap(find.text('源A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('源A'));
    await tester.pumpAndSettle();
    expect(calls['https://example.com/站点/0'], 1);
    expect(calls['https://example.com/站点/1'], 1);
  });

  testWidgets('点站点切换站点并收起选择器', (tester) async {
    final calls = <String, int>{};
    final app = await _newApp({}, calls);
    await app.acceptEula();
    final sites = _sites('站点', 5);
    app.profiles = [_profile(id: 'laoliubei', name: '老刘备', sites: sites)];
    await app.activateProfile('laoliubei');
    await app.setActiveSite('站点-0');
    await pumpAccordion(tester, app);

    await tester.tap(headerButton('老刘备 · 站点0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('老刘备'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('站点-2'));
    await tester.pumpAndSettle();

    expect(app.activeSite?.key, '站点-2');
    // 选择器已收起，头部显示新选择。
    expect(find.text('老刘备 · 站点-2'), findsOneWidget);
    expect(find.text('站点-4'), findsNothing);
  });
}
