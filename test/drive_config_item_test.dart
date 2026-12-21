import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/pages/detail_page.dart';
import 'package:juju/ui/shell/app_shell.dart';
import 'package:juju/ui/widgets/drive_config_sheet.dart';
import 'package:juju/ui/widgets/poster_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 首页只返回这一份 CMS JSON：一个正常影片 + 一个云盘配置操作项。
/// 其他请求一律抛错（没有网络）。
class _HomeFakeHttp extends AppHttp {
  static const homeJson =
      '{"code":1,"msg":"","page":1,"pagecount":1,"limit":20,"total":2,'
      '"list":['
      '{"vod_id":"1","vod_name":"正常影片","vod_pic":"https://example.com/poster.jpg","vod_remarks":"更新至第1集","vod_year":"2024"},'
      '{"vod_id":"清除阿里Token","vod_name":"清除阿里Token","vod_pic":"https://example.com/broken.jpg?x=1","vod_remarks":"","vod_year":""}'
      '],"class":[]}';

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    if (url == 'https://example.com/api.php') {
      return HttpResponseText(url, homeJson, 200, 'application/json');
    }
    throw Exception('no network in drive-config test: $url');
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

Future<AppState> _newApp() async {
  final tokens = <String, String>{};
  final source = SourceService(
    CmsSource(_HomeFakeHttp()),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    JarSpiderService(
      driveTokens: () => tokens,
      driveSeed: () => {},
      http: _HomeFakeHttp(),
    ),
  );
  return AppState(
    store: await LocalStore.create(),
    http: _HomeFakeHttp(),
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
}

const _cmsSite = SourceBean(
  key: 'cms',
  name: '测试 CMS 站',
  type: 1,
  api: 'https://example.com/api.php',
);

/// 用户 2026-12-06 15:33 反馈：点「清除阿里Token / 清除夸克Cookie /
/// 清除UC盘Cookie」闪退回桌面 + 海报裂图「参数错误」。
///
/// 根因：这些条目不是影片，是云盘蜘蛛站（玩偶哥哥 csp_WoGG）首页里混着
/// 返回的配置操作项。旧的防护只按站点判定（玩偶哥哥本身不是配置源），
/// 条目进了 DetailPage，详情页把配置伪 id 送进原生蜘蛛调 detailContent，
/// 加固壳 payload 让 JVM 原生崩溃（SIGSEGV，Dart try/catch 拦不住）。
/// 海报裂图也是同一批条目：蜘蛛给的 vod_pic 是图床 URL，缺参数时图床回
/// 一张 HTTP 200 的错误图，Flutter 认为加载成功，errorBuilder 不触发。
///
/// 修法不是 try/catch（拦不住原生崩溃），而是不调：条目级拦截 +
/// SourceService.detail 纵深防御 + 网格里不用海报卡片。
void main() {
  // 文件级 setUp：所有 group（包括纯 test() 的组）都会碰 LocalStore →
  // SharedPreferences；mock 只注册在「首页网格与点按」组内的 setUp 里
  // 时，别的组跑在没有 mock 的通道上，会抛 MissingPluginException。
  // 放到文件级后每个用例开始前都有 mock，组内重复注册也无害。
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('isDriveConfigItem', () {
    test('上报过的三条全命中', () {
      for (final name in ['清除阿里Token', '清除夸克Cookie', '清除UC盘Cookie']) {
        expect(isDriveConfigItem(VodItem(id: name, name: name)), isTrue);
      }
    });

    test('登入 / 登录 / 授权 / 排序 + 网盘名命中', () {
      expect(
        isDriveConfigItem(const VodItem(id: 'login-ali', name: '登入阿里')),
        isTrue,
      );
      expect(isDriveConfigItem(const VodItem(id: 'x', name: 'UC盘授权')), isTrue);
      expect(
        isDriveConfigItem(const VodItem(id: 'baidu-sort', name: '百度排序')),
        isTrue,
      );
      expect(
        isDriveConfigItem(const VodItem(id: 'q', name: '夸克 Cookie 登录')),
        isTrue,
      );
    });

    test('只有操作词、没有网盘名时不命中', () {
      expect(isDriveConfigItem(const VodItem(id: 'sort', name: '排序')), isFalse);
      expect(
        isDriveConfigItem(const VodItem(id: 'clear', name: '清除缓存')),
        isFalse,
      );
    });

    test('普通影片不命中', () {
      expect(isDriveConfigItem(const VodItem(id: '1', name: '正常影片')), isFalse);
      // 有网盘名、无操作词。
      expect(
        isDriveConfigItem(const VodItem(id: '2', name: '阿里巴巴与神灯')),
        isFalse,
      );
      // 有操作词、无网盘名。
      expect(isDriveConfigItem(const VodItem(id: '3', name: '清除记忆')), isFalse);
    });
  });

  group('SourceService.detail 纵深防御', () {
    test('配置操作项直接返回 null，不碰网络', () async {
      final app = await _newApp();
      expect(
        await app.sourceService.detail(
          _cmsSite,
          '清除阿里Token',
          name: '清除阿里Token',
        ),
        isNull,
      );
      expect(
        await app.sourceService.detail(
          _cmsSite,
          '清除夸克Cookie',
          name: '清除夸克Cookie',
        ),
        isNull,
      );
    });

    test('正常条目仍走详情请求（假网络抛错，证明没被拦截）', () async {
      final app = await _newApp();
      await expectLater(
        app.sourceService.detail(_cmsSite, '1', name: '正常影片'),
        throwsA(anything),
      );
    });
  });

  group('首页网格与点按', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    late Directory supportDir;
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      supportDir = await Directory.systemTemp.createTemp('juju-drive-cfg-');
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

    Future<AppState> pumpHome(WidgetTester tester) async {
      final app = await _newApp();
      await app.acceptEula();
      app.profiles = [
        ConfigProfile(
          id: 'p1',
          name: '测试源',
          url: '',
          rawJson: jsonEncode(SiteConfig(sites: [_cmsSite]).toJson()),
          importedAt: DateTime.now(),
          siteCount: 1,
        ),
      ];
      await app.activateProfile('p1');
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        AppScope(
          state: app,
          child: MaterialApp(
            theme: ThemeData.light(useMaterial3: true),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: 47, bottom: 34),
              ),
              child: AppShell(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return app;
    }

    testWidgets('配置操作项不是海报卡片，是图标 + 名字的占位卡', (tester) async {
      await pumpHome(tester);

      // 只有正常影片一张海报卡片；配置项用图标占位卡，不加载海报。
      expect(find.byType(PosterCard), findsOneWidget);
      expect(find.text('正常影片'), findsOneWidget);
      expect(find.text('清除阿里Token'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_sync_rounded), findsOneWidget);
    });

    testWidgets('点配置操作项进网盘配置面板，不进详情页', (tester) async {
      await pumpHome(tester);

      await tester.tap(find.text('清除阿里Token'));
      await tester.pumpAndSettle();

      expect(find.byType(DriveConfigPanel), findsOneWidget);
      expect(find.byType(DetailPage), findsNothing);
    });

    testWidgets('点正常影片仍进详情页', (tester) async {
      await pumpHome(tester);

      await tester.tap(find.text('正常影片'));
      await tester.pumpAndSettle();

      expect(find.byType(DetailPage), findsOneWidget);
    });
  });
}
