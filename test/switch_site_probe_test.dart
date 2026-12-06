import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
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
import 'package:juju/ui/pages/settings_page.dart';
import 'package:juju/ui/widgets/source_site_accordion.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 记录所有首页请求地址的 HTTP：好站返回有内容的 CMS 首页，其它地址抛错。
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
    if (url.contains('good.example')) {
      return HttpResponseText(url, _goodBody, 200);
    }
    throw Exception('no network in probe test: $url');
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

/// 任务 16（用户 2026-12-06 16:01）：切换站点自动触发一次审计。
///
/// - 触发点放在用户主动切换站点的入口（搜索页站点选择器的选站、设置页
///   站点分组的选站），不要放在 setActiveSite 内部——自动跳转、首次加载、
///   恢复选中这些程序切换不要重复触发（自动跳转本身就是探测，会死循环 /
///   重复请求）。
/// - 只探新选中的那一个站，异步不阻塞切换；探完更新健康状态。如果探出来
///   不健康，按任务 15 的片库只展示健康规则处理（片库自动跳到下一个健康
///   的站，并给一句明确提示，不要悄悄跳）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-probe-');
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

  const sitesJson = {
    'sites': [
      {'key': 'a', 'name': '甲站', 'type': 1, 'api': 'https://a.example/api'},
      {'key': 'b', 'name': '乙站', 'type': 1, 'api': 'https://b.example/api'},
      {
        'key': 'good',
        'name': '好站',
        'type': 1,
        'api': 'https://good.example/api',
      },
    ],
  };

  Future<(AppState, _CountingHttp)> appWithSites() async {
    final http = _CountingHttp();
    final app = await _newApp(http);
    await app.acceptEula();
    app.profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: jsonEncode(sitesJson),
        importedAt: DateTime(2026),
        siteCount: 3,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('a');
    return (app, http);
  }

  Future<void> pumpAccordion(WidgetTester tester, AppState app) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: const Scaffold(body: SourceSiteAccordion()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpSiteSection(WidgetTester tester, AppState app) async {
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
                    // 让被泵的子树订阅 AppState，notifyListeners 后界面
                    // 跟着重建（真实设置页同理）。
                    AppScope.of(context);
                    return siteSection(context, app);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('站点'));
    await tester.pumpAndSettle();
  }

  testWidgets('搜索页切站后新站点被探一次；不健康时跳走并明确提示', (tester) async {
    final (app, http) = await appWithSites();
    await pumpAccordion(tester, app);

    // 点选择器头展开，再点乙站（没探过，按健康算，列在里面）。
    await tester.tap(
      find.ancestor(of: find.text('源A · 甲站'), matching: find.byType(InkWell)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('乙站'));
    await tester.pumpAndSettle();

    // 乙站只被探了一次（单站审计），随后自动跳到下一个健康站（好站）。
    expect(http.requestedUrls.where((u) => u.contains('b.example')).length, 1);
    expect(app.activeSite?.key, 'good');
    expect(find.textContaining('已切换到「好站」'), findsOneWidget);
  });

  testWidgets('程序切换（setActiveSite）不重复触发探测', (tester) async {
    final (app, http) = await appWithSites();
    await pumpAccordion(tester, app);

    await app.setActiveSite('b');
    await tester.pumpAndSettle();

    expect(http.requestedUrls.where((u) => u.contains('b.example')), isEmpty);
  });

  testWidgets('设置页站点分组切站后同样探一次、不健康时跳走', (tester) async {
    final (app, http) = await appWithSites();
    await pumpSiteSection(tester, app);

    await tester.tap(find.text('乙站'));
    // 设置页行点按先弹「已切换到 乙站」，跳走的提示是第二条 snackbar，
    // 排在第一条后面。第一条的 4 秒定时器在 build 里才创建（要等入场
    // 动画跑完、controller completed 后 build 才建定时器），而 build
    // 只在 pump 帧时发生：一次推 5 秒并不会让定时器在 4 秒处准时响，
    // 它是在 5 秒末那一帧的 build 里才新建、要到 9 秒才响；一次推太
    // 多又会越过第二条的 4 秒定时器把它也推没了。所以：先轮询 pump
    // 直到第一条真的出现，再每次推 1 秒并检查一次，直到第二条出现
    // 就停（第二条出现后停 4 秒才消失，1 秒一步不会错过）。
    for (var i = 0; i < 20; i++) {
      await tester.pump();
      if (find.text('已切换到 乙站').evaluate().isNotEmpty) break;
    }
    expect(find.text('已切换到 乙站'), findsOneWidget);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
      if (find.textContaining('已切换到「好站」').evaluate().isNotEmpty) {
        break;
      }
    }

    expect(http.requestedUrls.where((u) => u.contains('b.example')).length, 1);
    expect(app.activeSite?.key, 'good');
    expect(find.textContaining('已切换到「好站」'), findsOneWidget);
  });
}
