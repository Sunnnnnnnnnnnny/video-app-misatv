import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/config_parser.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/legacy_live_cleanup.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 老刘备（https://raw.liucn.cc/box/m.json）里已知的 7 个直播站
///（2026-12-07 核实：234 个站里就这 7 个名字含直播 / LIVE；type 均为 3）。
const _liveSites = [
  {
    'key': 'huya',
    'name': '🐯┃虎牙┃直播',
    'type': 3,
    'api': './libs/js/drpy2.min.js',
  },
  {
    'key': 'douyu',
    'name': '🐟┃斗鱼┃直播',
    'type': 3,
    'api': './libs/js/drpy2.min.js',
  },
  {'key': 'yizhibo', 'name': '📽️┃一直播┃LIVE', 'type': 3, 'api': 'csp_Alllive'},
  {'key': 'qie', 'name': '🐧企鹅┃直播', 'type': 3, 'api': 'csp_XPath'},
  {'key': 'wanghong', 'name': '📽️网红┃直播', 'type': 3, 'api': 'csp_Yj1211'},
  {
    'key': 'gedou',
    'name': '🥎┃格斗┃直播',
    'type': 3,
    'api': './libs/js/drpy2.min.js',
  },
  {
    'key': 'bili-live',
    'name': '🅱️┃哔哩┃直播',
    'type': 3,
    'api': './libs/js/drpy2.min.js',
  },
];

/// 普通点播站（名字与 api 都不含直播信号）。
const _vodSites = [
  {
    'key': 'liangzi',
    'name': '量子采集',
    'type': 1,
    'api': 'https://liangzi.example/api.php',
  },
  {
    'key': 'modu',
    'name': '魔都采集',
    'type': 1,
    'api': 'https://modu.example/api.php',
  },
  {
    'key': 'baidu',
    'name': '百度采集',
    'type': 1,
    'api': 'https://baidu.example/api.php',
  },
];

