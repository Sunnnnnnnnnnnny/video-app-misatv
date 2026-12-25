// 媒体库条目 → 播放器按条目取源（上游 2b5640d ② c_server 用例适配，
// 放 test/media_library/ 不照搬 misa_05_02 目录名）：列表只带无凭据
// 条目地址，点开后播放器请求 PlaybackInfo，打开的 URL 带真实
// MediaSourceId/PlaySessionId。v3.5.3 起 media 会话是持久会话
// （detail.id=itemId、非 ephemeral，上游 b508665 续播组）：播放写
// media:<server>|<itemId> 历史，只存条目路径、不落令牌/会话。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as net;
import 'package:http/testing.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/media_server.dart';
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
import 'package:juju/ui/pages/media_library_page.dart';
import 'package:juju/ui/pages/player_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _VideoPlatform extends VideoPlayerPlatform {
  final List<StreamController<VideoEvent>> _events = [];
  final List<String?> opened = [];
  final seeks = <Duration>[];
  Duration position = Duration.zero;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _events.length;
    _events.add(StreamController<VideoEvent>());
    opened.add(options.dataSource.uri);
    return id;
  }

  void initialized() => _events.last.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(minutes: 90),
      size: const Size(640, 360),
    ),
  );

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId].stream;

  @override
  Future<void> dispose(int playerId) async {
    if (!_events[playerId].isClosed) unawaited(_events[playerId].close());
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seeks.add(position);
    this.position = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => position;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}

