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

/// 按 URL 返回写死的 CMS 首页体；记录所有请求过的 URL（断言 JAR 包地址
/// 从没被请求过——审计根本没去碰 JAR 站）。
class _AuditFakeHttp extends AppHttp {
  _AuditFakeHttp(this.bodies, this.calls);

  final Map<String, String> bodies;
  final List<String> calls;

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    calls.add(url);
    final body = bodies[url];
    if (body == null) throw Exception('audit fake: no body for $url');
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

Future<AppState> _newApp(Map<String, String> bodies, List<String> calls) async {
  final tokens = <String, String>{};
  final http = _AuditFakeHttp(bodies, calls);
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

/// v3.0.5（用户 2026-12-06 22:10 反馈「点源审计之后就会闪退」）：
/// 审计不再主动探测 JAR 蜘蛛站——安卓上 JAR 蜘蛛跑在进程内 ART 里
/// （DexClassLoader + System.load 壳内 .so），加固壳原生崩溃（SIGSEGV）
/// 会直接杀掉整个应用进程，Dart try/catch 拦不住。批量审计会把订阅里
/// 所有没浏览过的 JAR 站都跑一遍，撞上坏壳的概率远高于平时只看当前站。
///
/// - CMS 站照常探测；JAR 站不发任何请求（连 jar 包都不下载），结果标
///   `skipped`（「未探测」），不记最新探测、不写熔断器、不挂标签、
///   不影响片库健康口径；
/// - 有上次探测结果的 JAR 站沿用上次结果；
/// - 报告里跳过行标 SKIP，不是 FAIL。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-audit-jar-');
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

  const cmsSite = SourceBean(
    key: 'cms1',
    name: 'CMS 站',
    type: 1,
    api: 'https://cms1.example/api.php',
  );
  const jarSite = SourceBean(
    key: 'jar1',
    name: 'JAR 站',
    type: 3,
    api: 'csp_Test',
    jar: 'https://jar.example/spider.jar',
  );
  const jarSiteProbed = SourceBean(
    key: 'jar2',
    name: 'JAR 站（探过）',
    type: 3,
    api: 'csp_Test2',
    jar: 'https://jar.example/spider2.jar',
  );

  Future<AppState> appWithMixedSites(List<String> calls) async {
    final app = await _newApp({
      'https://cms1.example/api.php': _cmsBody(['片一', '片二']),
    }, calls);
    await app.acceptEula();
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '测试源',
        url: '',
        rawJson: jsonEncode(
          SiteConfig(sites: [cmsSite, jarSite, jarSiteProbed]).toJson(),
        ),
        importedAt: DateTime.now(),
        siteCount: 3,
      ),
    ];
    await app.activateProfile('p1');
    // JAR 站可用（真机上 JVM 已装好时就是 true）；没它 JAR 站根本不进
    // usableSites，测不到跳过逻辑。
    app.jarReady = true;
    // jar2 有上次探测结果（ok），审计应沿用它；jar1 没探过，应标 skipped。
    app.cacheHomeProbe(
      const SourceHealth(
        key: 'jar2',
        name: 'JAR 站（探过）',
        status: 'ok-content',
        message: '有内容',
      ),
    );
    return app;
  }

  test('审计只探非 JAR 站：JAR 站不发请求、标未探测、不记健康度', () async {
    final calls = <String>[];
    final app = await appWithMixedSites(calls);

    await app.auditSources();

    expect(app.auditingSources, isFalse);
    expect(app.auditTotal, 3);
    expect(app.auditDone, 3);
    expect(app.auditResults.length, 3);
    // 结果按站点顺序回填。
    final cms = app.auditResults[0];
    final jar = app.auditResults[1];
    final jarOld = app.auditResults[2];
    expect(cms.key, 'cms1');
    expect(cms.ok, isTrue);
    expect(cms.status, 'ok-content');
    expect(jar.key, 'jar1');
    expect(jar.skipped, isTrue);
    expect(jar.status, 'skipped');
    expect(jar.statusLabel, '未探测');
    expect(jar.message, contains('JAR'));
    // 有上次探测结果的 JAR 站沿用上次结果，不标 skipped。
    expect(jarOld.key, 'jar2');
    expect(jarOld.ok, isTrue);
    expect(jarOld.skipped, isFalse);
    // JAR 站根本没被碰过：jar 包地址一次都没请求过。
    expect(calls.any((u) => u.contains('jar.example')), isFalse);
    expect(calls, contains('https://cms1.example/api.php'));
    // 没探过的 JAR 站不记最新探测、不写熔断器、不挂标签。
    expect(app.latestProbeOf('jar1'), isNull);
    final jarBean = app.config!.sites.firstWhere((s) => s.key == 'jar1');
    expect(
      app.searchService.breaker.failureCount(
        SearchService.healthKeyOf(jarBean),
      ),
      0,
    );
    expect(app.siteHealthTags(jarBean), isEmpty);
    // 片库健康口径不受影响：没探过的 JAR 站仍按健康算，照常进片库。
    expect(app.isSiteHealthyForLibrary(jarBean), isTrue);
    expect(app.healthyLibrarySites.map((s) => s.key), contains('jar1'));
    // 报告里跳过行标 SKIP，不是 FAIL。
    final report = app.auditReportText();
    expect(report, contains('SKIP\tJAR 站\t未探测'));
    expect(report, contains('OK\tCMS 站\t有内容'));
    expect(report, isNot(contains('FAIL\tJAR 站')));
  });

  testWidgets('审计分组里跳过行显示「未探测」', (tester) async {
    final calls = <String>[];
    final app = await appWithMixedSites(calls);
    await app.auditSources();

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

    expect(find.textContaining('未探测'), findsOneWidget);
    expect(find.textContaining('JAR 蜘蛛站'), findsOneWidget);
    // 跳过行不算异常：标题栏的异常计数是 0 个异常。
    expect(find.text('0 个异常'), findsOneWidget);
  });
}
