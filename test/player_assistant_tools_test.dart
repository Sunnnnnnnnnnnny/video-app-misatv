// 播放小工具 B1（上游 1f69c60 选择性合并）：按剧倍速 + 视频书签 + 桌面截图。
// 纯存储/PNG 用例裁剪自上游 test/player_03a_03b_interaction_test.dart
// （L879–947）与 test/player_03c_03b_tools_test.dart（L483–584），
// 包名换 juju、删成员隔离断言；widget 主流程按流光脚手架
// （test/hold_to_speed_rate_test.dart）适配：倍速选档只临时、记住本剧
// 落盘、重开恢复；书签添加/跳转。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/core/theme/app_theme.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/player/frame_capture.dart';
import 'package:juju/services/player/player_assistant_prefs.dart';
import 'package:juju/services/player/png_encoder.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/pages/player_page.dart';
import 'package:juju/ui/pages/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

({int width, int height, Uint8List rgba}) _decodePng(Uint8List png) {
  expect(png.sublist(0, 8), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  var offset = 8;
  int? width;
  int? height;
  final idat = BytesBuilder();
  while (offset < png.length) {
    final len = ByteData.sublistView(png, offset, offset + 4).getUint32(0);
    final type = ascii.decode(png.sublist(offset + 4, offset + 8));
    final data = png.sublist(offset + 8, offset + 8 + len);
    if (type == 'IHDR') {
      final bd = ByteData.sublistView(data);
      width = bd.getUint32(0);
      height = bd.getUint32(4);
      expect(data[8], 8, reason: 'bit depth 8');
      expect(data[9], 6, reason: 'RGBA');
    } else if (type == 'IDAT') {
      idat.add(data);
    }
    offset += 12 + len;
  }
  expect(width, isNotNull);
  expect(height, isNotNull);
  final w = width!;
  final h = height!;
  final raw = Uint8List.fromList(ZLibDecoder().convert(idat.takeBytes()));
  final stride = w * 4;
  final rgba = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    final rowStart = y * (stride + 1);
    expect(raw[rowStart], 0, reason: 'filter None');
    rgba.setRange(
      y * stride,
      y * stride + stride,
      Uint8List.sublistView(raw, rowStart + 1, rowStart + 1 + stride),
    );
  }
  return (width: w, height: h, rgba: rgba);
}

const _site = SourceBean(key: 'site', name: '测试源', type: 1, api: '');

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in assistant-tools test: $url');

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

class _Platform extends VideoPlayerPlatform {
  final List<StreamController<VideoEvent>> _events = [];
  final List<double> speeds = <double>[];
  final List<Duration> seeks = <Duration>[];
  double positionSeconds = 30;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _events.length;
    _events.add(StreamController<VideoEvent>());
    return id;
  }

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
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    speeds.add(speed);
  }

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seeks.add(position);
    positionSeconds = position.inMilliseconds / 1000;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      Duration(milliseconds: (positionSeconds * 1000).round());

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();

  void initialized({Duration duration = const Duration(seconds: 240)}) =>
      _events.last.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: duration,
          size: const Size(640, 360),
        ),
      );
}

Future<AppState> _app() async {
  final tokens = <String, String>{};
  final http = _FakeHttp();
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
  // 与 hold_to_speed_rate_test 同理：关掉 FFmpeg 内核，避免 fvp
  // 延迟回调在测试结束后碰原生库。
  app.playerSettings = app.playerSettings.copyWith(useFfmpeg: false);
  return app;
}

