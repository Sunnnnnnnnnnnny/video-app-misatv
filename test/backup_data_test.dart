import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/services/backup_data.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/config_parser.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 备份导出路径往返测试要建 AppState：LocalStore 走 SharedPreferences
  // 内存桩，应用支持目录走 path_provider 桩（指向临时目录），否则
  // flutter test 下报 MissingPluginException。
  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-backup-test-');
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

  test('原生备份可以原样解析', () {
    final text = jsonEncode({
      'kind': 'juju-backup',
      'version': 1,
      'profiles': [
        {
          'id': 'p1',
          'name': '测试',
          'url': 'https://example.com/a.json',
          'rawJson': '{"sites":[{"key":"a","type":1,"api":"https://a"}]}',
        },
      ],
      'activeProfileId': 'p1',
    });
    final parsed = BackupData.parse(text);
    expect(parsed['kind'], 'juju-backup');
    expect((parsed['profiles'] as List).length, 1);
  });

  test('旧版 Win-Box 备份的 userConfig 能转成当前档案', () {
    final text = jsonEncode({
      'app': 'win-box',
      'kind': 'win-box-backup',
      'version': 1,
      'settings': {
        'userConfig': {
          'version': 2,
          'apiUrl': 'https://example.com/sub.json',
          'global': {
            'spider': 'https://example.com/spider.jar',
            'flags': ['qq'],
          },
          'sources': [
            {'key': 'a', 'name': 'A', 'type': 1, 'api': 'https://a'},
            {'key': 'b', 'name': 'B', 'type': 3, 'api': 'csp_B'},
          ],
          'parses': [],
          'ui': {'activeSourceKey': 'b'},
        },
        'driveTokens': {'quark': 'cookie=1'},
      },
    });
    final parsed = BackupData.parse(text);
    final profiles = parsed['profiles'] as List;
    expect(profiles.length, 1);
    final raw = jsonDecode((profiles.first as Map)['rawJson'] as String) as Map;
    expect((raw['sites'] as List).length, 2);
    expect(raw['spider'], 'https://example.com/spider.jar');
    expect(parsed['activeSiteKey'], 'b');
    final drives = parsed['driveAccounts'] as List;
    expect(drives.length, 1);
    expect((drives.first as Map)['provider'], 'quark');
  });

  test('直接选 user-config.json 也能导入', () {
    final inner = jsonEncode({
      'version': 2,
      'sources': [
        {'key': 'a', 'name': 'A', 'type': 0, 'api': 'https://a'},
      ],
    });
    final text = jsonEncode({'user-config': inner});
    final parsed = BackupData.parse(text);
    final profiles = parsed['profiles'] as List;
    expect(profiles.length, 1);
  });

  test('备份版本高于当前会拒绝', () {
    final text = jsonEncode({
      'kind': 'juju-backup',
      'version': 99,
      'profiles': [],
    });
    expect(() => BackupData.parse(text), throwsFormatException);
  });

  test('合并导出按 key 去重，并回填不同档案的 jar', () {
    final one = ConfigParser.parse(
      jsonEncode({
        'spider': 'https://a/spider.jar',
        'sites': [
          {'key': 'same', 'name': 'S1', 'type': 1, 'api': 'https://a'},
          {'key': 'only1', 'name': 'O1', 'type': 1, 'api': 'https://a'},
        ],
        'flags': ['qq'],
      }),
    ).config;
    final two = ConfigParser.parse(
      jsonEncode({
        'spider': 'https://b/spider.jar',
        'sites': [
          {'key': 'same', 'name': 'S2', 'type': 1, 'api': 'https://b'},
          {'key': 'only2', 'name': 'O2', 'type': 1, 'api': 'https://b'},
        ],
        'flags': ['iqiyi'],
      }),
    ).config;
    final merged = ConfigParser.mergeForExport([one, two]);
    expect(merged.sites.map((e) => e.key), ['same', 'only1', 'only2']);
    expect(merged.sites.first.jar, isEmpty);
    expect(merged.sites[2].jar, 'https://b/spider.jar');
    expect(merged.flags, containsAll(['qq', 'iqiyi']));
  });

  test('备份导出路径往返：buildBackupData 产物可被 parse 原样读回', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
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
    final app = AppState(
      store: await LocalStore.create(),
      http: http,
      sourceService: source,
      searchService: SearchService(source),
      driveTokens: tokens,
    );
    // 先导入一份订阅，再导出：导出的 rawJson 必须能重新解析出同样的源。
    await app.importFromJson(
      jsonEncode({
        'sites': [
          {'key': 'a', 'name': 'A', 'type': 1, 'api': 'https://a'},
        ],
      }),
      name: '测试档案',
    );
    final text = jsonEncode(app.buildBackupData());
    final parsed = BackupData.parse(text);
    expect(parsed['kind'], 'juju-backup');
    final profiles = parsed['profiles'] as List;
    expect(profiles.length, 1);
    expect((profiles.first as Map)['name'], '测试档案');
    final raw = jsonDecode((profiles.first as Map)['rawJson'] as String) as Map;
    expect((raw['sites'] as List).length, 1);
    expect(parsed['activeProfileId'], app.activeProfileId);
  });
}
