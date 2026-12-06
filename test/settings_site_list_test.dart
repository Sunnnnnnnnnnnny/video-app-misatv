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

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    // 刷新订阅：订阅地址返回同一份配置 JSON，刷新成功。
    if (url.contains('p1.example')) {
      return HttpResponseText(
        url,
        '{"sites":[{"key":"s1","name":"站一","type":1,"api":"https://s1.example/api"},{"key":"s2","name":"站二","type":1,"api":"https://s2.example/api"},{"key":"s3","name":"站三","type":1,"api":"https://s3.example/api"}]}',
        200,
      );
    }
    throw Exception('no network in site-list test: $url');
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

String _configJson(List<(String, String)> sites) => jsonEncode({
  'sites': [
    for (final (key, name) in sites)
      {'key': key, 'name': name, 'type': 1, 'api': 'https://$key.example/api'},
  ],
});

/// 用户 2026-12-06 15:46–15:47 反馈「站点列表优化一下，怎么连左对齐都
/// 没有，名字旁那个箭头 icon 有啥用啊去掉，选中状态用条目的背景色区分」：
/// - 列表头（提示文字 + 一键体检 / 多选）与行左对齐（之前外层 Column
///   默认居中对齐，头部比内容窄时被居中）；
/// - 删掉名字旁的箭头（整行本来就可点），不可用站的 block 图标保留；
/// - 选中态改用行底色（强调色 8% 透明度，圆角 12），删掉对勾图标；
/// - 状态改用多标签 chips（任务 17，取代原来单个健康点）：异常 / 健康 /
///   冷却中只从 AppState.siteHealthTags 取；删除失败源也按共享健康度。
/// displayName 核查：它在 name 为空时回退到 key，永远不为空；截图里
/// “只有徽章 + key”是因为该站 name 本来就是空的，行结构没挤掉名字。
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
    supportDir = await Directory.systemTemp.createTemp('juju-site-list-');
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

  const sites = [('s1', '站一'), ('s2', '站二'), ('s3', '站三')];

  Future<AppState> appWithSites() async {
    final app = await _newApp();
    await app.acceptEula();
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: _configJson(sites),
        importedAt: DateTime(2026),
        siteCount: 3,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('s1');
    return app;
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
                    // 直接泵分组函数时，被泵的子树里没人调 AppScope.of，
                    // AppState.notifyListeners 后界面不会重建（真实设置页
                    // 的 build 会调 AppScope.of，所以整页会重建）；这里显
                    // 式订阅一次，让 harness 跟真实页行为一致。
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
                    // 同上：让被泵的子树订阅 AppState，改名 / 切源等
                    // notifyListeners 后界面跟着重建（真实设置页同理）。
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

  testWidgets('选中行用底色区分，无对勾；无名字旁箭头', (tester) async {
    final app = await appWithSites();
    await pumpSiteSection(tester, app);

    expect(find.text('站一'), findsOneWidget);
    expect(find.text('站二'), findsOneWidget);
    expect(find.text('站三'), findsOneWidget);
    // 对勾与箭头都不应再出现（不可用站的 block 图标保留，本例三个站都可用）。
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    // 选中行（站一）有且仅有一处强调色 8% 的行底色。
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

  /// 任务 14：站点列表头部不再有一键体检按钮（批量体检由统一的源审计
  /// 分组覆盖，弹窗已删）；删除失败源与多选入口保留。
  testWidgets('站点列表头部无「一键体检」按钮', (tester) async {
    final app = await appWithSites();
    await pumpSiteSection(tester, app);

    expect(find.text('一键体检'), findsNothing);
    expect(find.text('多选'), findsOneWidget);
  });

  testWidgets('列表头与行左对齐', (tester) async {
    final app = await appWithSites();
    await pumpSiteSection(tester, app);

    final hintDx = tester.getTopLeft(find.text('站点状态为最近一次审计 / 诊断的结果')).dx;
    // 量 34×34 首字方块「容器」的左边缘（不是方块里居中字的左边缘：字
    // 在方块里本身就有约 10px 内边距，量字会把这 10px 算成错位）。
    // Container 的 width/height 只进 constraints，不留公开字段，
    // 按 tightFor(34, 34) 的约束认这个方块。
    final tileBox = find.ancestor(
      of: find.text('站').first,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.constraints ==
                const BoxConstraints.tightFor(width: 34, height: 34),
      ),
    );
    expect(tileBox, findsOneWidget);
    final tileDx = tester.getTopLeft(tileBox).dx;
    expect((hintDx - tileDx).abs(), lessThan(1.0));
  });

  testWidgets('站点行展示多标签：异常 / 健康 + 冷却中', (tester) async {
    final app = await appWithSites();
    final configSites = app.config!.sites;
    final s2 = configSites.firstWhere((s) => s.key == 's2');
    final s3 = configSites.firstWhere((s) => s.key == 's3');
    // s2：最近一次探测失败 → 异常。
    app.cacheHomeProbe(SourceHealth.failure(s2, '主页请求超时'));
    // s3：最近一次探测 ok → 健康；再失败两次进冷却 → 健康 + 冷却中。
    app.cacheHomeProbe(
      const SourceHealth(
        key: 's3',
        name: '站三',
        status: 'ok-content',
        message: '有内容',
      ),
    );
    app.searchService.markSiteFailed(s3, 'fail 1');
    app.searchService.markSiteFailed(s3, 'fail 2');
    await pumpSiteSection(tester, app);

    expect(find.text('异常'), findsOneWidget);
    expect(find.text('健康'), findsOneWidget);
    expect(find.text('冷却中'), findsOneWidget);
    // 没探过的站一不挂标签：三个 chip 各只出现一次已由上面断言覆盖。
  });

  testWidgets('删除失败源按共享健康度', (tester) async {
    final app = await appWithSites();
    final s2 = app.config!.sites.firstWhere((s) => s.key == 's2');
    app.cacheHomeProbe(SourceHealth.failure(s2, '主页请求超时'));
    await pumpSiteSection(tester, app);

    expect(find.text('删除失败源（1）'), findsOneWidget);
    await tester.tap(find.text('删除失败源（1）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    // 删除要过 _purgeUnusedJars() 的 compute 隔离线程才 notifyListeners，
    // pumpAndSettle 等不到它；交替等到「站二」行真的从界面上消失。
    await _waitForUi(tester, () => find.text('站二').evaluate().isEmpty);
    expect(find.text('站二'), findsNothing);
    expect(find.text('站一'), findsOneWidget);
    expect(find.text('站三'), findsOneWidget);
  });

  testWidgets('needs-ext 站点行里有刷新订阅和删除站点', (tester) async {
    // 任务 20（用户 2026-12-06 16:09）：needs-ext 站的修复操作（刷新订阅
    // + 删除站点）也做到站点行里；编辑填 ext 只作高级入口（行上的编辑
    // 按钮仍在），不主推手填。
    final app = await appWithSites();
    app.cacheHomeProbe(
      const SourceHealth(
        key: 's2',
        name: '站二',
        status: 'needs-ext',
        message: '在站点编辑里补上 ext（通用站点填 {"siteUrl": ...}）',
      ),
    );
    await pumpSiteSection(tester, app);

    // 只有 needs-ext 的站二行上有这两个操作，站一、站三没有。
    expect(find.widgetWithText(TextButton, '刷新订阅'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '删除站点'), findsOneWidget);

    // 刷新订阅真的重新拉取并成功。
    await tester.tap(find.widgetWithText(TextButton, '刷新订阅'));
    // 刷新要过 ConfigParser.parseAsync（compute 隔离线程），之后还要过
    // _purgeUnusedJars() 的第二次解析才 notifyListeners；隔离线程的结
    // 果是真异步事件，pumpAndSettle 等不到它。交替等：每轮 runAsync 等
    // 500ms 真时间（让隔离线程跑完）再 pump 一帧，直到「已刷新」snackbar
    // 真的出现在界面上。
    await _waitForUi(
      tester,
      () => find.textContaining('已刷新「源A」').evaluate().isNotEmpty,
    );
    expect(find.textContaining('已刷新「源A」'), findsOneWidget);
  });

  testWidgets('收起的摘要里不再有「点击展开管理」', (tester) async {
    // 用户 2026-12-06 15:47 截图红圈：缩小状态下圈的地方去掉。
    // 任务 15 拆分后两个分组各有自己的摘要：源分组只写当前源，站点分组
    // 只写当前站点，都不要「点击展开管理」这种提示字。
    final app = await appWithSites();
    await pumpSourceSection(tester, app, expand: false);

    expect(find.text('当前'), findsOneWidget);
    expect(find.text('源A'), findsOneWidget);
    expect(find.text('点击展开管理'), findsNothing);
  });

  testWidgets('站点分组收起的摘要只写当前站点', (tester) async {
    final app = await appWithSites();
    await pumpSiteSection(tester, app, expand: false);

    expect(find.text('当前'), findsOneWidget);
    expect(find.text('站一'), findsOneWidget);
    expect(find.text('点击展开管理'), findsNothing);
  });

  testWidgets('「N / N 可用」收起不显示，展开后在站点分组内容顶部显示', (tester) async {
    // 任务 11 修正版（用户 2026-12-06 15:44 澄清）：不是彻底删掉，
    // 是换个地方——收起时标题栏不显示，展开后列表顶部显示；任务 15 拆分
    // 后这个数放到站点分组展开内容顶部（源分组标题栏不带它）。
    final app = await appWithSites();
    await pumpSiteSection(tester, app, expand: false);

    expect(find.textContaining('可用'), findsNothing);
    await tester.tap(find.text('站点'));
    await tester.pumpAndSettle();

    expect(find.text('3 / 3 可用'), findsOneWidget);
    // 在站点列表头部（提示文字）上面。
    final countDy = tester.getTopLeft(find.text('3 / 3 可用')).dy;
    final hintDy = tester.getTopLeft(find.text('站点状态为最近一次审计 / 诊断的结果')).dy;
    expect(countDy, lessThan(hintDy));
  });
}
