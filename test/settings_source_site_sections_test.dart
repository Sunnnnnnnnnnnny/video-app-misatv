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
import 'package:juju/ui/pages/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in sections test: $url');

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

/// 刷新测试用的 HTTP：订阅地址返回同一份配置 JSON，其它地址一律抛错。
class _RefreshFakeHttp extends AppHttp {
  _RefreshFakeHttp(this.body);

  final String body;

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    if (url.contains('p1.example/config.json')) {
      return HttpResponseText(url, body, 200);
    }
    throw Exception('no network in sections test: $url');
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

Future<AppState> _newApp({AppHttp? http}) async {
  final fake = http ?? _FakeHttp();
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

String _configJson(List<(String, String)> sites) => jsonEncode({
  'sites': [
    for (final (key, name) in sites)
      {'key': key, 'name': name, 'type': 1, 'api': 'https://$key.example/api'},
  ],
});

/// v3.0.5（用户 2026-12-06 22:18–22:19 重新设计）：设置页的「源」和
/// 「站点」两个独立分组（任务 15）合回一个「订阅与站点」分组，源和站点
/// 用一个联级手风琴选择（源行展开后下面就是它的站点），与搜索页的选择器
/// 是同一个组件（SourceSiteAccordion）。
///
/// v3.0.6 选择器改版：源行展开后下面是标签分组（健康 / 异常 / 冷却中 /
/// 过滤 / 未检测），点标签行展开它下面的站点；站点是叶子，点一下就是
/// 选中（行尾固定 16px 选择圆），没有下一级。
///
/// - 一个分组里联级选择：点源行激活它并展开它的站点（只展开一个源）；
///   切源后站点列表跟着变。
/// - 任务 10 已反转：源行保留刷新、重命名、删除，并核查它们真的生效。
/// - 任务 9 的本地操作按钮放进本分组（列表上方），做法不变。
/// - 摘要只写当前源 · 当前站点，不要「点击展开管理」。
/// - 当前站点行自动滚动到可见位置（任务 5，站点列表挂在展开的源行下面）。
/// - 「源审计」模块已删：本分组里没有任何「审计」字样（见
///   auto_check_on_source_select_test 的自动检测覆盖）。
/// 刷新/删除后界面重建要等 _purgeUnusedJars() 的 compute 隔离线程跑完
/// 才 notifyListeners；隔离线程的结果是真异步事件，pumpAndSettle 等不
/// 到它。交替等：每轮先 runAsync 等 500ms 真时间（让隔离线程跑完），再
/// pump 一帧，直到条件满足或约 15 秒超时。
Future<void> _waitForUi(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-sections-');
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

  const sitesA = [('s1', '站一'), ('s2', '站二'), ('s3', '站三')];
  const sitesB = [('b1', '乙站一'), ('b2', '乙站二')];

  Future<AppState> appWithTwoSources({AppHttp? http}) async {
    final app = await _newApp(http: http);
    await app.acceptEula();
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: _configJson(sitesA),
        importedAt: DateTime(2026),
        siteCount: 3,
      ),
      ConfigProfile(
        id: 'p2',
        name: '源B',
        url: 'https://p2.example/config.json',
        rawJson: _configJson(sitesB),
        importedAt: DateTime(2026),
        siteCount: 2,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('s1');
    return app;
  }

  Future<void> pumpSubscriptionSection(
    WidgetTester tester,
    AppState app, {
    bool expand = true,
  }) async {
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
                    // 直接泵分组函数时，被泵的子树里没人调 AppScope.of，
                    // AppState.notifyListeners 后界面不会重建（真实设置页
                    // 的 build 会调 AppScope.of，所以整页会重建）；这里显
                    // 式订阅一次，让 harness 跟真实页行为一致。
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
    if (expand) {
      await tester.tap(find.text('订阅与站点'));
      await tester.pumpAndSettle();
    }
  }

  /// 选中行高亮底色：强调色 8% 透明的圆角容器。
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

  testWidgets('一个分组里联级选择：点源行展开它的站点', (tester) async {
    final app = await appWithTwoSources();
    await pumpSubscriptionSection(tester, app);

    expect(find.text('源A'), findsOneWidget);
    expect(find.text('源B'), findsOneWidget);
    // 本地操作按钮仍在列表上方。
    expect(find.text('本地配置目录'), findsOneWidget);
    expect(find.text('合并导出'), findsOneWidget);
    // 还没展开任何源：行内没有站点列表。
    expect(find.text('站一'), findsNothing);
    expect(find.text('乙站一'), findsNothing);

    // 点当前源行：展开它的站点。
    await tester.tap(find.text('源A'));
    await tester.pumpAndSettle();
    expect(find.text('站一'), findsOneWidget);
    expect(find.text('站二'), findsOneWidget);
    expect(find.text('站三'), findsOneWidget);
    expect(find.text('乙站一'), findsNothing);

    // 点另一个源：激活它并展开它的站点，旧源的站点收掉。
    await tester.tap(find.text('源B'));
    await _waitForUi(tester, () => find.text('乙站一').evaluate().isNotEmpty);
    expect(app.activeProfileId, 'p2');
    expect(find.text('乙站一'), findsOneWidget);
    expect(find.text('乙站二'), findsOneWidget);
    expect(find.text('站一'), findsNothing);
    // 当前源行有底色高亮。
    expect(highlightBox(), findsWidgets);
  });

  testWidgets('重命名真的改名并持久化', (tester) async {
    final app = await appWithTwoSources();
    await pumpSubscriptionSection(tester, app);

    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pumpAndSettle();
    // 编辑弹窗（名称 + 订阅地址，上游合并后重命名改为编辑）：第一个
    // 输入框是名称，地址不改时保存只改名、不触发刷新。
    expect(find.text('编辑订阅配置'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '源A改名');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(app.activeProfile?.name, '源A改名');
    expect(find.text('源A改名'), findsOneWidget);
    // 持久化：存盘的订阅 JSON 里有新名字。
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('juju.profiles'), contains('源A改名'));
  });

  testWidgets('删除真的删掉并二次确认', (tester) async {
    final app = await appWithTwoSources();
    await pumpSubscriptionSection(tester, app);

    // 先点取消：还在。
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('删除「源A」？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(app.profiles.length, 2);

    // 再点删除：真的删掉。
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    // 删除要过 _purgeUnusedJars() 的 compute 隔离线程才 notifyListeners，
    // pumpAndSettle 等不到它；交替等到「源A」行真的从界面上消失。
    await _waitForUi(tester, () => find.text('源A').evaluate().isEmpty);
    expect(app.profiles.length, 1);
    expect(find.text('源A'), findsNothing);
    expect(find.text('源B'), findsOneWidget);
  });

  testWidgets('刷新真的重新拉取并更新「上次刷新」', (tester) async {
    final body = _configJson(sitesA);
    final app = await appWithTwoSources(http: _RefreshFakeHttp(body));
    await pumpSubscriptionSection(tester, app);

    expect(app.profiles.firstWhere((p) => p.id == 'p1').lastRefreshAt, isNull);
    // 源行上有两个刷新：管理按钮「刷新订阅」（refresh_rounded）和站点状态
    // 刷新（sync_rounded）。按 tooltip 精确定位；有两个源（p1、p2），
    // .first 取源A 的那一个（与删除测试的写法一致）。
    await tester.tap(find.byTooltip('刷新订阅').first);
    // 刷新要过 ConfigParser.parseAsync（compute 隔离线程），之后还要过
    // _purgeUnusedJars() 的第二次解析才 notifyListeners；隔离线程的结
    // 果是真异步事件，pumpAndSettle 等不到它。交替等：每轮 runAsync 等
    // 500ms 真时间（让隔离线程跑完）再 pump 一帧，直到「已刷新」snackbar
    // 真的出现在界面上。
    await _waitForUi(
      tester,
      () => find.textContaining('已刷新「源A」').evaluate().isNotEmpty,
    );

    expect(
      app.profiles.firstWhere((p) => p.id == 'p1').lastRefreshAt,
      isNotNull,
    );
    expect(find.textContaining('上次刷新'), findsOneWidget);
    expect(find.textContaining('已刷新「源A」'), findsOneWidget);
  });

  testWidgets('没有「源审计」字样', (tester) async {
    final app = await appWithTwoSources();
    await pumpSubscriptionSection(tester, app);

    expect(find.text('订阅与站点'), findsOneWidget);
    expect(find.textContaining('审计'), findsNothing);
    expect(find.text('源审计'), findsNothing);
  });

  testWidgets('切源后当前站点行自动滚动到可见位置', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    final many = [for (var i = 0; i < 30; i++) ('m$i', '站点-$i')];
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: _configJson(many),
        importedAt: DateTime(2026),
        siteCount: 30,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('m25');
    await pumpSubscriptionSection(tester, app);

    // 点当前源行展开站点列表。
    await tester.tap(find.text('源A'));
    // 30 个站、列表高 460：不滚动时第 25 行根本不会被建成；
    // 自动定位后它在可视区里（居中）。
    await _waitForUi(tester, () => find.text('站点-25').evaluate().isNotEmpty);
    expect(find.text('站点-25'), findsOneWidget);
    // 高亮只有一处：当前源行。站点行不再用底色高亮（v3.0.6：选中只看
    // 行尾的实心圆），所以不再是两处。
    expect(highlightBox(), findsOneWidget);
  });
}
