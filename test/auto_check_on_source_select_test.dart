import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:shared_preferences/shared_preferences.dart';

/// 按 URL 返回写死的 CMS 首页体；不在表里的 URL 直接抛错（模拟请求失败）。
/// [delays] 里的 URL 先等指定时长再返回（模拟慢站，测检测中切源的排队）。
class _ProbeFakeHttp extends AppHttp {
  _ProbeFakeHttp(this.bodies, this.calls, [this.delays = const {}]);

  final Map<String, String> bodies;
  final Map<String, int> calls;
  final Map<String, Duration> delays;

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    calls[url] = (calls[url] ?? 0) + 1;
    final delay = delays[url];
    if (delay != null) await Future<void>.delayed(delay);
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

String _configJson(List<SourceBean> sites) =>
    jsonEncode(SiteConfig(sites: sites).toJson());

Future<AppState> _newApp(
  Map<String, String> bodies,
  Map<String, int> calls, [
  Map<String, Duration> delays = const {},
  DateTime Function()? clock,
]) async {
  final tokens = <String, String>{};
  final http = _ProbeFakeHttp(bodies, calls, delays);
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
    clock: clock,
  );
}

Future<void> _setProfile(
  AppState app,
  List<SourceBean> sites, {
  String id = 'p1',
  String name = '测试源',
  String url = '',
}) async {
  app.profiles = [
    ConfigProfile(
      id: id,
      name: name,
      url: url,
      rawJson: _configJson(sites),
      importedAt: DateTime.now(),
      siteCount: sites.length,
    ),
  ];
  await app.activateProfile(id);
}

const _okSite = SourceBean(
  key: 'ok',
  name: '好站',
  type: 1,
  api: 'https://ok.example/api.php',
);
const _badSite = SourceBean(
  key: 'bad',
  name: '坏站',
  type: 1,
  api: 'https://bad.example/api.php',
);
const _jarSite = SourceBean(key: 'jar', name: 'JAR站', type: 3, api: 'csp_Test');

