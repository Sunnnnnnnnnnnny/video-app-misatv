import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/source_health.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/pages/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// v3.0.6 选择器改版的测试：标签分组（纯函数）+ 设置页手风琴里的
/// 标签分组选择器（widget）。
///
/// 夹具（源 p1，5 个站）：
/// - s1 站一：探测 ok、内容干净 → 健康
/// - s2 站二：空首页 → 异常
/// - s3 站三：探测 ok 后两次搜索失败 → 健康 + 冷却中
/// - s4 站四：首页含 R18 内容 → 健康 + 过滤
/// - s5 蜘蛛站：JAR 蜘蛛，不参与自动检测 → 未检测

class _ProbeFakeHttp extends AppHttp {
  _ProbeFakeHttp(this.bodies);

  final Map<String, String> bodies;

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    final body = bodies[url];
    if (body == null) throw Exception('no body for $url');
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

const _emptyCmsBody = '{"list":[],"class":[]}';

Future<AppState> _newApp(Map<String, String> bodies) async {
  final fake = _ProbeFakeHttp(bodies);
  final tokens = <String, String>{};
  final source = SourceService(
    CmsSource(fake),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    JarSpiderService(
      driveTokens: () => tokens,
      driveSeed: () => {},
      http: fake,
    ),
  );
  return AppState(
    store: await LocalStore.create(),
    http: fake,
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
}

String _configJson(List<(String, String, int, String)> sites) => jsonEncode({
  'sites': [
    for (final (key, name, type, api) in sites)
      {'key': key, 'name': name, 'type': type, 'api': api},
  ],
});

const _sites = [
  ('s1', '站一', 1, 'https://s1.example/api'),
  ('s2', '站二', 1, 'https://s2.example/api'),
  ('s3', '站三', 1, 'https://s3.example/api'),
  ('s4', '站四', 1, 'https://s4.example/api'),
  ('s5', '蜘蛛站', 3, 'csp_Test'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-selector-');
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

  /// 夹具 app：先跑一次自动检测打好标签（s1 健康、s2 异常、s4 健康+过滤），
  /// 再让 s3 进冷却（健康 + 冷却中）。s5 是 JAR 站，不被检测 → 未检测。
  /// 自动检测已跑过一次（2 小时节流），后面点源行不会重新探测，标签稳定。
  Future<AppState> appWithTaggedSites() async {
    final app = await _newApp({
      'https://s1.example/api': _cmsBody(['流浪地球']),
      'https://s2.example/api': _emptyCmsBody,
      'https://s3.example/api': _cmsBody(['影片3']),
      'https://s4.example/api': _cmsBody(['R18 某某']),
    });
    await app.acceptEula();
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: _configJson(_sites),
        importedAt: DateTime(2026),
        siteCount: 5,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('s1');
    await app.autoCheckCurrentSource();
    expect(app.siteHealthTags(app.siteByKey('s1')!), {SiteHealthTag.healthy});
    expect(app.siteHealthTags(app.siteByKey('s2')!), {SiteHealthTag.abnormal});
    expect(app.siteHealthTags(app.siteByKey('s4')!), {
      SiteHealthTag.healthy,
      SiteHealthTag.filtered,
    });
    expect(app.siteHealthTags(app.siteByKey('s5')!), isEmpty);
    // s3 探测 ok 后两次搜索失败 → 冷却（健康 + 冷却中同时挂）。
    final s3 = app.siteByKey('s3')!;
    app.searchService.markSiteFailed(s3, '抖一下');
    app.searchService.markSiteFailed(s3, '又抖一下');
    expect(app.siteHealthTags(s3), {
      SiteHealthTag.healthy,
      SiteHealthTag.cooling,
    });
    return app;
  }

  Future<void> pumpSubscriptionSection(
    WidgetTester tester,
    AppState app,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: ListView(
              children: [
                Builder(
                  builder: (context) {
                    AppScope.of(context);
                    return subscriptionSection(context, app);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅与站点'));
    await tester.pumpAndSettle();
  }

  /// 展开源A：点源行（自动检测已被 2 小时节流挡住，不会重探）。
  Future<void> expandSource(WidgetTester tester) async {
    await tester.tap(find.text('源A'));
    await tester.pumpAndSettle();
  }

  /// 标签分组行：树里在站点行之前，所以同名文本的 first 是分组行。
  Finder tagGroupRow(String label) => find.text(label).first;

  /// 圆形的选择圆容器（实心 / 空心都算）：行尾固定 16px 的圆。
  Finder selectionCircles() => find.byWidgetPredicate(
    (w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).shape == BoxShape.circle,
  );

  group('groupSitesByHealthTag', () {
    const a = SourceBean(
      key: 'a',
      name: 'A站',
      type: 1,
      api: 'https://a.example/api',
    );
    const b = SourceBean(
      key: 'b',
      name: 'B站',
      type: 1,
      api: 'https://b.example/api',
    );
    const c = SourceBean(
      key: 'c',
      name: 'C站',
      type: 1,
      api: 'https://c.example/api',
    );
    const d = SourceBean(
      key: 'd',
      name: 'D站',
      type: 1,
      api: 'https://d.example/api',
    );

    test('只保留有站点的分组，顺序固定：健康、异常、冷却中、过滤、未检测', () {
      final groups = groupSitesByHealthTag(
        [a, b, c, d],
        (site) => switch (site.key) {
          'a' => {SiteHealthTag.healthy, SiteHealthTag.filtered},
          'b' => {SiteHealthTag.abnormal},
          'c' => {SiteHealthTag.cooling},
          _ => <SiteHealthTag>{},
        },
      );
      expect(groups.map((g) => g.tag).toList(), [
        SiteHealthTag.healthy,
        SiteHealthTag.abnormal,
        SiteHealthTag.cooling,
        SiteHealthTag.filtered,
        null,
      ]);
      expect(groups[0].sites, [a]);
      expect(groups[1].sites, [b]);
      expect(groups[2].sites, [c]);
      // 一个站可以同时在多个分组里（和旧审计筛选 chips 的规则一致）。
      expect(groups[3].sites, [a]);
      // 没标签的站只进未检测组，排最后。
      expect(groups[4].sites, [d]);
    });

    test('空分组不出现：只有健康站时只有健康组', () {
      final groups = groupSitesByHealthTag([a], (_) => {SiteHealthTag.healthy});
      expect(groups.map((g) => g.tag).toList(), [SiteHealthTag.healthy]);
      expect(groups.single.sites, [a]);
    });

    test('全部没标签时只有未检测组', () {
      final groups = groupSitesByHealthTag([a, b], (_) => <SiteHealthTag>{});
      expect(groups.map((g) => g.tag).toList(), [null]);
      expect(groups.single.sites, [a, b]);
    });

    test('空站点列表返回空分组', () {
      expect(
        groupSitesByHealthTag([], (_) => {SiteHealthTag.healthy}),
        isEmpty,
      );
    });
  });

  testWidgets('标签分组行：动态行数 + 顺序 + 个数', (tester) async {
    final app = await appWithTaggedSites();
    await pumpSubscriptionSection(tester, app);
    await expandSource(tester);

    // 默认展开含当前站点（站一）的健康组；其它组只显示行，不展开。
    expect(find.text('健康'), findsWidgets);
    // 异常组没展开：只有分组行，没有站二的 pill。
    expect(find.text('异常'), findsOneWidget);
    // 冷却中 / 过滤：分组行 + 健康组里站三 / 站四的 pill，各两个。
    expect(find.text('冷却中'), findsNWidgets(2));
    expect(find.text('过滤'), findsNWidgets(2));
    expect(find.text('未检测'), findsOneWidget);
    // 分组行带个数：健康 3 个（站一、站三、站四），其余四组各 1 个。
    expect(find.text('3 个站点'), findsOneWidget);
    expect(find.text('1 个站点'), findsNWidgets(4));
    // 顺序：健康在异常之前，异常在冷却中之前，依此类推。
    final healthyTop = tester.getTopLeft(tagGroupRow('健康')).dy;
    final abnormalTop = tester.getTopLeft(tagGroupRow('异常')).dy;
    final coolingTop = tester.getTopLeft(tagGroupRow('冷却中')).dy;
    final filteredTop = tester.getTopLeft(tagGroupRow('过滤')).dy;
    final untaggedTop = tester.getTopLeft(tagGroupRow('未检测')).dy;
    expect(healthyTop, lessThan(abnormalTop));
    expect(abnormalTop, lessThan(coolingTop));
    expect(coolingTop, lessThan(filteredTop));
    expect(filteredTop, lessThan(untaggedTop));
    // 默认展开的健康组里有站一、站三、站四；没展开的组里站点不可见。
    expect(find.text('站一'), findsOneWidget);
    expect(find.text('站三'), findsOneWidget);
    expect(find.text('站四'), findsOneWidget);
    expect(find.text('站二'), findsNothing);
    expect(find.text('蜘蛛站'), findsNothing);
  });

  testWidgets('点标签行展开/收起该标签下的站点', (tester) async {
    final app = await appWithTaggedSites();
    await pumpSubscriptionSection(tester, app);
    await expandSource(tester);

    await tester.tap(tagGroupRow('异常'));
    await tester.pumpAndSettle();
    expect(find.text('站二'), findsOneWidget);
    // 再点一次收起。
    await tester.tap(tagGroupRow('异常'));
    await tester.pumpAndSettle();
    expect(find.text('站二'), findsNothing);
  });

  testWidgets('点站点选中它：圆变实心，snackbar 提示', (tester) async {
    final app = await appWithTaggedSites();
    await pumpSubscriptionSection(tester, app);
    await expandSource(tester);

    // 展开异常组，点站二。
    await tester.tap(tagGroupRow('异常'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('站二'));
    await tester.pumpAndSettle();

    expect(app.activeSite?.key, 's2');
    expect(find.text('已切换到 站二'), findsOneWidget);
    // 选中的站二行名是强调色加粗（其余站点行不是）。
    final selectedStyle = tester.widget<Text>(find.text('站二')).style;
    expect(selectedStyle?.fontWeight, FontWeight.w700);
    expect(
      selectedStyle?.color,
      ThemeData.light(useMaterial3: true).colorScheme.primary,
    );
  });

  testWidgets('选中不挪位：每个站点行都有固定圆，标签 pills 不动', (tester) async {
    final app = await appWithTaggedSites();
    await pumpSubscriptionSection(tester, app);
    await expandSource(tester);

    // 健康组默认展开：站一、站三、站四三行，每行行尾都有一个圆
    // （没选中的也是空心圆，一直都在，不会凭空出现）。
    expect(selectionCircles(), findsNWidgets(3));

    // 记下站三行的「冷却中」pill 位置，再选另一个站。
    final pill = find.descendant(
      of: find.ancestor(of: find.text('站三'), matching: find.byType(Row)).first,
      matching: find.text('冷却中'),
    );
    expect(pill, findsOneWidget);
    final before = tester.getTopLeft(pill);

    await tester.tap(find.text('站四'));
    await tester.pumpAndSettle();

    expect(app.activeSite?.key, 's4');
    // 圆还是 3 个（没多没少），站三的 pill 原地不动。
    expect(selectionCircles(), findsNWidgets(3));
    expect(tester.getTopLeft(pill), before);
  });

  testWidgets('未检测组：JAR 站没有标签，点它只给 JVM 提示不选中', (tester) async {
    final app = await appWithTaggedSites();
    await pumpSubscriptionSection(tester, app);
    await expandSource(tester);

    await tester.tap(tagGroupRow('未检测'));
    await tester.pumpAndSettle();
    expect(find.text('蜘蛛站'), findsOneWidget);
    // 蜘蛛站行上没有标签 pill（JAR 站不参与检测，没有任何标签）。
    final row = find
        .ancestor(of: find.text('蜘蛛站'), matching: find.byType(Row))
        .first;
    expect(find.descendant(of: row, matching: find.text('健康')), findsNothing);
    expect(find.descendant(of: row, matching: find.text('异常')), findsNothing);

    await tester.tap(find.text('蜘蛛站'));
    await tester.pumpAndSettle();
    expect(app.activeSite?.key, 's1', reason: '没选中，还是原来的站一');
    expect(find.textContaining('JVM 运行时'), findsOneWidget);
  });

  testWidgets('默认展开含当前站点的组；组消失后自动改开第一组', (tester) async {
    final app = await appWithTaggedSites();
    await pumpSubscriptionSection(tester, app);
    // 先把当前站点切到站二（异常组），再重建界面。
    await app.setActiveSite('s2');
    await pumpSubscriptionSection(tester, app);
    await expandSource(tester);

    // 默认展开的是异常组（当前站点在里面），不是健康组。
    expect(find.text('站二'), findsOneWidget);
    expect(find.text('站一'), findsNothing);
  });
}