Future<void> _openPlayer(WidgetTester tester, AppState app, String path) async {
  final episodes = [Episode(name: '第1集', url: path)];
  final detail = VodDetail(
    id: 'show',
    name: '小工具测试剧',
    flags: ['线路'],
    episodes: {'线路': episodes},
    sourceKey: 'site',
  );
  await tester.pumpWidget(
    AppScope(
      state: app,
      child: MaterialApp(
        home: PlayerPage(
          session: PlayerSession(
            detail: detail,
            site: _site,
            flag: '线路',
            episodeIndex: 0,
            episodes: episodes,
            initialPlay: PlayResult(url: path),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// 分步推进假时钟：面板入场动画靠逐帧 ticker，单次大 pump 只画一帧，
/// 动画还没开始走，面板会停在屏幕外。
Future<void> _pumpSteps(WidgetTester tester, int ms) async {
  for (var elapsed = 0; elapsed < ms; elapsed += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  // 控制栏会自动收起：先移动鼠标唤出（桌面默认行为），再点底栏按钮。
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(640, 300));
  await mouse.moveTo(const Offset(642, 302));
  await _pumpSteps(tester, 200);
  await mouse.removePointer();
  await tester.ensureVisible(finder);
  await _pumpSteps(tester, 300);
  await tester.tap(finder, warnIfMissed: false);
  await _pumpSteps(tester, 600);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory supportDir;
  late Directory tempRoot;
  String? overrideSupportPath;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempRoot = await Directory.systemTemp.createTemp('juju-b1-tools-');
    supportDir = Directory('${tempRoot.path}/support')
      ..createSync(recursive: true);
    overrideSupportPath = null;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          return overrideSupportPath ?? supportDir.path;
        });
    const windowChannel = MethodChannel('window_manager');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async {
          switch (call.method) {
            case 'isMaximized':
            case 'isFullScreen':
              return false;
          }
          return null;
        });
    debugFrameStoreOverride = null;
  });

  tearDown(() async {
    debugFrameStoreOverride = null;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    const windowChannel = MethodChannel('window_manager');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
    if (await tempRoot.exists()) {
      try {
        await tempRoot.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('按剧倍速 / 视频书签纯存储', () {
    test('按剧倍速：仅同作品键恢复、不同作品不共用、重置、无痕不写', () async {
      final store = await LocalStore.create();
      final speed = PerSeriesSpeedStore(store);
      final x = playbackWorkKey(
        subscriptionKey: 'p1',
        sourceKey: 'siteA',
        vodId: 'X',
      );
      final y = playbackWorkKey(
        subscriptionKey: 'p1',
        sourceKey: 'siteA',
        vodId: 'Y',
      );
      expect(await speed.remember(x, 1.5), isTrue);
      expect(speed.speedFor(x), 1.5);
      expect(speed.speedFor(y), isNull);
      expect(await speed.remember(y, 2.0, incognito: true), isFalse);
      expect(speed.speedFor(y), isNull);
      // 订阅维度不同也不共用。
      final otherSub = playbackWorkKey(
        subscriptionKey: 'p2',
        sourceKey: 'siteA',
        vodId: 'X',
      );
      expect(speed.speedFor(otherSub), isNull);
      expect(await speed.reset(x), isTrue);
      expect(speed.speedFor(x), isNull);
      // 重置写墓碑、文档 version 2（将来合并备份可直接接）。
      final raw = store.readString(LocalStore.kPerSeriesSpeed)!;
      final doc = jsonDecode(raw) as Map;
      expect(doc['version'], 2);
      expect((doc['deleted'] as Map).containsKey(x), isTrue);
      // 无痕重置不写。
      expect(await speed.remember(x, 1.25), isTrue);
      expect(await speed.reset(x, incognito: true), isFalse);
      expect(speed.speedFor(x), 1.25);
    });

    test('视频书签：按作品/集隔离、排序改名删除、无痕不写、跨版本回退可见', () async {
      final store = await LocalStore.create();
      final bookmarks = VideoBookmarkStore(store);
      VideoBookmark bm(String id, String ep, int pos, String label) =>
          VideoBookmark(
            id: id,
            workKey: 'p1|siteA|X',
            episodeKey: ep,
            episodeName: ep,
            positionMs: pos,
            durationMs: 2700000,
            label: label,
            createdAtMs: pos,
          );
      expect(await bookmarks.add(bm('b2', 'S01E01', 120000, '后')), isTrue);
      expect(await bookmarks.add(bm('b1', 'S01E01', 30000, '前')), isTrue);
      expect(await bookmarks.add(bm('b3', 'S01E02', 45000, '另一集')), isTrue);
      expect(await bookmarks.add(bm('b1', 'S01E01', 1, '重复id')), isFalse);
      final ep1 = bookmarks.forEpisode('p1|siteA|X', 'S01E01');
      expect(ep1.map((e) => e.id), ['b1', 'b2']);
      expect(await bookmarks.rename('b1', '改名', incognito: true), isFalse);
      expect(await bookmarks.rename('b1', '改名'), isTrue);
      expect(bookmarks.forEpisode('p1|siteA|X', 'S01E01').first.label, '改名');
      expect(await bookmarks.remove('b2'), isTrue);
      expect(bookmarks.forEpisode('p1|siteA|X', 'S01E01').map((e) => e.id), [
        'b1',
      ]);
      // 无痕添加不写。
      expect(
        await bookmarks.add(bm('bb', 'S01E01', 1000, 'B'), incognito: true),
        isFalse,
      );
      expect(bookmarks.loadAll().length, 2);
      // 其他作品不串。
      expect(bookmarks.forEpisode('p1|siteA|Y', 'S01E01'), isEmpty);
      // 跨剪辑版本：精确键无命中时回退同集其他版本（跳转前二次确认）。
      expect(
        await bookmarks.add(
          bm('b4', 'p1|siteA|X|S-E1|vstandard', 60000, '标准版'),
        ),
        isTrue,
      );
      final fallback = bookmarks.forEpisode(
        'p1|siteA|X',
        'p1|siteA|X|S-E1|vunknown',
      );
      expect(fallback.map((e) => e.id), ['b4']);
    });

    test('集键：版本未知恒 vunknown、季集归一', () {
      expect(normalizedEpisodeVersionId(null), 'unknown');
      expect(normalizedEpisodeVersionId('  '), 'unknown');
      final key = episodeStateKeyFor(
        workKey: 'p1|siteA|X',
        episodeName: '第1集',
        episodeIndex: 0,
        versionId: normalizedEpisodeVersionId(null),
      );
      expect(key, endsWith('|vunknown'));
      expect(key, contains('E1'));
    });
  });

  group('视频帧 PNG 编码与保存', () {
    test('RGBA→PNG 可解码、宽高方向颜色正确、IEND 完整', () async {
      final rgba = Uint8List.fromList([
        255, 0, 0, 255, // (0,0) 红
        0, 255, 0, 255, // (1,0) 绿
        0, 0, 255, 255, // (0,1) 蓝
        255, 255, 255, 128, // (1,1) 半透明白
      ]);
      final png = encodeRgbaPng(rgba, 2, 2);
      final decoded = _decodePng(png);
      expect(decoded.width, 2);
      expect(decoded.height, 2);
      expect(decoded.rgba, rgba.toList());
      // 通过 Flutter 引擎真实解码 PNG，证明可打开。
      final codec = await ui.instantiateImageCodec(png);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 2);
      expect(frame.image.height, 2);
      frame.image.dispose();
      codec.dispose();
    });

    test('captureFrameToPng：落盘唯一文件、保留方向、失败不写文件', () async {
      RawVideoFrame frame(int w, int h, int r) => RawVideoFrame(
        width: w,
        height: h,
        rgba: Uint8List.fromList([
          for (var i = 0; i < w * h; i++) ...[r, 10, 20, 255],
        ]),
      );
      final r1 = await captureFrameToPng(
        title: '片名 https://secret.example/video',
        snapshot: () async => frame(4, 2, 200),
      );
      expect(r1.ok, isTrue, reason: r1.message);
      expect(r1.width, 4);
      expect(r1.height, 2);
      final file1 = File(r1.path!);
      expect(await file1.exists(), isTrue);
      final name = file1.path.split(Platform.pathSeparator).last;
      expect(name, startsWith('MisaTV_'));
      expect(name, endsWith('.png'));
      expect(name, isNot(contains('http')));
      expect(name, isNot(contains('secret')));
      final png1 = await file1.readAsBytes();
      final decoded = _decodePng(png1);
      expect(decoded.width, 4);
      expect(decoded.height, 2);
      expect(decoded.rgba.sublist(0, 4), [200, 10, 20, 255]);

      // 同名再保存不覆盖：生成不同路径。
      final r2 = await captureFrameToPng(
        title: '片名 https://secret.example/video',
        snapshot: () async => frame(4, 2, 201),
      );
      expect(r2.ok, isTrue);
      expect(r2.path, isNot(r1.path));
      expect(await file1.readAsBytes(), png1, reason: '旧文件不被覆盖');

      final noFrame = await captureFrameToPng(
        title: 't',
        snapshot: () async => null,
      );
      expect(noFrame.ok, isFalse);
      expect(noFrame.errorCode, 'noFrame');
      expect(noFrame.path, isNull);

      final timeout = await captureFrameToPng(
        title: 't',
        snapshot: () => Completer<RawVideoFrame?>().future,
        timeout: const Duration(milliseconds: 40),
      );
      expect(timeout.ok, isFalse);
      expect(timeout.errorCode, 'timeout');

      final bad = await captureFrameToPng(
        title: 't',
        snapshot: () async =>
            RawVideoFrame(rgba: Uint8List(3), width: 2, height: 2),
      );
      expect(bad.ok, isFalse);
      expect(bad.errorCode, 'badData');

      final beforeCount = Directory('${supportDir.path}/screenshots')
          .listSync()
          .whereType<File>()
          .length;
      expect(beforeCount, 2, reason: '失败路径不写出文件');

      // 写入目录不可用（支持目录被文件占用）→ 明确失败。
      final blocker = File('${tempRoot.path}/blocked');
      await blocker.writeAsString('x');
      overrideSupportPath = blocker.path;
      final fail = await captureFrameToPng(
        title: 't',
        snapshot: () async => frame(2, 2, 100),
      );
      expect(fail.ok, isFalse);
      expect(fail.errorCode, 'writeFailed');
      overrideSupportPath = null;
    });
  });

  testWidgets('按剧倍速：选档只临时不写全局，记住本剧后重开恢复', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 587);
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('juju-b1-speed-');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final file = File('${dir.path}/video.mp4')..writeAsBytesSync([0, 1, 2]);
    final app = await _app();
    final platform = _Platform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final workKey = playbackWorkKey(
      subscriptionKey: '',
      sourceKey: 'site',
      vodId: 'show',
    );

    await _openPlayer(tester, app, Uri.file(file.path).toString());
    platform.initialized();
    await _pumpSteps(tester, 600);

    // 打开倍速面板：未记住，选 1.5 只改本次。
    await _tapVisible(tester, find.byIcon(Icons.speed_rounded));
    expect(find.byKey(const Key('speed-summary')), findsOneWidget);
    expect(find.textContaining('本剧未记住'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('speed-1.5')));
    await _pumpSteps(tester, 600);
    expect(platform.speeds.last, 1.5);
    expect(app.playerSettings.speed, 1.0, reason: '选档不写全局');
    expect(PerSeriesSpeedStore(app.store).speedFor(workKey), isNull);

    // 再次打开面板点「记住本剧」落盘。
    await _tapVisible(tester, find.byIcon(Icons.speed_rounded));
    expect(find.textContaining('本次临时 1.50x'), findsOneWidget);
    await tester.tap(find.byKey(const Key('speed-remember-series')));
    await _pumpSteps(tester, 600);
    expect(PerSeriesSpeedStore(app.store).speedFor(workKey), 1.5);
    expect(app.playerSettings.speed, 1.0, reason: '记住本剧也不改全局默认');

    // 关闭重开同一部剧：按记忆 1.5 起播，面板显示本剧记忆。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await _openPlayer(tester, app, Uri.file(file.path).toString());
    platform.initialized();
    await _pumpSteps(tester, 600);
    expect(platform.speeds.last, 1.5, reason: '重开按本剧记忆起播');
    await _tapVisible(tester, find.byIcon(Icons.speed_rounded));
    expect(find.textContaining('本剧记忆 1.50x'), findsOneWidget);

    // 重置本剧后记忆清除。
    await tester.tap(find.byKey(const Key('speed-reset-series')));
    await _pumpSteps(tester, 600);
    expect(PerSeriesSpeedStore(app.store).speedFor(workKey), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('视频书签：播放设置添加当前时间并跳转', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 587);
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('juju-b1-bm-');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final file = File('${dir.path}/video.mp4')..writeAsBytesSync([0, 1, 2]);
    final app = await _app();
    final platform = _Platform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);

    await _openPlayer(tester, app, Uri.file(file.path).toString());
    platform.initialized();
    // 等位置轮询把 _position 更新到假平台的 30s。
    await tester.pump(const Duration(seconds: 1));

    await _tapVisible(tester, find.byIcon(Icons.tune_rounded));
    expect(find.text('视频书签'), findsOneWidget);
    await _tapVisible(tester, find.text('视频书签'));
    expect(find.text('当前集还没有书签。'), findsOneWidget);

    await tester.tap(find.byKey(const Key('bookmark-add-current')));
    await _pumpSteps(tester, 600);
    await tester.enterText(
      find.byKey(const Key('bookmark-name-field')),
      '高光时刻',
    );
    await tester.tap(find.byKey(const Key('bookmark-name-confirm')));
    await _pumpSteps(tester, 600);
    expect(find.text('高光时刻'), findsOneWidget);

    final workKey = playbackWorkKey(
      subscriptionKey: '',
      sourceKey: 'site',
      vodId: 'show',
    );
    final epKey = episodeStateKeyFor(
      workKey: workKey,
      episodeName: '第1集',
      episodeIndex: 0,
      versionId: normalizedEpisodeVersionId(null),
    );
    final items = VideoBookmarkStore(app.store).forEpisode(workKey, epKey);
    expect(items.length, 1);
    expect(items.single.label, '高光时刻');
    expect(items.single.positionMs, 30000);

    // 跳转：seek 到书签位置且面板关闭。
    await tester.tap(find.byKey(ValueKey('bookmark-jump-${items.single.id}')));
    await _pumpSteps(tester, 600);
    expect(platform.seeks, contains(const Duration(seconds: 30)));
    expect(find.text('高光时刻'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('设置：默认播放速度下拉可改并落盘', (tester) async {
    // 同 hold_to_speed_rate_test：吞设置页既有 ListTile 背景断言。
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains(
        'ListTile background color or ink splashes may be invisible',
      )) {
        return;
      }
      previousOnError?.call(details);
    };
    addTearDown(() => FlutterError.onError = previousOnError);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    final app = await _app();
    final base = AppTheme.build(app.accentColor, Brightness.dark);
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          locale: const Locale('zh', 'CN'),
          theme: base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: AppTheme.fontFamily),
          ),
          home: const Scaffold(body: SettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放与外观'));
    await tester.pumpAndSettle();

    final scrollable = find.byType(Scrollable).first;
    final section = find.text('播放行为');
    await tester.scrollUntilVisible(section, 320, scrollable: scrollable);
    await tester.tap(section);
    await tester.pumpAndSettle();
    final entry = find.text('默认播放速度');
    await tester.scrollUntilVisible(entry, 320, scrollable: scrollable);
    expect(entry, findsOneWidget);
    final tile = find.ancestor(of: entry, matching: find.byType(ListTile));
    final dropdown = find.descendant(
      of: tile,
      matching: find.byType(DropdownButton<double>),
    );
    await Scrollable.ensureVisible(tester.element(dropdown), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.50x').last);
    await tester.pumpAndSettle();
    expect(app.playerSettings.speed, 1.5);
    expect(app.store.loadPlayerSettings().speed, 1.5);
  });
}
