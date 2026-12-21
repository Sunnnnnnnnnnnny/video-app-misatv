import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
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
import 'package:juju/ui/pages/home_page.dart';
import 'package:juju/ui/shell/app_shell.dart';
import 'package:juju/ui/widgets/source_site_accordion.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 首页请求一律返回有内容的 CMS 首页（片库能正常浏览）。
class _HomeFakeHttp extends AppHttp {
  static const _goodBody =
      '{"list":[{"vod_id":"1","vod_name":"影片1","vod_pic":"","vod_remark":"","vod_year":"","vod_area":"","vod_actor":"","vod_director":"","vod_content":""}],"class":[]}';

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => HttpResponseText(url, _goodBody, 200);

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
  final http = _HomeFakeHttp();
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

/// v3.0.5（用户 2026-12-06 22:42 纠正「只是不要选择」）：搜索页（片库）
/// 只拿掉源/站点联级选择器；浏览（海报墙、首页内容加载）与
/// 搜索（搜索框、搜索全部站开关、类型 chips）都留着。选源选站只在设置里
/// 的手风琴做。
/// v3.0.7：片库自动跳转已删（审计只在设置里进行），浏览只剩海报墙与
/// 首页内容加载。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-no-selector-');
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

  Future<void> pumpPhoneShell(WidgetTester tester, AppState app) async {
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
  }

  testWidgets('搜索页没有源/站点选择器，但浏览与搜索都在', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: jsonEncode({
          'sites': [
            {
              'key': 's1',
              'name': '站一',
              'type': 1,
              'api': 'https://s1.example/api',
            },
            {
              'key': 's2',
              'name': '站二',
              'type': 1,
              'api': 'https://s2.example/api',
            },
          ],
        }),
        importedAt: DateTime(2026),
        siteCount: 2,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('s1');
    await pumpPhoneShell(tester, app);

    // 没有联级选择器：选源选站只在设置里做。
    expect(find.byType(SourceSiteAccordion), findsNothing);
    // 片库浏览还在：首页内容正常加载出海报。
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.text('影片1'), findsWidgets);
    // 搜索也在：搜索框与「搜索全部站」开关都在。
    expect(find.byType(TextField), findsWidgets);
    expect(find.text('搜索全部站'), findsOneWidget);
  });
}
