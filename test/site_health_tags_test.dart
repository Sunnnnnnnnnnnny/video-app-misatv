import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/source_health.dart';
import 'package:juju/models/vod.dart';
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

const _emptyCmsBody = '{"list":[],"class":[]}';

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

Future<void> _setProfile(AppState app, List<SourceBean> sites) async {
  app.profiles = [
    ConfigProfile(
      id: 'p1',
      name: '测试源',
      url: '',
      rawJson: jsonEncode(SiteConfig(sites: sites).toJson()),
      importedAt: DateTime.now(),
      siteCount: sites.length,
    ),
  ];
  await app.activateProfile('p1');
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
const _emptySite = SourceBean(
  key: 'empty',
  name: '空站',
  type: 1,
  api: 'https://empty.example/api.php',
);

/// 任务 15/17 的健康层：多标签（健康 / 异常 / 冷却中）由
/// AppState.siteHealthTags 统一算（最新探测结果 + 熔断器记录）；片库健康
/// 口径（可用且未冷却、未被标记失败）由 isSiteHealthyForLibrary 统一算；
/// v3.0.5：选源后由 autoCheckCurrentSource 自动检测并打标签。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-health-tags-');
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

  test('没探过、没冷却的站不挂标签', () async {
    final calls = <String, int>{};
    final app = await _newApp({}, calls);
    await _setProfile(app, [_okSite, _badSite]);
    expect(app.siteHealthTags(_okSite), isEmpty);
    expect(app.latestProbeOf('ok'), isNull);
  });

  test('探测 ok 挂健康；探测失败挂异常', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['影片1']),
      'https://empty.example/api.php': _emptyCmsBody,
    }, calls);
    await _setProfile(app, [_okSite, _badSite, _emptySite]);

    final okHealth = await app.probeSite(_okSite);
    expect(okHealth.ok, isTrue);
    expect(app.siteHealthTags(_okSite), {SiteHealthTag.healthy});

    final badHealth = await app.probeSite(_badSite);
    expect(badHealth.ok, isFalse);
    expect(app.siteHealthTags(_badSite), {SiteHealthTag.abnormal});

    final emptyHealth = await app.probeSite(_emptySite);
    expect(emptyHealth.status, 'empty');
    expect(app.siteHealthTags(_emptySite), {SiteHealthTag.abnormal});
  });

  test('健康 + 冷却中可以同时挂（探测 ok 后搜索又失败进冷却）', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['影片1']),
    }, calls);
    await _setProfile(app, [_okSite]);
    await app.probeSite(_okSite);
    expect(app.siteHealthTags(_okSite), {SiteHealthTag.healthy});

    app.searchService.markSiteFailed(_okSite, '搜索超时');
    app.searchService.markSiteFailed(_okSite, '搜索超时');
    expect(app.siteHealthTags(_okSite), {
      SiteHealthTag.healthy,
      SiteHealthTag.cooling,
    });
  });

  test('异常 + 冷却中可以同时挂', () async {
    final calls = <String, int>{};
    final app = await _newApp({}, calls);
    await _setProfile(app, [_badSite]);
    await app.probeSite(_badSite);
    expect(app.siteHealthTags(_badSite), {SiteHealthTag.abnormal});

    app.searchService.markSiteFailed(_badSite, '又失败');
    expect(app.siteHealthTags(_badSite), {
      SiteHealthTag.abnormal,
      SiteHealthTag.cooling,
    });
  });

  test('「可修复」标签不存在：只剩健康 / 异常 / 冷却中 / 过滤四个', () {
    expect(SiteHealthTag.values.map((t) => t.label).toList(), [
      '健康',
      '异常',
      '冷却中',
      '过滤',
    ]);
  });

  test('「过滤」是独立维度：健康站内容命中关键词 → 健康 + 过滤', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['R18 某某']),
    }, calls);
    await _setProfile(app, [_okSite]);
    final result = await app.probeSite(_okSite);
    expect(result.status, 'ok-content');
    expect(result.filteredContent, isTrue);
    expect(app.siteHealthTags(_okSite), {
      SiteHealthTag.healthy,
      SiteHealthTag.filtered,
    });
  });

  test('异常站也能挂过滤：站名本身命中关键词', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://adult.example/api.php': _emptyCmsBody,
    }, calls);
    const adultSite = SourceBean(
      key: 'adult',
      name: '成人采集',
      type: 1,
      api: 'https://adult.example/api.php',
    );
    await _setProfile(app, [adultSite]);
    final result = await app.probeSite(adultSite);
    expect(result.status, 'empty');
    expect(result.filteredContent, isTrue);
    expect(app.siteHealthTags(adultSite), {
      SiteHealthTag.abnormal,
      SiteHealthTag.filtered,
    });
  });

  test('三个标签可以同时挂：异常 + 冷却中 + 过滤', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://adult.example/api.php': _emptyCmsBody,
    }, calls);
    const adultSite = SourceBean(
      key: 'adult',
      name: '成人采集',
      type: 1,
      api: 'https://adult.example/api.php',
    );
    await _setProfile(app, [adultSite]);
    final result = await app.probeSite(adultSite);
    expect(result.status, 'empty');
    expect(result.filteredContent, isTrue);
    // 空首页探测算成功（清熔断记录），再失败 2 次进冷却。
    app.searchService.markSiteFailed(adultSite, '抖一下');
    app.searchService.markSiteFailed(adultSite, '又抖一下');
    expect(app.siteHealthTags(adultSite), {
      SiteHealthTag.abnormal,
      SiteHealthTag.cooling,
      SiteHealthTag.filtered,
    });
  });

  test('干净内容不挂过滤；fromHome 默认不带过滤', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['流浪地球']),
    }, calls);
    await _setProfile(app, [_okSite]);
    final result = await app.probeSite(_okSite);
    expect(result.filteredContent, isFalse);
    expect(app.siteHealthTags(_okSite), {SiteHealthTag.healthy});

    final fromHome = SourceHealth.fromHome(_okSite, const CmsResult());
    expect(fromHome.filteredContent, isFalse);
  });

  test('needs-ext（JS 蜘蛛）只挂异常；JAR 蜘蛛空首页同样只挂异常', () async {
    final calls = <String, int>{};
    final app = await _newApp({}, calls);
    const jsSite = SourceBean(
      key: 'js',
      name: 'JS站',
      type: 3,
      api: 'https://example.com/spider.js',
    );
    const jarSite = SourceBean(
      key: 'jar',
      name: 'JAR站',
      type: 3,
      api: 'csp_Test',
    );
    await _setProfile(app, [jsSite, jarSite]);

    app.cacheHomeProbe(SourceHealth.fromHome(jsSite, const CmsResult()));
    expect(app.siteHealthTags(jsSite), {SiteHealthTag.abnormal});

    app.cacheHomeProbe(SourceHealth.fromHome(jarSite, const CmsResult()));
    expect(app.siteHealthTags(jarSite), {SiteHealthTag.abnormal});
  });

  test('片库健康口径：没失败记录算健康；失败 1 次就不健康；恢复后又健康', () async {
    final calls = <String, int>{};
    final app = await _newApp({}, calls);
    await _setProfile(app, [_okSite, _badSite]);

    expect(app.isSiteHealthyForLibrary(_okSite), isTrue);
    expect(app.libraryUnhealthyReason(_okSite), isNull);

    app.searchService.markSiteFailed(_okSite, '抖一下');
    expect(app.isSiteHealthyForLibrary(_okSite), isFalse);
    expect(app.libraryUnhealthyReason(_okSite), '最近失败');

    app.searchService.markSiteFailed(_okSite, '又抖一下');
    expect(app.libraryUnhealthyReason(_okSite), '冷却中');

    await app.resetSourceHealthOf(_okSite);
    expect(app.isSiteHealthyForLibrary(_okSite), isTrue);
  });

  test('自动跳转候选跳过失败与冷却站，不发请求', () async {
    final calls = <String, int>{};
    final app = await _newApp({
      'https://ok.example/api.php': _cmsBody(['影片1']),
      'https://empty.example/api.php': _emptyCmsBody,
    }, calls);
    const cSite = SourceBean(
      key: 'c',
      name: 'C站',
      type: 1,
      api: 'https://ok.example/api.php',
    );
    await _setProfile(app, [_okSite, _badSite, cSite]);
    app.searchService.markSiteFailed(_badSite, '挂了');

    final found = await app.findNextContentfulSite(afterKey: 'ok');
    expect(found?.key, 'c');
    expect(calls['https://bad.example/api.php'], isNull);
  });
}
