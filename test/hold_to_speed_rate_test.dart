// 长按快进倍率可调（上游 1f69c60 A 组选择性合并）：
// 默认 1.5×、档位归一化/坏值回退、序列化往返；播放器长按按设置倍率
// 临时加速、松手/切后台恢复、关闭档与只升不降；普通设置入口可改并落盘。
// 裁剪自上游 test/misa_06_01/player_hold_rate_test.dart 与
// settings_hold_rate_entry_test.dart（去掉 tv_assist / 沉浸 / viewer 部分）。
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/core/theme/app_theme.dart';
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
import 'package:juju/ui/pages/player_page.dart';
import 'package:juju/ui/pages/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

const _site = SourceBean(key: 'site', name: '测试源', type: 1, api: '');

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in hold-rate test: $url');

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
  Future<void> seekTo(int playerId, Duration position) async {}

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
  // 与 player_no_auto_landscape_test 同理：关掉 FFmpeg 内核，避免 fvp
  // 延迟回调在测试结束后碰原生库。
  app.playerSettings = app.playerSettings.copyWith(useFfmpeg: false);
  return app;
}

Future<void> _openPlayer(WidgetTester tester, AppState app, String path) async {
  final episodes = [Episode(name: '第1集', url: path)];
  final detail = VodDetail(
    id: 'show',
    name: '长按测试剧',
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

  group('档位表 / 默认值 / 归一化 / 文案', () {
    test('默认 1.5×，档位表含关闭档 0', () {
      expect(const PlayerSettings().holdToSpeedRate, 1.5);
      expect(kDefaultHoldToSpeedRate, 1.5);
      expect(kHoldToSpeedRateChoices, [0, 1.25, 1.5, 1.75, 2, 2.5, 3]);
    });

    test('归一化只接受档位表内的值，坏值回退 1.5', () {
      for (final rate in kHoldToSpeedRateChoices) {
        expect(normalizeHoldToSpeedRate(rate), rate);
      }
      expect(normalizeHoldToSpeedRate(2.5004), 2.5, reason: '容差内吸附档位');
      expect(normalizeHoldToSpeedRate(99), 1.5);
      expect(normalizeHoldToSpeedRate(-1), 1.5);
      expect(normalizeHoldToSpeedRate('bad'), 1.5);
      expect(normalizeHoldToSpeedRate(null), 1.5);
      expect(normalizeHoldToSpeedRate(double.nan), 1.5);
      expect(normalizeHoldToSpeedRate(double.infinity), 1.5);
    });

    test('文案：关闭 / 去尾随 0 的倍率', () {
      expect(holdToSpeedRateLabel(0), '关闭');
      expect(holdToSpeedRateLabel(1.25), '1.25×');
      expect(holdToSpeedRateLabel(1.5), '1.5×');
      expect(holdToSpeedRateLabel(2), '2×');
      expect(holdToSpeedRateLabel(3), '3×');
    });

    test('序列化往返；旧配置缺字段与坏值都回退 1.5', () {
      final saved = const PlayerSettings().copyWith(holdToSpeedRate: 2.5);
      expect(PlayerSettings.fromJson(saved.toJson()).holdToSpeedRate, 2.5);
      expect(
        const PlayerSettings()
            .copyWith(holdToSpeedRate: 0)
            .toJson()['holdToSpeedRate'],
        0,
      );
      expect(PlayerSettings.fromJson(const {}).holdToSpeedRate, 1.5);
      expect(
        PlayerSettings.fromJson(const {'holdToSpeedRate': 'bad'})
            .holdToSpeedRate,
        1.5,
      );
      expect(
        PlayerSettings.fromJson(const {'holdToSpeedRate': 0}).holdToSpeedRate,
        0,
      );
      expect(
        PlayerSettings.fromJson(const {'holdToSpeedRate': 9.9}).holdToSpeedRate,
        1.5,
      );
      // copyWith 也走归一化，界面不可能出现档位外倍率。
      expect(
        const PlayerSettings().copyWith(holdToSpeedRate: 4.2).holdToSpeedRate,
        1.5,
      );
    });
  });

  testWidgets('设置 2× 时长按实际 2×，松手恢复 1×；提示在顶边不占中间', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 587);
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('juju-hold-');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final file = File('${dir.path}/video.mp4')..writeAsBytesSync([0, 1, 2]);
    final app = await _app();
    app.setPlayerSettings(app.playerSettings.copyWith(holdToSpeedRate: 2.0));
    final platform = _Platform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openPlayer(tester, app, Uri.file(file.path).toString());
    platform.initialized();
    await tester.pump(const Duration(milliseconds: 300));
    // 等控制栏自动收起，长按才走顶边小标分支。
    await tester.pump(const Duration(seconds: 4));

    await tester.longPressAt(const Offset(640, 300));
    await tester.pump(const Duration(milliseconds: 200));
    expect(platform.speeds, contains(2.0));
    expect(platform.speeds.last, 1.0);

    final center = tester.getCenter(find.byType(PlayerPage));
    final gesture = await tester.startGesture(center);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    final chip = find.byKey(const ValueKey('hold-rate-chip'));
    expect(chip, findsOneWidget);
    expect(find.textContaining('2×'), findsWidgets);
    final chipRect = tester.getRect(chip);
    expect(chipRect.center.dx, greaterThan(900), reason: '小标靠右上角');
    expect(chipRect.width, lessThan(160), reason: '按内容收缩，不横跨全宽');
    expect(chipRect.center.dy, lessThan(120), reason: '位于顶边安全区');

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(platform.speeds.last, 1.0);
    expect(chip, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('关闭长按、普通倍速更高、快速松手都不改变普通倍速', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 587);
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('juju-hold2-');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final file = File('${dir.path}/video.mp4')..writeAsBytesSync([0, 1, 2]);
    final app = await _app();
    app.setPlayerSettings(
      app.playerSettings.copyWith(holdToSpeedRate: 0, speed: 2.0),
    );
    final platform = _Platform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openPlayer(tester, app, Uri.file(file.path).toString());
    platform.initialized();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 4));
    final before = platform.speeds.length;
    final center = tester.getCenter(find.byType(PlayerPage));
    final gesture = await tester.startGesture(center);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    expect(platform.speeds.length, before);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 200));

    app.setPlayerSettings(app.playerSettings.copyWith(holdToSpeedRate: 1.5));
    final before2 = platform.speeds.length;
    final gesture2 = await tester.startGesture(center);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    expect(platform.speeds.length, before2);
    expect(platform.speeds.where((s) => s == 1.5), isEmpty);
    await gesture2.up();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('按住时切后台/失焦立即恢复普通倍速，不残留加速状态', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 587);
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('juju-hold3-');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final file = File('${dir.path}/video.mp4')..writeAsBytesSync([0, 1, 2]);
    final app = await _app();
    app.setPlayerSettings(app.playerSettings.copyWith(holdToSpeedRate: 2.0));
    final platform = _Platform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    await _openPlayer(tester, app, Uri.file(file.path).toString());
    platform.initialized();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 4));
    final center = tester.getCenter(find.byType(PlayerPage));
    final gesture = await tester.startGesture(center);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    expect(platform.speeds, contains(2.0));
    expect(find.byKey(const ValueKey('hold-rate-chip')), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(milliseconds: 200));
    expect(platform.speeds.last, 1.0);
    expect(find.byKey(const ValueKey('hold-rate-chip')), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(platform.speeds.last, 1.0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('普通设置：播放行为下拉可选 2.5× 并写回', (tester) async {
    // 设置页既有结构：分组卡 DecoratedBox 包着 ListTile，debug 下每个
    // 条目都会报「ListTile background color may be invisible」断言
    // （与本组新增条目无关，展开任一分区都会触发）。只吞这一条，
    // 其余错误照常抛给测试框架。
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
    // 用 App 自己的主题渲染（同 decode_kernel_section_test）：裸
    // ThemeData.dark 下设置页的分组卡会触发 ListTile 背景断言。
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
    // 播放项在「播放与外观」分页，先切页再滚动。
    await tester.tap(find.text('播放与外观'));
    await tester.pumpAndSettle();

    final scrollable = find.byType(Scrollable).first;
    final section = find.text('播放行为');
    await tester.scrollUntilVisible(section, 320, scrollable: scrollable);
    await tester.tap(section);
    await tester.pumpAndSettle();
    final entry = find.text('长按快进倍率');
    await tester.scrollUntilVisible(entry, 320, scrollable: scrollable);
    expect(entry, findsOneWidget);
    expect(find.textContaining('松开恢复原倍速'), findsOneWidget);
    // 「播放行为」里还有「默认播放速度」下拉（B1 组新增），按条目定位本项。
    final tile = find.ancestor(of: entry, matching: find.byType(ListTile));
    final dropdown = find.descendant(
      of: tile,
      matching: find.byType(DropdownButton<double>),
    );
    await Scrollable.ensureVisible(tester.element(dropdown), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2.5×').last);
    await tester.pumpAndSettle();
    expect(app.playerSettings.holdToSpeedRate, 2.5);
    expect(app.store.loadPlayerSettings().holdToSpeedRate, 2.5);
  });
}
