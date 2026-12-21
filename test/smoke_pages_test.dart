// B1 安全网补强（v3.4.1）：关键裸奔界面的 smoke widget test。
//
// 审计（refactor-audit-2026-12-21-part-tests-bigfiles）点名：detail_page
// 整页仅被顺带 import、video_downloads_page（1,141 行）零触达、
// favorites/downloads/history 页无直接用例。本文件只泵整页验「能装配、
// 空态/错误态/选集面渲染出来、无异常」，不测业务逻辑（那已有单测网）。
// 生产代码 0 行改动；若这里暴露真 bug，按 B1 铁律记录上报、不顺手大修。
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/user_data.dart';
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
import 'package:juju/ui/pages/downloads_page.dart';
import 'package:juju/ui/pages/favorites_page.dart';
import 'package:juju/ui/pages/history_page.dart';
import 'package:juju/ui/pages/home_page.dart';
import 'package:juju/ui/pages/search_page.dart';
import 'package:juju/ui/pages/video_downloads_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假 HTTP：CMS 详情请求返回一份两集详情，其余一律抛错
/// （豆瓣补图/海报等旁路失败不应拖垮详情页，正好一并验）。
class _FakeHttp extends AppHttp {
  static final _detailBody = jsonEncode({
    'list': [
      {
        'vod_id': '42',
        'vod_name': '冒烟测试剧',
        'vod_pic': '',
        'vod_remarks': '更新至第2集',
        'vod_year': '2026',
        'vod_area': '中国大陆',
        'vod_actor': '演员甲',
        'vod_director': '导演乙',
        'vod_content': '一部用来冒烟的剧。',
        'vod_play_from': '线路一',
        'vod_play_url':
            '第01集\$https://cdn.example/1.m3u8#第02集\$https://cdn.example/2.m3u8',
      },
    ],
  });

  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    if (url.contains('s1.example') && url.contains('ids=')) {
      return HttpResponseText(url, _detailBody, 200);
    }
    throw Exception('no network in smoke test: $url');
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

Future<AppState> _newApp() async {
  final http = _FakeHttp();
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-smoke-pages-');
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

  Future<void> pumpPage(
    WidgetTester tester,
    AppState app,
    Widget page, {
    Size size = const Size(390, 844),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('detail_page：CMS 详情加载后选集面渲染（线路+两集）', (tester) async {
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
          ],
        }),
        importedAt: DateTime(2026),
        siteCount: 1,
      ),
    ];
    await app.activateProfile('p1');
    await app.setActiveSite('s1');

    await pumpPage(
      tester,
      app,
      const DetailPage(
        item: VodItem(id: '42', name: '冒烟测试剧', sourceKey: 's1'),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('冒烟测试剧'), findsWidgets);
    expect(find.textContaining('第01集'), findsWidgets);
    expect(find.textContaining('第02集'), findsWidgets);
    // 豆瓣补图/海报旁路留有延迟 Timer：先卸载页面再推进时钟排空，
    // 否则 test framework 报 pending timer（旁路失败不拖垮详情页
    // 已由上面断言覆盖）。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('detail_page：无可用站点时错误态+重试按钮', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPage(
      tester,
      app,
      const DetailPage(
        item: VodItem(id: '42', name: '冒烟测试剧'),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('找不到对应站点'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('detail_page：平板宽屏（834×1112）不溢出', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPage(
      tester,
      app,
      const DetailPage(
        item: VodItem(id: '42', name: '冒烟测试剧'),
      ),
      size: const Size(834, 1112),
    );
    expect(tester.takeException(), isNull);
  });

  // B4 build 瘦身守卫：search/home 两页此前无直接 smoke，
  // 外提后补整页装配用例（无配置态 + 最近搜索 chips）。
  testWidgets('search_page：无配置时搜索框+最近搜索渲染', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    app.searchHistory = ['冒烟片名'];
    await pumpPage(tester, app, const Scaffold(body: SearchPage()));
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('最近搜索'), findsOneWidget);
    expect(find.text('冒烟片名'), findsOneWidget);
  });

  testWidgets('home_page：无配置空态', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPage(tester, app, const HomePage());
    expect(tester.takeException(), isNull);
    expect(find.text('暂无内容'), findsOneWidget);
  });

  testWidgets('favorites_page：空收藏空态', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPage(tester, app, const FavoritesPage());
    expect(tester.takeException(), isNull);
    expect(find.text('还没有收藏'), findsOneWidget);
  });

  testWidgets('history_page：空历史空态', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPage(tester, app, const HistoryPage());
    expect(tester.takeException(), isNull);
    expect(find.text('还没有观看记录'), findsOneWidget);
  });

  testWidgets('history_page：有记录时卡片水波纹有透明 Material 承载（B4）', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    app.history = [
      HistoryItem(
        key: 'k1',
        name: '冒烟历史剧',
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        sourceName: '测试源',
        episodeName: '第01集',
        positionMs: 60000,
        durationMs: 120000,
      ),
    ];
    // 有记录时页面含搜索 TextField，需 Scaffold 提供 Material 祖先
    // （真实 shell 里同样有）。
    await pumpPage(tester, app, const Scaffold(body: HistoryPage()));
    expect(tester.takeException(), isNull);
    expect(find.text('冒烟历史剧'), findsOneWidget);
    // B4：带底色卡片 Container 与 InkWell 之间须有透明 Material，
    // 否则水波纹画在更外层被卡片底色盖住（B1 同款问题）。
    expect(
      find.ancestor(
        of: find.byType(InkWell),
        matching: find.byWidgetPredicate(
          (w) => w is Material && w.type == MaterialType.transparency,
        ),
      ),
      findsWidgets,
    );
    // 海报补图旁路留有延迟 Timer：卸载页面推进时钟排空（同详情页用例）。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('downloads_page：无任务空态', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPage(tester, app, const DownloadsPage());
    expect(tester.takeException(), isNull);
    expect(find.textContaining('还没有下载任务'), findsOneWidget);
  });

  testWidgets('video_downloads_page：无记录空态（审计点名零触达页）', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPage(tester, app, const VideoDownloadsPage());
    expect(tester.takeException(), isNull);
    expect(find.text('还没有下载记录'), findsOneWidget);
  });
}
