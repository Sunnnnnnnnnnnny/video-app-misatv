// 播放器生命周期（上游 2b5640d 旧音频退役选择性合并）：
// 切集取链未返回时旧控制器已 pause+静音+dispose、新控制器未创建，
// 取链返回后仍等 dispose gate；退出后迟到回调不创建控制器、不重播。
// 骨架按流光 test/hold_to_speed_rate_test.dart 适配（无成员/沉浸/material_ui）。
import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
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
import 'package:juju/ui/pages/player/chrome_visibility.dart';
import 'package:juju/ui/pages/player_page.dart';
import 'package:video_player/video_player.dart' show VideoPlayer;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

const _site = SourceBean(key: 'source', name: '测试源', type: 1, api: '');

const _detail = VodDetail(
  id: 'show',
  name: '测试剧',
  sourceKey: 'source',
  flags: ['A', 'B'],
  episodes: {
    'A': [Episode(name: '第1集', url: 'A1'), Episode(name: '第2集', url: 'A2')],
    'B': [Episode(name: '第1集', url: 'B1'), Episode(name: '第2集', url: 'B2')],
  },
);

class _LifecycleSource extends SourceService {
  _LifecycleSource(AppHttp http, this.onResolve)
    : super(
        CmsSource(http),
        JsSpiderService(driveTokens: () => const {}, localSeed: () => {}),
        PySpiderService(driveTokens: () => const {}),
        JarSpiderService(
          driveTokens: () => const {},
          driveSeed: () => {},
          http: http,
        ),
      );

  final Future<PlayResult> Function(String rawUrl) onResolve;
  final List<String> resolveRequests = [];

  @override
  Future<PlayResult> resolvePlay({
    required SourceBean site,
    required SiteConfig config,
    required String flag,
    required String rawUrl,
    bool jarReady = false,
  }) {
    resolveRequests.add(rawUrl);
    return onResolve(rawUrl);
  }
}

class _LifecycleVideoPlatform extends VideoPlayerPlatform {
  final List<StreamController<VideoEvent>> _events = [];
  final List<String?> openedUris = [];
  final List<String> callLog = [];
  final Set<int> playing = {};
  final Map<int, double> volumes = {};

  /// 平台层收到事件订阅取消（video_player 的 dispose 会取消订阅）。
  final List<int> subscriptionCancels = [];

  /// 平台层收到 dispose 调用的记录，用以下断言「旧内核只释放一次」。
  final List<int> disposeCalls = [];
  final Map<int, Completer<void>> disposeGates = {};
  final Map<int, Completer<void>> seekGates = {};
  Duration reportedPosition = Duration.zero;
  final Map<int, Duration> seekPositions = {};

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _events.length;
    // onCancel 必须立即完成：FakeAsync 下返回未完成 Future 会让 dispose 挂住。
    _events.add(
      StreamController<VideoEvent>(
        onCancel: () async {
          subscriptionCancels.add(id);
        },
      ),
    );
    openedUris.add(options.dataSource.uri);
    callLog.add('create:$id');
    return id;
  }

  bool hasListener(int id) => _events[id].hasListener;

  void finishOpen(int id) {
    _events[id].add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(minutes: 12),
        size: const Size(640, 360),
      ),
    );
  }

  void buffering(int id, bool active) {
    _events[id].add(
      VideoEvent(
        eventType: active
            ? VideoEventType.bufferingStart
            : VideoEventType.bufferingEnd,
      ),
    );
  }

  void emitError(int id) {
    _events[id].addError(
      PlatformException(code: 'VideoError', message: '模拟内核错误'),
    );
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId].stream;

  @override
  Future<void> dispose(int playerId) async {
    callLog.add('dispose:$playerId');
    disposeCalls.add(playerId);
    final gate = disposeGates[playerId];
    if (gate != null) await gate.future;
    if (!_events[playerId].isClosed) unawaited(_events[playerId].close());
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    callLog.add('looping:$playerId');
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    callLog.add('volume:$playerId');
    volumes[playerId] = volume;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    callLog.add('speed:$playerId');
  }

  @override
  Future<void> play(int playerId) async {
    callLog.add('play:$playerId');
    playing.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {
    callLog.add('pause:$playerId');
    playing.remove(playerId);
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    callLog.add('seek:$playerId');
    seekPositions[playerId] = position;
    final gate = seekGates[playerId];
    if (gate != null) await gate.future;
  }

  @override
  Future<Duration> getPosition(int playerId) async => reportedPosition;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();
}

