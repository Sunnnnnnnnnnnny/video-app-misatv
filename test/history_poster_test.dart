import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/user_data.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/pages/history_page.dart';
import 'package:juju/ui/widgets/poster_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in history-poster test: $url');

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-history-poster-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => supportDir.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    if (await supportDir.exists()) await supportDir.delete(recursive: true);
  });

  // 上游 #82（b0a7fcc）适配：fork 无 immersive 页与 library_page_test，
  // 只保留历史页共用 PosterImage 补图这一条，并断言播放请求头不进海报源。
  testWidgets('历史页共用片名补图，不把播放请求头发给海报站点', (tester) async {
    final tokens = <String, String>{};
    final source = SourceService(
      CmsSource(_FakeHttp()),
      JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
      PySpiderService(driveTokens: () => tokens),
      JarSpiderService(
        driveTokens: () => tokens,
        driveSeed: () => {},
        http: _FakeHttp(),
      ),
    );
    final app = AppState(
      store: await LocalStore.create(),
      http: _FakeHttp(),
      sourceService: source,
      searchService: SearchService(source),
      driveTokens: tokens,
    );
    const item = HistoryItem(
      key: 'movie',
      name: '测试影片',
      updatedAt: 1,
      pic: 'https://example.invalid/poster.jpg',
      headers: {'Referer': 'https://player.invalid/'},
    );
    app.history = [item];
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: const MaterialApp(home: Scaffold(body: HistoryPage())),
      ),
    );
    await tester.pump();
    final poster = tester.widget<PosterImage>(find.byType(PosterImage));
    expect(poster.name, item.name);
    expect(poster.sources.single.$1, item.pic);
    expect(poster.sources.single.$2, isEmpty);
    expect(poster.cacheWidth, 200);
    // PosterImage 补图 lookup 有 120ms 节流 timer，推进假时钟让它落完，
    // 否则 testWidgets 结束时报 pending timer。
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 1));
  });
}