Future<AppState> _newApp() async {
  final tokens = <String, String>{};
  final http = AppHttp();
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

ConfigProfile _profile({
  required String id,
  required String name,
  required String url,
  int siteCount = 0,
  String rawJson = '{}',
  String depotId = '',
  List<String> deletedSiteKeys = const [],
}) => ConfigProfile(
  id: id,
  name: name,
  url: url,
  rawJson: rawJson,
  importedAt: DateTime(2026, 12, 5),
  siteCount: siteCount,
  depotId: depotId,
  deletedSiteKeys: deletedSiteKeys,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('isLiveSite 直播站判定', () {
    test('老刘备已知的 7 个直播站全部命中', () {
      for (final s in _liveSites) {
        expect(
          ConfigParser.isLiveSite(
            api: s['api'] as String,
            name: s['name'] as String,
          ),
          isTrue,
          reason: '${s['name']} 应判定为直播站',
        );
      }
    });

    test('普通点播站保留', () {
      for (final s in _vodSites) {
        expect(
          ConfigParser.isLiveSite(
            api: s['api'] as String,
            name: s['name'] as String,
          ),
          isFalse,
          reason: '${s['name']} 是点播站，不应误伤',
        );
      }
    });

    test('边界：独立 LIVE 命中，粘着的 live 不算', () {
      // 「Live TV」「XXX LIVE」这种单独写的 LIVE 是直播站。
      expect(
        ConfigParser.isLiveSite(api: 'https://x.example/api', name: 'Live TV'),
        isTrue,
      );
      expect(
        ConfigParser.isLiveSite(api: 'https://x.example/api', name: '体育 LIVE'),
        isTrue,
      );
      // 「alive」里粘着的 live 不是独立词，不算；「LiveTV」粘着也不算。
      expect(
        ConfigParser.isLiveSite(api: 'https://x.example/api', name: 'alive 影视'),
        isFalse,
      );
      expect(
        ConfigParser.isLiveSite(api: 'https://x.example/api', name: 'LiveTV'),
        isFalse,
      );
    });

    test('边界：api 是 Alllive 蜘蛛即直播站，通用蜘蛛只看站名', () {
      expect(ConfigParser.isLiveSite(api: 'csp_Alllive', name: '普通站点'), isTrue);
      // csp_XPath / drpy2 是通用蜘蛛，站名不含直播信号就不是直播站。
      expect(ConfigParser.isLiveSite(api: 'csp_XPath', name: '普通站点'), isFalse);
      expect(
        ConfigParser.isLiveSite(api: './libs/js/drpy2.min.js', name: '普通站点'),
        isFalse,
      );
    });
  });

  group('导入时过滤直播站', () {
    test('7 直播 + 3 点播：只进 3 个点播站，报告里 7 个记 LIVE', () {
      final json = jsonEncode({
        'sites': [..._liveSites, ..._vodSites],
      });
      final parsed = ConfigParser.parse(json);
      expect(parsed.config.sites.length, 3);
      expect(parsed.config.sites.map((s) => s.name).toList(), [
        '量子采集',
        '魔都采集',
        '百度采集',
      ]);
      expect(parsed.report.total, 10);
      expect(parsed.report.ok, 3);
      expect(parsed.report.skipped, 7);
      expect(parsed.report.items.where((it) => it.reason == 'LIVE').length, 7);
      // 滤掉的站不进站点列表，自然也不进搜索、不参与审计。
      expect(parsed.config.sites.any((s) => s.name.contains('直播')), isFalse);
    });
  });

  group('removeLiveSitesFromImportedProfiles 启动清理旧档案', () {
    test('混有直播站的旧档案：rawJson 清掉 7 个直播站，siteCount 重算', () async {
      final app = await _newApp();
      final laomaJson = jsonEncode({
        'sites': [..._liveSites, ..._vodSites],
      });
      final cleanJson = jsonEncode({'sites': _vodSites});
      app.profiles = [
        // 模拟 v3.0.0 之前导入的旧档案：siteCount 含直播站（10）。
        _profile(
          id: 'laoma',
          name: '老刘备',
          url: 'https://raw.liucn.cc/box/m.json',
          siteCount: 10,
          rawJson: laomaJson,
        ),
        _profile(
          id: 'clean',
          name: '干净的源',
          url: 'https://clean.example/a.json',
          siteCount: 3,
          rawJson: cleanJson,
        ),
        _profile(
          id: 'lazy-depot-child',
          name: '子仓 B',
          url: 'https://depot.example/child-b.json',
          rawJson: '',
          depotId: 'https://depot.example/dc',
        ),
      ];

      final removed = await removeLiveSitesFromImportedProfiles(app);

      expect(removed, 7);
      final laoma = app.profiles.firstWhere((p) => p.id == 'laoma');
      expect(laoma.siteCount, 3);
      final laomaSites = (jsonDecode(laoma.rawJson) as Map)['sites'] as List;
      expect(laomaSites.length, 3);
      expect(laomaSites.map((s) => (s as Map)['name']).toList(), [
        '量子采集',
        '魔都采集',
        '百度采集',
      ]);
      expect(laoma.rawJson.contains('直播'), isFalse);
      // 没有直播站的档案原样不动。
      final clean = app.profiles.firstWhere((p) => p.id == 'clean');
      expect(clean.rawJson, cleanJson);
      expect(clean.siteCount, 3);
      // 多仓懒子仓不碰。
      final lazy = app.profiles.firstWhere((p) => p.id == 'lazy-depot-child');
      expect(lazy.rawJson, '');
      // 幂等：再跑一次什么都不清。
      expect(await removeLiveSitesFromImportedProfiles(app), 0);
    });

    test('没有直播站时什么都不做', () async {
      final app = await _newApp();
      final cleanJson = jsonEncode({'sites': _vodSites});
      app.profiles = [
        _profile(
          id: 'clean',
          name: '干净的源',
          url: 'https://clean.example/a.json',
          siteCount: 3,
          rawJson: cleanJson,
        ),
      ];
      expect(await removeLiveSitesFromImportedProfiles(app), 0);
      expect(app.profiles.single.rawJson, cleanJson);
      expect(app.profiles.single.siteCount, 3);
    });

    test('墓碑站点不计入重算：删过的直播站不重复扣数', () async {
      final app = await _newApp();
      // 用户之前手动删过「虎牙┃直播」（墓碑），旧 siteCount 已不含它（9）。
      final laomaJson = jsonEncode({
        'sites': [..._liveSites, ..._vodSites],
      });
      app.profiles = [
        _profile(
          id: 'laoma',
          name: '老刘备',
          url: 'https://raw.liucn.cc/box/m.json',
          siteCount: 9,
          rawJson: laomaJson,
          deletedSiteKeys: const ['huya'],
        ),
      ];
      final removed = await removeLiveSitesFromImportedProfiles(app);
      expect(removed, 7);
      final laoma = app.profiles.single;
      // 重解析后 3 个点播站，墓碑里的虎牙已不在其中，不重复扣。
      expect(laoma.siteCount, 3);
    });
  });
}
