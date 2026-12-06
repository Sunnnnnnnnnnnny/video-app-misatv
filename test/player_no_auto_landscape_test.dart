import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
import 'package:juju/ui/pages/player_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in player test: $url');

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
    CmsSource(_FakeHttp()),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    JarSpiderService(
      driveTokens: () => tokens,
      driveSeed: () => {},
      http: _FakeHttp(),
    ),
  );
  return AppState(
    store: await LocalStore.create(),
    http: _FakeHttp(),
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
}

PlayerSession _session() => const PlayerSession(
  detail: VodDetail(
    id: 'test-1',
    name: '测试剧',
    episodes: {
      '默认': [Episode(name: '第1集', url: 'http://127.0.0.1:1/1.m3u8')],
    },
  ),
  site: SourceBean(
    key: 'test',
    name: '测试源',
    type: 1,
    api: 'http://127.0.0.1:1/api',
  ),
  flag: '默认',
  episodeIndex: 0,
  episodes: [Episode(name: '第1集', url: 'http://127.0.0.1:1/1.m3u8')],
);

/// v3.0.4：点视频进播放器不再自动横屏（用户 2026-12-06 15:18 反馈）。
///
/// 删掉的自动行为：① 入口强制横屏 + 沉浸；② 按视频比例锁方向；
/// ③ `PlayerSettings.autoLandscape` 字段与设置页开关。
/// 保留：方向按钮手动切横 / 竖屏、退出时恢复方向、传感器旋转。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-no-landscape-');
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

  group('PlayerSettings：autoLandscape 已删除', () {
    test('旧存盘里残留 autoLandscape 时解析不崩', () {
      final settings = PlayerSettings.fromJson({
        'autoLandscape': true,
        'speed': 1.5,
      });
      expect(settings.speed, 1.5);
    });

    test('toJson 不再写出 autoLandscape', () {
      final json = PlayerSettings.fromJson({}).toJson();
      expect(json.containsKey('autoLandscape'), isFalse);
    });

    test('copyWith 往返保持其他设置', () {
      final settings = PlayerSettings.fromJson({}).copyWith(bufferMinSec: 2.5);
      final restored = PlayerSettings.fromJson(settings.toJson());
      expect(restored.bufferMinSec, 2.5);
    });
  });

  testWidgets('进播放器不锁方向；方向按钮仍能手动切横/竖屏', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // 记录 flutter/platform 通道的所有调用，看进播放器调没调方向锁。
    final platformCalls = <MethodCall>[];
    const platformChannel = MethodChannel('flutter/platform');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformChannel, (call) async {
          platformCalls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platformChannel, null),
    );
    List<MethodCall> orientationCalls() => platformCalls
        .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
        .toList();
    List<String> orientationsOf(MethodCall call) =>
        (call.arguments as List).map((e) => e.toString()).toList();

    final app = await _newApp();
    await app.acceptEula();
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: PlayerPage(session: _session()),
        ),
      ),
    );
    // 入口方向锁是 didChangeDependencies 里同步调的；取链失败也走完了。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      orientationCalls(),
      isEmpty,
      reason: '进播放器不应调 setPreferredOrientations（不自动横屏）',
    );

    // 手动切方向仍可用：默认是「竖屏全屏」按钮，点一下锁竖屏。
    expect(find.byTooltip('竖屏全屏'), findsOneWidget);
    await tester.tap(find.byTooltip('竖屏全屏'));
    await tester.pump();
    expect(orientationCalls(), isNotEmpty, reason: '点方向按钮应锁方向');
    expect(
      orientationsOf(orientationCalls().last),
      containsAll([
        'DeviceOrientation.portraitUp',
        'DeviceOrientation.portraitDown',
      ]),
    );

    // 再点一切回横屏。
    expect(find.byTooltip('横屏全屏'), findsOneWidget);
    await tester.tap(find.byTooltip('横屏全屏'));
    await tester.pump();
    expect(
      orientationsOf(orientationCalls().last),
      containsAll([
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]),
    );

    expect(tester.takeException(), isNull);
  });
}
