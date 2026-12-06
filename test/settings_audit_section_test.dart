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
    throw Exception('no network in audit test: $url');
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

/// 任务 14（用户 2026-12-06 15:55）：源审计、一键体检、导入诊断、源健康
/// 合并成一个，都放原「源审计」分组里。
///
/// - 一个 _Section(title: '源审计')，里面按顺序放：① 审计运行区
///   （开始审计、复制报告、导出、标签筛选 chips、进度条、结果列表，
///   结果行带多标签 chips）；② 导入诊断块（仅当有非 OK 项时显示）；
///   ③ 源健康块（冷却列表 + 恢复 / 全部恢复）。
/// - 独立的「导入诊断」「源健康」两个 _Section 删掉；站点列表头部的
///   「一键体检」按钮和 _HealthCheckDialog 弹窗删掉（审计已覆盖它的活：
///   同一条 probeSite 链，结果写同一份共享健康度）。
/// - 筛选 chips 按标签筛（全部 / 健康 / 异常 / 冷却中），多标签的站在
///   它每个标签的筛选下都出现；复制/导出报告里带上标签。
/// - 文案里没有「冻结」（已改叫「冷却中」）。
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
    supportDir = await Directory.systemTemp.createTemp('juju-audit-');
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

  Future<AppState> appWithAudit() async {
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
        report: const ImportReport(
          total: 3,
          ok: 2,
          skipped: 1,
          degraded: 0,
          items: [
            SiteReportItem(
              index: 0,
              key: 's1',
              name: '站一',
              type: 1,
              api: 'https://s1.example/api',
              status: 'OK',
              message: '',
            ),
            SiteReportItem(
              index: 1,
              key: 's2',
              name: '站二',
              type: 1,
              api: 'https://s2.example/api',
              status: 'SKIP',
              message: 'JAR 源已跳过',
              reason: 'JAR',
            ),
          ],
        ),
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('s1');
    // s1：最近一次探测 ok → 健康；s2：失败 → 异常；
    // s3：探测 ok → 健康，再失败两次进冷却 → 健康 + 冷却中。
    final configSites = app.config!.sites;
    final s2 = configSites.firstWhere((s) => s.key == 's2');
    final s3 = configSites.firstWhere((s) => s.key == 's3');
    app.cacheHomeProbe(
      const SourceHealth(
        key: 's1',
        name: '站一',
        status: 'ok-content',
        message: '有内容',
      ),
    );
    app.cacheHomeProbe(SourceHealth.failure(s2, '主页请求超时'));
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
    app.auditResults = [
      const SourceHealth(
        key: 's1',
        name: '站一',
        status: 'ok-content',
        message: '有内容',
      ),
      SourceHealth.failure(s2, '主页请求超时'),
    ];
    return app;
  }

  Future<void> pumpAudit(WidgetTester tester, AppState app) async {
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
                    // 直接泵 AuditSection 时，被泵的子树里没人调
                    // AppScope.of，AppState.notifyListeners 后界面不会重
                    // 建（真实设置页的 build 会调 AppScope.of，所以整页
                    // 会重建）；这里显式订阅一次，让 harness 跟真实页行
                    // 为一致。
                    AppScope.of(context);
                    return AuditSection(app: app);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('源审计'));
    await tester.pumpAndSettle();
  }

  testWidgets('统一的源审计分组同时包含三块', (tester) async {
    final app = await appWithAudit();
    await pumpAudit(tester, app);

    // ① 审计运行区。
    expect(find.text('开始审计'), findsOneWidget);
    expect(find.text('复制报告'), findsOneWidget);
    expect(find.text('导出'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, '全部'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, '健康'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, '异常'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, '冷却中'), findsOneWidget);
    // 结果行标题是复合串「名字 · 状态」（如「站一 · 有内容」），不是裸
    // 站名，精确匹配永远找不到；用完整标题的 textContaining 断言。
    expect(find.textContaining('站一 · 有内容'), findsOneWidget);
    expect(find.textContaining('站二 · 不可用'), findsOneWidget);
    // ② 导入诊断块（有非 OK 项时显示）。
    expect(find.text('导入诊断 · 1 条'), findsOneWidget);
    expect(find.text('站二 · JAR'), findsOneWidget);
    expect(find.text('JAR 源已跳过'), findsOneWidget);
    // ③ 源健康块。
    expect(find.text('源健康 · 1 个冷却中'), findsOneWidget);
    expect(find.text('站三'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '恢复'), findsOneWidget);
    expect(find.text('全部恢复'), findsOneWidget);
    // 旧的三个独立入口不存在：只有一个「源审计」分组标题。
    expect(find.text('源审计'), findsOneWidget);
    expect(find.text('导入诊断'), findsNothing);
    expect(find.text('源健康'), findsNothing);
    // 文案里没有「冻结」。
    expect(find.textContaining('冻结'), findsNothing);
  });

  testWidgets('筛选 chips 按标签筛', (tester) async {
    final app = await appWithAudit();
    await pumpAudit(tester, app);

    await tester.tap(find.widgetWithText(FilterChip, '异常'));
    await tester.pumpAndSettle();
    expect(find.textContaining('站二 · 不可用'), findsOneWidget);
    expect(find.textContaining('站一 · 有内容'), findsNothing);

    await tester.tap(find.widgetWithText(FilterChip, '健康'));
    await tester.pumpAndSettle();
    expect(find.textContaining('站一 · 有内容'), findsOneWidget);
    expect(find.textContaining('站二 · 不可用'), findsNothing);

    await tester.tap(find.widgetWithText(FilterChip, '全部'));
    await tester.pumpAndSettle();
    expect(find.textContaining('站一 · 有内容'), findsOneWidget);
    expect(find.textContaining('站二 · 不可用'), findsOneWidget);
  });

  testWidgets('冷却中站点可恢复', (tester) async {
    final app = await appWithAudit();
    await pumpAudit(tester, app);

    expect(app.coolingSources, isNotEmpty);
    await tester.tap(find.widgetWithText(TextButton, '恢复'));
    await tester.pumpAndSettle();
    expect(app.coolingSources, isEmpty);
    expect(find.text('当前没有冷却中的源'), findsOneWidget);
  });

  testWidgets('needs-ext 审计结果里有刷新订阅和删除站点', (tester) async {
    // 任务 20（用户 2026-12-06 16:09「那我也不知道应该填啥啊」）：
    // 手动填 ext 对普通用户不可行，needs-ext 站的修复操作改成两个能直接
    // 点的——刷新订阅（重新拉取该源的最新配置，维护者修好了 ext 就会带
    // 回来）和删除站点；编辑填 ext 只作高级入口，不主推。
    final app = await appWithAudit();
    app.auditResults = [
      const SourceHealth(
        key: 's1',
        name: '站一',
        status: 'ok-content',
        message: '有内容',
      ),
      const SourceHealth(
        key: 's2',
        name: '站二',
        status: 'needs-ext',
        message: '在站点编辑里补上 ext（通用站点填 {"siteUrl": ...}）',
      ),
    ];
    await pumpAudit(tester, app);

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

    // 删除站点：二次确认后真的删掉。
    await tester.tap(find.widgetWithText(TextButton, '删除站点'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(app.config!.sites.any((s) => s.key == 's2'), isFalse);
  });

  test('复制/导出报告里带上标签', () async {
    final app = await appWithAudit();
    final text = app.auditReportText();
    expect(text, contains('标签：健康'));
    expect(text, contains('标签：异常'));
  });
}