Future<AppState> _app(_LifecycleSource source, AppHttp http) async {
  final app = AppState(
    store: await LocalStore.create(),
    http: http,
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: <String, String>{},
  );
  // 与 hold_to_speed_rate_test 同理：关掉 FFmpeg 内核，避免 fvp
  // 延迟回调在测试结束后碰原生库。
  app.playerSettings = app.playerSettings.copyWith(useFfmpeg: false);
  return app;
}

Widget _wrap(AppState app, Widget home) => AppScope(
  state: app,
  child: MaterialApp(theme: ThemeData.dark(useMaterial3: true), home: home),
);

PlayerPage _page({
  PlayResult? initialPlay,
  bool ephemeral = false,
  int startPositionMs = 0,
}) => PlayerPage(
  session: PlayerSession(
    detail: _detail,
    site: _site,
    flag: 'A',
    episodeIndex: 0,
    episodes: _detail.episodeList('A'),
    initialPlay: initialPlay,
    startPositionMs: startPositionMs,
    ephemeral: ephemeral,
  ),
);

Future<void> _pump(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void _expectNoPageException(WidgetTester tester) {
  expect(tester.takeException(), isNull);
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

  const switchPlatforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.android,
  });
  testWidgets('切集先释放旧控制器再创建新控制器', (tester) async {
    final http = AppHttp();
    final nextLink = Completer<PlayResult>();
    final source = _LifecycleSource(http, (_) => nextLink.future);
    final app = await _app(source, http);
    final platform = _LifecycleVideoPlatform();
    // 两端都使用可观察的假内核；Android 单独模拟原生 Surface 解绑回执
    // （上游 830f0b1：解绑完成前不得释放控制器）。
    final android = defaultTargetPlatform == TargetPlatform.android;
    final surface = Completer<void>();
    if (android) {
      const channel = MethodChannel('com.juju.player/sleep_inhibitor');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'awaitVideoSurfaceDisposal') {
          platform.callLog.add('detach');
          await surface.future;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final disposeGate = platform.disposeGates[0] = Completer<void>();
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _wrap(
        app,
        _page(
          initialPlay: const PlayResult(
            url: 'https://example.invalid/A1.mp4',
            flag: 'A',
          ),
        ),
      ),
    );
    await _pump(tester);
    expect(platform.openedUris, hasLength(1));
    platform.finishOpen(0);
    await _pump(tester);
    expect(source.resolveRequests, isEmpty);
    expect(platform.playing, {0});

    await tester.tap(
      android
          ? find.byIcon(Icons.skip_next_rounded).first
          : find.byTooltip('下一集').first,
    );
    await tester.pump(const Duration(milliseconds: 400));
    await _pump(tester);
    // 即使下一集的取链请求尚未返回，旧控制器也已暂停且静音。
    expect(platform.openedUris, hasLength(1));
    expect(source.resolveRequests, ['A2']);
    expect(platform.playing, isEmpty);
    expect(platform.volumes[0], 0);
    if (android) {
      // 旧视图已卸载、正在等原生解绑回执，控制器还没释放。
      expect(find.byType(VideoPlayer), findsNothing);
      expect(platform.callLog, contains('detach'));
      expect(platform.disposeCalls, isEmpty);
      surface.complete();
      await _pump(tester);
    }
    expect(platform.callLog, contains('dispose:0'));
    nextLink.complete(
      const PlayResult(url: 'https://example.invalid/A2.mp4', flag: 'A'),
    );
    await _pump(tester);
    // 旧 controller 还没释放完，新 controller 不能创建。
    expect(platform.openedUris, hasLength(1));

    disposeGate.complete();
    await _pump(tester);
    expect(platform.openedUris, hasLength(2));
    expect(
      platform.callLog.indexOf('dispose:0'),
      lessThan(platform.callLog.indexOf('create:1')),
    );

    platform.finishOpen(1);
    await _pump(tester);
    expect(platform.playing, {1});
    expect(platform.callLog.where((call) => call == 'play:0'), hasLength(1));
    _expectNoPageException(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: switchPlatforms);

  testWidgets('退出页面后迟到的取链回调不创建控制器也不抛错', (tester) async {
    final http = AppHttp();
    final pending = Completer<PlayResult>();
    final source = _LifecycleSource(http, (_) => pending.future);
    final app = await _app(source, http);
    final platform = _LifecycleVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_wrap(app, _page()));
    await _pump(tester);
    expect(source.resolveRequests, ['A1']);
    expect(platform.openedUris, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
    pending.complete(
      const PlayResult(url: 'https://example.invalid/late.mp4', flag: 'A'),
    );
    await _pump(tester);
    expect(platform.openedUris, isEmpty);
    _expectNoPageException(tester);
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('续播定位尚未返回时退出，迟到回调不得重新开始播放', (tester) async {
    final http = AppHttp();
    final source = _LifecycleSource(
      http,
      (_) async =>
          const PlayResult(url: 'https://example.invalid/A1.mp4', flag: 'A'),
    );
    final app = await _app(source, http);
    final platform = _LifecycleVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final seekGate = platform.seekGates[0] = Completer<void>();
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_wrap(app, _page(startPositionMs: 5000)));
    await _pump(tester);
    platform.finishOpen(0);
    await _pump(tester);
    expect(platform.callLog, contains('seek:0'));
    expect(platform.callLog, isNot(contains('play:0')));
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
    seekGate.complete();
    await _pump(tester);
    expect(platform.callLog, isNot(contains('play:0')));
    expect(platform.disposeCalls, [0]);
    _expectNoPageException(tester);
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 控制栏淡出和长时间播放、暂停后单击均保留语义节点', (tester) async {
    final http = AppHttp();
    final source = _LifecycleSource(
      http,
      (_) async =>
          const PlayResult(url: 'https://example.invalid/A1.mp4', flag: 'A'),
    );
    final app = await _app(source, http);
    final platform = _LifecycleVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.binding.setSurfaceSize(const Size(1280, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_wrap(app, _page()));
    await _pump(tester);
    platform.finishOpen(0);
    await _pump(tester);
    final pin = find.byTooltip('窗口置顶（仅本次播放）');
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: const Offset(500, 160));
    await pointer.moveTo(const Offset(501, 160));
    await tester.pump(const Duration(milliseconds: 300));
    final id = tester.getSemantics(pin).id;
    for (var i = 0; i < 3; i++) {
      await pointer.moveTo(const Offset(1300, 160));
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump(const Duration(milliseconds: 240));
      expect(
        tester
            .widget<PlayerChromeVisibility>(find.byType(PlayerChromeVisibility))
            .visible,
        isFalse,
      );
      await pointer.moveTo(const Offset(500, 160));
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester
            .widget<PlayerChromeVisibility>(find.byType(PlayerChromeVisibility))
            .visible,
        isTrue,
      );
      expect(tester.getSemantics(pin).id, id);
    }
    // #70（上游 a7b28a8）：用测试时钟跨过反馈中的六分钟。鼠标保持静止，
    // 避免 hover 唤出控制栏掩盖单击行为。间隔超过双击判定窗口及淡入淡出时间。
    final chrome = find.byType(PlayerChromeVisibility);
    bool visible() => tester.widget<PlayerChromeVisibility>(chrome).visible;
    const point = Offset(300, 160);
    await pointer.moveTo(point);
    for (final paused in [false, true]) {
      if (paused) {
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _pump(tester);
      }
      await tester.pump(const Duration(minutes: 6));
      await tester.pump(const Duration(milliseconds: 250));
      for (var i = 0; i < 4; i++) {
        final wasVisible = visible();
        await pointer.down(point);
        await pointer.up();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 250));
        expect(visible(), !wasVisible);
        if (visible()) expect(tester.getSemantics(pin).id, id);
        expect(platform.playing.contains(0), !paused);
        expect(platform.disposeCalls, isEmpty);
      }
    }
    await pointer.removePointer();
    _expectNoPageException(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 续播后持续缓冲：自动刷新一次，保留集和位置，失败不循环', (tester) async {
    final http = AppHttp();
    final source = _LifecycleSource(
      http,
      (raw) async => PlayResult(url: 'https://example.invalid/$raw.m3u8'),
    );
    final app = await _app(source, http);
    const resume = Duration(minutes: 7, seconds: 59);
    final platform = _LifecycleVideoPlatform()..reportedPosition = resume;
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.pumpWidget(
      _wrap(app, _page(startPositionMs: resume.inMilliseconds)),
    );
    await _pump(tester);
    platform.finishOpen(0);
    await _pump(tester);
    platform.buffering(0, true);
    await _pump(tester);
    await tester.pump(const Duration(seconds: 9));
    expect(source.resolveRequests, ['A1']);
    await tester.pump(const Duration(seconds: 2));
    await _pump(tester);
    expect(source.resolveRequests, ['A1', 'A1']);
    expect(platform.disposeCalls, [0]);
    platform.finishOpen(1);
    await _pump(tester);
    expect(platform.seekPositions[1], resume);
    platform.buffering(1, true);
    await _pump(tester);
    await tester.pump(const Duration(seconds: 11));
    await _pump(tester);
    expect(find.textContaining('重新连接后仍未收到播放数据'), findsOneWidget);
    expect(platform.disposeCalls, [0, 1]);
    await tester.pump(const Duration(seconds: 20));
    expect(source.resolveRequests, ['A1', 'A1']);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 缓冲重连尊重预缓冲设置并沿用原清晰度的新地址', (tester) async {
    final http = AppHttp();
    final source = _LifecycleSource(
      http,
      (_) async => const PlayResult(
        url: 'https://example.invalid/default.mp4',
        qualityLabel: '1080P',
        alternatives: [
          PlayResult(
            url: 'https://example.invalid/new.mp4',
            qualityLabel: '720P',
          ),
        ],
      ),
    );
    final app = await _app(source, http);
    app.playerSettings = app.playerSettings.copyWith(
      bufferMinSec: 15,
      bufferMaxSec: 30,
      bufferTuned: true,
    );
    final platform = _LifecycleVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.pumpWidget(
      _wrap(
        app,
        _page(
          initialPlay: const PlayResult(
            url: 'https://example.invalid/old.mp4',
            qualityLabel: '720P',
          ),
        ),
      ),
    );
    await _pump(tester);
    platform.finishOpen(0);
    await _pump(tester);
    platform.buffering(0, true);
    await _pump(tester);
    await tester.pump(const Duration(seconds: 16));
    expect(source.resolveRequests, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await _pump(tester);
    expect(source.resolveRequests, ['A1']);
    expect(platform.openedUris.last, contains('new.mp4'));
    platform.finishOpen(1);
    await _pump(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 短缓冲、进度前进、暂停和退出都取消旧的缓冲重试', (tester) async {
    final http = AppHttp();
    final source = _LifecycleSource(
      http,
      (raw) async => PlayResult(url: 'https://example.invalid/$raw.m3u8'),
    );
    final app = await _app(source, http);
    final platform = _LifecycleVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await tester.pumpWidget(_wrap(app, _page()));
    await _pump(tester);
    platform.finishOpen(0);
    await _pump(tester);
    platform.buffering(0, true);
    await _pump(tester);
    await tester.pump(const Duration(seconds: 6));
    platform.reportedPosition = const Duration(seconds: 2);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 6));
    platform.buffering(0, false);
    await _pump(tester);
    await tester.pump(const Duration(seconds: 6));
    platform.buffering(0, true);
    await _pump(tester);
    final controller = tester
        .widget<VideoPlayer>(find.byType(VideoPlayer))
        .controller;
    await controller.pause();
    await tester.pump(const Duration(seconds: 15));
    expect(source.resolveRequests, ['A1']);
    expect(platform.disposeCalls, isEmpty);
    await controller.play();
    await _pump(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 15));
    expect(source.resolveRequests, ['A1']);
    expect(platform.disposeCalls, [0]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