/// v3.0.5（用户 2026-12-06 22:18–22:19 重新设计）：选源后后台自动检测
/// 该源全部站点，结果写共享健康度，站点行上的标签直接读它；用户不感知
/// 检测这一步（没有「审计」字样、没有检测进度 UI）。
///
/// 闪退防护（原来点「源审计」闪退的根因）：JAR 蜘蛛站不主动探测——安卓上
/// JAR 蜘蛛跑在进程内 ART 里，加固壳原生崩溃（SIGSEGV）会直接杀掉整个
/// 应用进程，Dart try/catch 拦不住；所以自动检测只探非 JAR 站。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-auto-check-');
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

  test('选源后自动检测：CMS 站被探、标签逐条出现', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['影片1']),
    }, calls);
    await _setProfile(app, [_okSite, _badSite]);

    await app.autoCheckCurrentSource();

    expect(calls['https://ok.example/api.php'], 1);
    expect(calls['https://bad.example/api.php'], 1);
    expect(app.siteHealthTags(_okSite), {SiteHealthTag.healthy});
    expect(app.siteHealthTags(_badSite), {SiteHealthTag.abnormal});
    expect(app.latestProbeOf('ok')?.ok, isTrue);
    expect(app.latestProbeOf('bad')?.ok, isFalse);
  });

  test('JAR 站不被自动检测：jarReady 为 true 时也不探', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['影片1']),
    }, calls);
    await _setProfile(app, [_okSite, _jarSite]);
    // 真机上 JVM 运行时装好时 JAR 站才是可用的（isSiteUsable 包含
    // jarReady && isJarSpider）；没有跳过逻辑时它会被探到。
    app.jarReady = true;
    expect(app.usableSites.map((s) => s.key), contains('jar'));

    await app.autoCheckCurrentSource();

    expect(calls['https://ok.example/api.php'], 1);
    // JAR 站没被探过：没有探测记录、不挂标签。
    expect(app.latestProbeOf('jar'), isNull);
    expect(app.siteHealthTags(_jarSite), isEmpty);
  });

  test('两小时内重复选源不重新检测：用最近一次的结果', () async {
    final calls = <String, int>{};
    var now = DateTime(2026, 12, 6, 12);
    final app = await _newApp(
      {
        'https://ok.example/api.php': _cmsBody(['影片1']),
      },
      calls,
      {},
      () => now,
    );
    await _setProfile(app, [_okSite, _badSite]);

    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 1);
    expect(calls['https://bad.example/api.php'], 1);
    expect(app.lastAutoCheckAt('p1'), now);

    // 1 小时 59 分后再次选中：不重新检测，标签保持上次的。
    now = now.add(const Duration(hours: 1, minutes: 59));
    await app.autoCheckCurrentSource();
    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 1);
    expect(calls['https://bad.example/api.php'], 1);
    expect(app.siteHealthTags(_okSite), {SiteHealthTag.healthy});
    expect(app.lastAutoCheckAt('p1'), DateTime(2026, 12, 6, 12));
  });

  test('超过两小时后再次选源重新检测', () async {
    final calls = <String, int>{};
    var now = DateTime(2026, 12, 6, 12);
    final app = await _newApp(
      {
        'https://ok.example/api.php': _cmsBody(['影片1']),
      },
      calls,
      {},
      () => now,
    );
    await _setProfile(app, [_okSite, _badSite]);

    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 1);

    now = now.add(const Duration(hours: 2, minutes: 1));
    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 2);
    expect(calls['https://bad.example/api.php'], 2);
    expect(app.lastAutoCheckAt('p1'), now);
  });

  test('手动刷新不受两小时节流限制，刷新后重新开始计时', () async {
    final calls = <String, int>{};
    var now = DateTime(2026, 12, 6, 12);
    final app = await _newApp(
      {
        'https://ok.example/api.php': _cmsBody(['影片1']),
      },
      calls,
      {},
      () => now,
    );
    await _setProfile(app, [_okSite, _badSite]);

    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 1);

    // 30 分钟后手动刷新：立即重新检测。
    now = now.add(const Duration(minutes: 30));
    await app.recheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 2);
    expect(calls['https://bad.example/api.php'], 2);
    expect(app.lastAutoCheckAt('p1'), now);

    // 手动刷新也算一次检测：接下来两小时内自动检测不再跑。
    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 2);
  });

  test('检测进行中切源：只跑最新的快照', () async {
    const aSite = SourceBean(
      key: 'a',
      name: 'A站',
      type: 1,
      api: 'https://a.example/api.php',
    );
    const bSite = SourceBean(
      key: 'b',
      name: 'B站',
      type: 1,
      api: 'https://b.example/api.php',
    );
    final calls = <String, int>{};
    final app = await _newApp(
      {
        'https://a.example/api.php': _cmsBody(['影片A']),
        'https://b.example/api.php': _cmsBody(['影片B']),
      },
      calls,
      {'https://a.example/api.php': const Duration(milliseconds: 300)},
    );
    await _setProfile(app, [aSite], id: 'pA', name: '源A');
    app.profiles = [
      ...app.profiles,
      ConfigProfile(
        id: 'pB',
        name: '源B',
        url: '',
        rawJson: _configJson([bSite]),
        importedAt: DateTime.now(),
        siteCount: 1,
      ),
    ];

    // A 的检测跑起来（慢站，300ms）；不等它跑完就切到 B 再检测。
    final first = app.autoCheckCurrentSource();
    await app.activateProfile('pB');
    await app.autoCheckCurrentSource();
    await first;

    expect(calls['https://a.example/api.php'], 1);
    expect(calls['https://b.example/api.php'], 1);
    expect(app.siteHealthTags(aSite), {SiteHealthTag.healthy});
    expect(app.siteHealthTags(bSite), {SiteHealthTag.healthy});
  });

  test('自动检测顺带打「过滤」标签：首页内容命中关键词', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['R18 某某', '流浪地球']),
      'https://clean.example/api.php': _cmsBody(['流浪地球']),
    }, calls);
    const cleanSite = SourceBean(
      key: 'clean',
      name: '干净站',
      type: 1,
      api: 'https://clean.example/api.php',
    );
    await _setProfile(app, [_okSite, cleanSite]);

    await app.autoCheckCurrentSource();

    expect(app.siteHealthTags(_okSite), {
      SiteHealthTag.healthy,
      SiteHealthTag.filtered,
    });
    expect(app.siteHealthTags(cleanSite), {SiteHealthTag.healthy});
  });

  test('订阅刷新后下次选源重新检测', () async {
    final calls = <String, int>{};
    const configUrl = 'https://p1.example/config.json';
    final bodies = {
      'https://ok.example/api.php': _cmsBody(['影片1']),
      configUrl: _configJson([_okSite, _badSite]),
    };
    final app = await _newApp(bodies, calls);
    await _setProfile(app, [_okSite, _badSite], url: configUrl);

    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 1);

    // 刷新订阅（重新拉取同一份配置）：标记清掉，下次检测重新跑。
    await app.refreshProfile('p1');
    await app.autoCheckCurrentSource();
    expect(calls['https://ok.example/api.php'], 2);
    expect(calls['https://bad.example/api.php'], 2);
  });
}
