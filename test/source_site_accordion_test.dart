import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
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

List<SourceBean> _sites(String prefix, int count) => List.generate(
  count,
  (i) => SourceBean(
    key: '$prefix-$i',
    name: '$prefix$i',
    type: 1,
    api: 'https://example.com/$prefix/$i',
  ),
);

ConfigProfile _profile({
  required String id,
  required String name,
  required List<SourceBean> sites,
  String depotId = '',
  String depotName = '',
}) => ConfigProfile(
  id: id,
  name: name,
  url: '',
  rawJson: jsonEncode(SiteConfig(sites: sites).toJson()),
  importedAt: DateTime.now(),
  siteCount: sites.length,
  depotId: depotId,
  depotName: depotName,
);

/// v3.0.5（用户 2026-12-06 22:18–22:19 重新设计；22:42 纠正「只是不要
/// 选择」）：源和站点用一个联级手风琴选择——源行展开后下面就是它的站点；
/// 只在设置页用（搜索页/片库里不要选择器，片库的浏览与搜索都不动）。
///
/// - 源列表直接展示；点一个源行激活它并展开它的站点（只展开一个源）。
/// - 选源即触发后台自动检测：该源全部站点被探，标签（健康 / 异常 / 冷却中）
///   由设置页的管理列表（_SiteList）打在站点行上；用户只看到
///   「选中源 → 加载 → 站点带标签」，没有「审计」字样、没有检测进度 UI。
/// - 多仓分组可展开看子仓，子仓行与独立订阅行一样，点按即选中。
/// - 站点行本身的展示（标签、管理按钮）由调用方提供的 siteListBuilder
///   决定，这里用桩列表代替，真实管理列表见 settings_site_list_test。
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

  /// 直接泵手风琴：站点列表用桩（只显示站点名），不依赖设置页的管理列表。
  Future<void> pumpAccordion(WidgetTester tester, AppState app) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: SourceSiteAccordion(
              detailedSourceRows: true,
              siteListBuilder: (context, sites) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final s in sites) Text(s.displayName)],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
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

  testWidgets('点源行展开它的站点；点别的源切换并展开', (tester) async {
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

    expect(find.text('老刘备'), findsOneWidget);
    expect(find.text('小马'), findsOneWidget);
    // 还没展开任何源：站点行没出现。
    expect(find.text('站点0'), findsNothing);
    expect(find.text('乙站0'), findsNothing);

    // 点当前源行：展开它的站点。
    await tester.tap(find.text('老刘备'));
    await tester.pumpAndSettle();
    expect(find.text('站点0'), findsOneWidget);
    expect(find.text('站点4'), findsOneWidget);
    expect(find.text('乙站0'), findsNothing);

    // 点小马：激活它并展开它的站点，旧源的站点收掉。
    await tester.tap(find.text('小马'));
    await tester.pumpAndSettle();
    expect(app.activeProfileId, 'xiaoma');
    expect(find.text('乙站0'), findsOneWidget);
    expect(find.text('乙站4'), findsOneWidget);
    expect(find.text('站点0'), findsNothing);
  });

  testWidgets('选源触发后台自动检测；重复点不重复检测', (tester) async {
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

    await tester.tap(find.text('源A'));
    await waitForProbe(tester, app, '站点-1');
    expect(calls['https://example.com/站点/0'], 1);
    expect(calls['https://example.com/站点/1'], 1);

    // 再点两次（收起、再展开）：两小时节流，不再发请求。
    await tester.tap(find.text('源A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('源A'));
    await tester.pumpAndSettle();
    expect(calls['https://example.com/站点/0'], 1);
    expect(calls['https://example.com/站点/1'], 1);
    // 全程没有「审计」字样。
    expect(find.textContaining('审计'), findsNothing);
  });

  /// 等到指定 URL 的请求次数达到目标值（真时间轮询，刷新按钮的
  /// fire-and-forget 检测跑在真时间里）。
  Future<void> waitForCalls(
    WidgetTester tester,
    Map<String, int> calls,
    String url,
    int target,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while ((calls[url] ?? 0) < target) {
      if (DateTime.now().isAfter(deadline)) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }
  }

  testWidgets('源行上的刷新按钮立即重新检测，不受两小时节流限制', (tester) async {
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

    // 每个源行上都有一个小刷新按钮（不抢眼），不是管理按钮。
    expect(find.byTooltip('刷新站点状态'), findsOneWidget);
    expect(find.textContaining('审计'), findsNothing);

    // 先点源行展开并自动检测一次。
    await tester.tap(find.text('源A'));
    await waitForProbe(tester, app, '站点-1');
    expect(calls['https://example.com/站点/0'], 1);
    expect(calls['https://example.com/站点/1'], 1);

    // 两小时内再次自动检测不会跑；点刷新按钮立即重新检测。
    await tester.tap(find.byTooltip('刷新站点状态'));
    await waitForCalls(tester, calls, 'https://example.com/站点/0', 2);
    expect(calls['https://example.com/站点/0'], 2);
    expect(calls['https://example.com/站点/1'], 2);
    // 刷新完行还展开着，标签仍在；全程没有「审计」字样。
    // 刷新收尾会重新展开该源行（点行内按钮也可能顺带触发行切换），
    // 检测是真时间异步跑的：先等一会让收尾的 setState 落下，再断言。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.text('站点0'), findsOneWidget);
    expect(find.textContaining('审计'), findsNothing);
  });

  testWidgets('多仓分组可展开看子仓，点子仓即选中', (tester) async {
    final calls = <String, int>{};
    final app = await _newApp({}, calls);
    await app.acceptEula();
    app.profiles = [
      _profile(id: 'solo', name: '独立源', sites: _sites('独站', 2)),
      _profile(
        id: 'c1',
        name: '子仓一',
        sites: _sites('仓一站', 2),
        depotId: 'depot1',
        depotName: '多仓A',
      ),
      _profile(
        id: 'c2',
        name: '子仓二',
        sites: _sites('仓二站', 2),
        depotId: 'depot1',
        depotName: '多仓A',
      ),
    ];
    await app.activateProfile('solo');
    await app.setActiveSite('独站-0');
    await pumpAccordion(tester, app);

    expect(find.text('独立源'), findsOneWidget);
    expect(find.text('多仓A'), findsOneWidget);
    // 子仓还没展开：看不到。
    expect(find.text('子仓一'), findsNothing);

    await tester.tap(find.text('多仓A'));
    await tester.pumpAndSettle();
    expect(find.text('子仓一'), findsOneWidget);
    expect(find.text('子仓二'), findsOneWidget);

    // 点子仓二：激活它并展开它的站点。
    await tester.tap(find.text('子仓二'));
    await tester.pumpAndSettle();
    expect(app.activeProfileId, 'c2');
    expect(find.text('仓二站0'), findsOneWidget);
    expect(find.text('独站0'), findsNothing);
  });
}
