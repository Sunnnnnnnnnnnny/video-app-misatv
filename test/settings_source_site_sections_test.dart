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
    useDoh = false,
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
    useDoh = false,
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

/// 任务 15（用户 2026-12-06 15:59）：设置页大改，把「订阅与站点」拆成
/// 「源」和「站点」两个分组 + 审计分类 + 片库只展示健康源。
///
/// - 源分组只列源，点一个源就是选中它（只选源，不在行内展开站点）；
///   站点分组在源分组下面，展示当前选中源的站点（平铺列表）。
/// - 任务 10 已反转：源行保留刷新、重命名、删除，并核查它们真的生效。
/// - 任务 9 的本地操作按钮放进源分组（列表上方），做法不变。
/// - 任务 11 的「N / N 可用」放到站点分组展开内容顶部。
/// - 任务 13 的摘要随拆分调整：源分组只写当前源，站点分组只写当前站点，
///   都不要「点击展开管理」。
/// - 任务 5 的自动定位改成：切源后站点分组自动展示该源的站点，当前站点行
///   底色高亮并自动滚动到可见位置。
/// - 审计分类按任务 17 的多标签制（健康 / 异常 / 冷却中），已在统一的
///   源审计分组里落（任务 14），这里不再重复测。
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

  Future<void> pumpSourceSection(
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
                    return sourceSection(context, app);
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
      await tester.tap(find.text('源'));
      await tester.pumpAndSettle();
    }
  }

  Future<void> pumpSiteSection(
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
                    // 同上：让被泵的子树订阅 AppState，改名 / 切源等
                    // notifyListeners 后界面跟着重建（真实设置页同理）。
                    AppScope.of(context);
                    return siteSection(context, app);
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
      await tester.tap(find.text('站点'));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('源分组只选源，不在行内展开站点', (tester) async {
    final app = await appWithTwoSources();
    await pumpSourceSection(tester, app);

    expect(find.text('源A'), findsOneWidget);
    expect(find.text('源B'), findsOneWidget);
    // 行内没有站点列表。
    expect(find.text('站一'), findsNothing);
    expect(find.text('乙站一'), findsNothing);

    await tester.tap(find.text('源B'));
    await tester.pumpAndSettle();
    expect(app.activeProfileId, 'p2');
    // 选中后还是没有站点列表（站点在下面的「站点」分组里）。
    expect(find.text('站一'), findsNothing);
    expect(find.text('乙站一'), findsNothing);
    // 当前源行有底色高亮（强调色 8%），且仅有一处。
    final primary = ThemeData.light(useMaterial3: true).colorScheme.primary;
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color ==
                primary.withValues(alpha: 0.08),
      ),
      findsOneWidget,
    );
  });

  testWidgets('重命名真的改名并持久化', (tester) async {
    final app = await appWithTwoSources();
    await pumpSourceSection(tester, app);

    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('重命名订阅配置'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '源A改名');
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
    await pumpSourceSection(tester, app);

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
    await pumpSourceSection(tester, app);

    expect(app.profiles.firstWhere((p) => p.id == 'p1').lastRefreshAt, isNull);
    await tester.tap(find.byIcon(Icons.refresh_rounded).first);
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

  testWidgets('站点分组展示选中源的站点；切源后跟着变', (tester) async {
    final app = await appWithTwoSources();
    await pumpSiteSection(tester, app);

    expect(find.text('站一'), findsOneWidget);
    expect(find.text('站二'), findsOneWidget);
    expect(find.text('乙站一'), findsNothing);

    await app.activateProfile('p2');
    await tester.pumpAndSettle();
    expect(find.text('站一'), findsNothing);
    expect(find.text('乙站一'), findsOneWidget);
    expect(find.text('乙站二'), findsOneWidget);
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
    await pumpSiteSection(tester, app);

    // 30 个站、列表高 460：不滚动时第 25 行根本不会被建成；
    // 自动定位后它在可视区里（居中），且带底色高亮。
    expect(find.text('站点-25'), findsOneWidget);
    final primary = ThemeData.light(useMaterial3: true).colorScheme.primary;
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color ==
                primary.withValues(alpha: 0.08),
      ),
      findsOneWidget,
    );
  });
}
