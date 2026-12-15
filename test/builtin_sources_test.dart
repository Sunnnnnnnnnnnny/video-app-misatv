import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/core/net/url_utils.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/services/builtin_source_updater.dart';
import 'package:juju/services/builtin_sources.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/legacy_live_cleanup.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  _FakeHttp(this.responses);

  /// key 是 normalizeHostUrl 之后的订阅地址（中文域名会被转成 punycode）。
  final Map<String, String> responses;
  final List<String> requests = [];

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    requests.add(url);
    final body = responses[normalizeHostUrl(url)];
    if (body == null) throw Exception('404: $url');
    return HttpResponseText(url, body, 200, 'application/json');
  }

  @override
  Future<HttpResponseText?> probeText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    int maxBytes = 32 << 10,
    bool useDoh = false,
    bool skipBinaryMedia = false,
  }) async => null;
}

Future<AppState> _newApp(AppHttp http) async {
  final tokens = <String, String>{};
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

String _siteConfig(String key) => jsonEncode({
  'sites': [
    {
      'key': key,
      'name': key.toUpperCase(),
      'type': 0,
      'api': 'https://$key.example/api',
    },
  ],
});

/// 从随包清单读 14 条内置源的地址（测试不走网络，也不硬编码 URL 表）。
List<Map<String, dynamic>> _builtinSourcesFromFile() {
  final data = jsonDecode(
    File('assets/builtin-sources.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  return (data['sources'] as List)
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
}

const _depotChildA = 'https://a.example/dc-a.json';
const _depotChildB = 'https://b.example/dc-b.json';

/// 每个内置源一个最小点播配置；王二小故意不给响应（模拟上游 #45/#53
/// 已知的导入失败）；小盒子多仓返回多仓列表（验证首仓懒加载）。
Map<String, String> _responsesForImport() {
  final sources = _builtinSourcesFromFile();
  final map = <String, String>{};
  for (var i = 0; i < sources.length; i++) {
    final source = sources[i];
    final url = (source['url'] ?? '').toString();
    final name = (source['name'] ?? '').toString();
    if (name == '王二小') continue; // 模拟失联：不给响应。
    if (url == 'http://xhztv.top/dc') {
      map[normalizeHostUrl(url)] = jsonEncode({
        'urls': [
          {'name': 'A', 'url': _depotChildA},
          {'name': 'B', 'url': _depotChildB},
        ],
      });
      continue;
    }
    map[normalizeHostUrl(url)] = _siteConfig('s$i');
  }
  map[normalizeHostUrl(_depotChildA)] = _siteConfig('a');
  map[normalizeHostUrl(_depotChildB)] = _siteConfig('b');
  return map;
}

ConfigProfile _profile({
  required String id,
  required String name,
  required String url,
  int siteCount = 0,
  String rawJson = '{}',
  String depotId = '',
  List<String> deletedSiteKeys = const [],
  List<String> addedSiteKeys = const [],
}) => ConfigProfile(
  id: id,
  name: name,
  url: url,
  rawJson: rawJson,
  importedAt: DateTime(2026, 12, 5),
  siteCount: siteCount,
  depotId: depotId,
  deletedSiteKeys: deletedSiteKeys,
  addedSiteKeys: addedSiteKeys,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // LocalStore.create() 要读 SharedPreferences：测试里用内存桩，
  // 否则 MissingPluginException（channel plugins.flutter.io/
  // shared_preferences 在 flutter test 下没有实现）。
  // 导入 / 删档案流程还会读应用支持目录（path_provider），同样用桩
  // 指向临时目录，否则导入全部报 MissingPluginException 而失败。
  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-builtin-test-');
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

  group('builtin-sources.json v3.1.0', () {
    test('清单是 VOD-only 的唯一事实来源：14 条、无直播字段', () {
      final data = jsonDecode(
        File('assets/builtin-sources.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(data['version'], '3.1.0');
      expect(data['app'], '流光');
      final sources = data['sources'] as List;
      expect(sources.length, 14);
      for (final entry in sources) {
        final e = Map<String, dynamic>.from(entry as Map);
        expect(e['category'], 'vod');
        expect(e['type'], 'tvbox-json');
        expect((e['url'] as String).startsWith('http'), isTrue);
        expect(e.containsKey('live_url'), isFalse);
        expect(e.containsKey('mirror'), isFalse);
      }
      // v2.0.0 已删除的顶层冗余 / 直播字段。
      expect(data.containsKey('live_import_urls'), isFalse);
      expect(data.containsKey('tvbox_import_urls'), isFalse);
      expect(data.containsKey('overlap_notes'), isFalse);
      expect(data.containsKey('live_url'), isFalse);
    });

    test('BuiltinSources.load 与清单版本一致', () async {
      expect(kBuiltinSourcesVersion, '3.1.0');
      final entries = await BuiltinSources.load();
      expect(entries.length, 14);
      expect(BuiltinSources.importableTvbox(entries).length, 14);
      // 导入进度初始文案用的总数与 importDefaultSources 里的 total 同源。
      expect(await BuiltinSources.importableCount(), 14);
      expect(entries.map((e) => e.name), contains('王二小'));
      // v3.0.9 新增 qist（qist/tvbox jsm，每日 bot 自动维护）。
      expect(entries.map((e) => e.name), contains('qist'));
    });
  });

  group('importDefaultSources', () {
    test('逐条上报进度：导入 / 跳过 / 失败计数与失败源名', () async {
      final http = _FakeHttp(_responsesForImport());
      final app = await _newApp(http);
      final progress = <String>[];
      final result = await importDefaultSources(
        app.profiles,
        app.importFromUrl,
        onProgress: (current, total, name) =>
            progress.add('$current/$total:$name'),
      );

      expect(result.total, 14);
      expect(result.imported, 13);
      expect(result.skipped, 0);
      // 王二小（上游 #45/#53 已知易失败）必须出现在失败名单里，
      // 不能静默跳过。
      expect(result.failed, 1);
      expect(result.failedNames, ['王二小']);
      expect(progress.length, 14);
      expect(progress.first, '1/14:ccdyd CatVod 0821');
      expect(progress.last, '14/14:qist');
      expect(app.profiles.length, 14);
    });

    test('第二遍全部跳过（按订阅地址 + 多仓仓库地址去重），失败仍上报', () async {
      final http = _FakeHttp(_responsesForImport());
      final app = await _newApp(http);
      await importDefaultSources(app.profiles, app.importFromUrl);
      final second = await importDefaultSources(
        app.profiles,
        app.importFromUrl,
      );

      expect(second.total, 14);
      expect(second.imported, 0);
      expect(second.skipped, 13);
      expect(second.failed, 1);
      expect(second.failedNames, ['王二小']);
    });

    test('多仓只加载第一个子仓，其余保持未加载（上游 #44 懒加载）', () async {
      final http = _FakeHttp(_responsesForImport());
      final app = await _newApp(http);
      await importDefaultSources(app.profiles, app.importFromUrl);

      final children = app.profiles
          .where((p) => p.depotId == 'http://xhztv.top/dc')
          .toList();
      expect(children.length, 2);
      final b = children.firstWhere((p) => p.url == _depotChildB);
      expect(b.isLazy, isTrue);
      // 非首子仓的正文从未被拉取。
      expect(http.requests.where((u) => u == _depotChildB), isEmpty);
    });
  });

  group('removeLegacyLiveSubscriptions', () {
    test('删旧直播残留与零站点订阅，混合配置 / 多仓子仓 / 内置源保留', () async {
      final http = _FakeHttp(const {});
      final app = await _newApp(http);
      final builtinUrl = _builtinSourcesFromFile().first['url'] as String;
      app.profiles = [
        _profile(
          id: 'live-guovin',
          name: 'Guovin 直播',
          url: kLegacyLiveUrls.first,
        ),
        _profile(
          id: 'empty-unknown',
          name: '空订阅',
          url: 'https://example.com/empty.json',
        ),
        _profile(
          id: 'mixed-fantaiying',
          name: '饭太硬',
          url: 'http://www.饭太硬.net/tv',
          siteCount: 5,
        ),
        _profile(
          id: 'lazy-depot-child',
          name: '子仓 B',
          url: _depotChildB,
          rawJson: '',
          depotId: 'http://xhztv.top/dc',
        ),
        _profile(id: 'builtin-zero', name: '内置源（0 站点）', url: builtinUrl),
        _profile(id: 'local-empty', name: '本地空配置', url: ''),
        _profile(
          id: 'tombstoned',
          name: '删空的订阅',
          url: 'https://example.com/emptied.json',
          deletedSiteKeys: const ['gone'],
        ),
      ];
      app.activeProfileId = 'live-guovin';

      final removed = await removeLegacyLiveSubscriptions(app);

      expect(removed, 2);
      final remaining = app.profiles.map((p) => p.id).toList();
      expect(
        remaining,
        containsAll([
          'mixed-fantaiying',
          'lazy-depot-child',
          'builtin-zero',
          'local-empty',
          'tombstoned',
        ]),
      );
      expect(remaining, isNot(contains('live-guovin')));
      expect(remaining, isNot(contains('empty-unknown')));
      // 激活档案被删后回落到第一个剩余点播档案。
      expect(app.activeProfileId, 'mixed-fantaiying');
    });

    test('没有符合条件的档案时什么都不做', () async {
      final http = _FakeHttp(const {});
      final app = await _newApp(http);
      app.profiles = [
        _profile(
          id: 'vod-ok',
          name: '饭太硬',
          url: 'http://www.饭太硬.net/tv',
          siteCount: 3,
        ),
      ];
      expect(await removeLegacyLiveSubscriptions(app), 0);
      expect(app.profiles.length, 1);
    });
  });

  group('BuiltinSourceUpdater', () {
    test('只刷新清单里的内置源地址，不再走硬编码 URL 表与镜像', () async {
      final refreshed = <String>[];
      final report = await BuiltinSourceUpdater.instance.checkNow(
        builtinUrls: {'https://builtin.example/a.json'},
        profiles: const [
          BuiltinProfileRef(
            id: 'a',
            name: 'A',
            url: 'https://builtin.example/a.json',
          ),
          BuiltinProfileRef(
            id: 'b',
            name: 'B',
            url: 'https://other.example/b.json',
          ),
        ],
        refresh: (id) async => refreshed.add(id),
        force: true,
      );
      expect(refreshed, ['a']);
      expect(report.refreshed, 1);
      expect(report.skipped, 0);
      expect(report.failed, isEmpty);
    });
  });
}