Future<AppState> _app({
  int? viewsError,
  MediaServerKind kind = MediaServerKind.jellyfin,
}) async {
  final http = AppHttp(
    client: MockClient((request) async {
      switch (request.url.path) {
        case '/Users/user/Views':
          if (viewsError != null) return net.Response('{}', viewsError);
          return net.Response(
            '{"Items":[{"Id":"collection","Name":"Movies"}]}',
            200,
          );
        case '/Users/user/Items':
          return net.Response(
            '{"Items":[{"Id":"item-42","Name":"Demo movie","Type":"Movie"}]}',
            200,
          );
        case '/Items/item-42/PlaybackInfo':
          return net.Response(
            '{"MediaSources":[{"Id":"source-23","Container":"mp4","SupportsDirectPlay":true}],"PlaySessionId":"session-65"}',
            200,
          );
        default:
          return net.Response('{}', 404);
      }
    }),
  );
  final source = SourceService(
    CmsSource(http),
    JsSpiderService(driveTokens: () => const {}, localSeed: () => {}),
    PySpiderService(driveTokens: () => const {}),
    JarSpiderService(
      driveTokens: () => const {},
      driveSeed: () => {},
      http: http,
    ),
  );
  final app = AppState(
    store: await LocalStore.create(),
    http: http,
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: <String, String>{},
  );
  app.playerSettings = app.playerSettings.copyWith(useFfmpeg: false);
  await app.saveMediaServer(
    MediaServer(
      id: 'srv1',
      kind: kind,
      name: '家里',
      baseUrl: 'http://127.0.0.1:8096',
      apiKey: 'dummy-token',
      userId: 'user',
    ),
  );
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const windowChannel = MethodChannel('window_manager');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async {
          switch (call.method) {
            case 'isMaximized':
            case 'isFullScreen':
            case 'isPreventClose':
              return false;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
  });

  testWidgets('媒体库实际条目 → 播放器按条目取源', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    final app = await _app();
    final platform = _VideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: const MaterialApp(home: MediaLibraryPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(platform.opened, isEmpty);
    await tester.tap(find.text('Demo movie'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(PlayerPage), findsOneWidget);
    final uri = Uri.parse(platform.opened.single!);
    expect(uri.path, '/Videos/item-42/stream.mp4');
    expect(uri.queryParameters['MediaSourceId'], 'source-23');
    expect(uri.queryParameters['PlaySessionId'], 'session-65');
    expect(uri.toString(), isNot(contains('dummy-token')));
    platform.initialized();
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    // 持久会话写历史：key=media:<server>|<itemId>，只存条目路径，
    // 不落令牌/PlaySessionId，headers 清空。
    final saved = app.historyFor('media:srv1', 'item-42')!;
    expect(saved.rawUrl, 'http://127.0.0.1:8096/Videos/item-42/stream');
    expect(saved.headers, isEmpty);
    expect(saved.toJson().toString(), isNot(contains('session-65')));
    expect(saved.toJson().toString(), isNot(contains('dummy-token')));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('普通历史仅凭 Emby 条目编号续播，保留原剧集序号', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final app = await _app(kind: MediaServerKind.emby);
    const item = HistoryItem(
      key: 'media:srv1|item-42',
      name: '测试影片',
      updatedAt: 123,
      sourceKey: 'media:srv1',
      vodId: 'item-42',
      episodeName: 'S01 E08',
      episodeIndex: 7,
      headers: {'Authorization': 'expired'},
      positionMs: 93000,
      durationMs: 240000,
    );
    app.history = [item];
    final platform = _VideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: const MaterialApp(home: Scaffold(body: HistoryPage())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('测试影片').first);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(PlayerPage), findsOneWidget);
    final session = tester.widget<PlayerPage>(find.byType(PlayerPage)).session;
    expect(
      session.episodes.single.url,
      'http://127.0.0.1:8096/Videos/item-42/stream',
    );
    expect(session.initialPlay?.headers, isEmpty);
    expect(session.loadFullDetail, isNull);
    expect(session.ephemeral, isFalse);
    expect(platform.opened.single, contains('/Videos/item-42/stream.mp4'));
    expect(platform.opened.single, contains('PlaySessionId=session-65'));
    platform.initialized();
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(platform.seeks, contains(const Duration(seconds: 93)));
    final saved = app.historyFor(item.sourceKey, item.vodId)!;
    expect(saved.episodeIndex, item.episodeIndex);
    expect(saved.episodeName, item.episodeName);
    expect(saved.positionMs, 93000);
    expect(saved.rawUrl, session.episodes.single.url);
    expect(saved.headers, isEmpty);
    expect(saved.toJson().toString(), isNot(contains('session-65')));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 26));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('原服务器已删除或条目标识无效时，不复用历史直链或改用其他服务器', (tester) async {
    final app = await _app();
    const item = HistoryItem(
      key: 'media:removed|item-42',
      name: '原服务器已移除',
      updatedAt: 100,
      sourceKey: 'media:removed',
      vodId: 'item-42',
      url: 'https://old.invalid/Videos/item-42/stream',
    );
    const invalid = HistoryItem(
      key: 'media:srv1|bad/id',
      name: '条目无效',
      updatedAt: 101,
      sourceKey: 'media:srv1',
      vodId: 'bad/id',
    );
    app.history = [item, invalid];
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: const MaterialApp(home: Scaffold(body: HistoryPage())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    for (final entry in [item, invalid]) {
      await tester.tap(find.text(entry.name).first);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(
        find.textContaining(entry == item ? '原媒体服务器已移除' : '媒体条目标识无效'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('读取媒体库 401 可以直接重新登录或修正 API Key，取消不清除原设置', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 720);
    addTearDown(tester.view.reset);
    final app = await _app(viewsError: 401);
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: const MaterialApp(home: MediaLibraryPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('HTTP 401'), findsOneWidget);
    expect(find.textContaining('网盘'), findsNothing);
    await tester.tap(find.text('重新登录'));
    await tester.pumpAndSettle();
    expect(find.text('登录并保存'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑 API Key'));
    await tester.pumpAndSettle();
    expect(find.text('用户 ID（可选）'), findsOneWidget);
    await tester.ensureVisible(find.text('测试连接'));
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.textContaining('连接失败：Jellyfin 认证失败（HTTP 401）'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(app.mediaServers.servers.single.apiKey, 'dummy-token');
  });

  testWidgets('添加媒体服务器展示账号登录，拒绝明文远端地址并清除密码', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    final app = await _app();
    await app.removeMediaServer('srv1');
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: const MaterialApp(home: MediaLibraryPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加服务器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号登录'));
    await tester.pumpAndSettle();
    Finder input(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );
    await tester.enterText(input('服务器地址'), 'http://example.invalid');
    await tester.enterText(input('用户名'), 'user');
    await tester.enterText(input('密码'), 'temporary');
    expect(tester.widget<TextField>(input('密码')).obscureText, isTrue);
    await tester.tap(find.text('登录并保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('账号登录需要 HTTPS'), findsOneWidget);
    expect(tester.widget<TextField>(input('密码')).controller!.text, isEmpty);
    expect(app.mediaServers.servers, isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });
}
