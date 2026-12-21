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
import 'package:juju/ui/shell/app_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 记录所有首页请求地址的 HTTP：好站返回有内容的 CMS 首页，坏站抛错。
class _CountingHttp extends AppHttp {
  final requestedUrls = <String>[];

  static const _goodBody =
      '{"list":[{"vod_id":"1","vod_name":"影片1","vod_pic":"","vod_remark":"","vod_year":"","vod_area":"","vod_actor":"","vod_director":"","vod_content":""}],"class":[]}';

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    requestedUrls.add(url);
    if (url.contains('good1.example')) {
      return HttpResponseText(url, _goodBody, 200);
    }
    throw Exception('no network in library test: $url');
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

Future<AppState> _newApp(_CountingHttp http) async {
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

/// 任务 15（用户 2026-12-06 15:59）：片库只展示健康源——片库选站和自动
/// 跳转只考虑健康的站，异常和冷却中的站不进片库。
///
/// v3.0.7：片库健康口径与自动跳转已删（审计只在设置里进行）。片库只管把
/// 当前站点的首页拉出来：健康站正常加载；不健康站也不拦，照样拉首页，
/// 没内容或加载失败就显示已有的空态/错误提示，不跳转。
/// 这里只留「健康的当前站正常加载」这一条用例。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-library-');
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

  testWidgets('健康的当前站正常加载', (tester) async {
    final http = _CountingHttp();
    final app = await _newApp(http);
    await app.acceptEula();
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: jsonEncode({
          'sites': [
            {
              'key': 'good1',
              'name': '好站一',
              'type': 1,
              'api': 'https://good1.example/api',
            },
          ],
        }),
        importedAt: DateTime(2026),
        siteCount: 1,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('good1');

    await pumpPhoneShell(tester, app);

    expect(app.activeSite?.key, 'good1');
    expect(
      http.requestedUrls.any((u) => u.contains('good1.example')),
      isTrue,
      reason: '当前站应正常拉首页',
    );
    expect(find.text('影片1'), findsOneWidget);
    // 同上：排空挂起的定时器，避免 dispose 时偶发 pending Timer 报错。
    await tester.pump(const Duration(minutes: 2));
    await tester.pump();
  });
}
