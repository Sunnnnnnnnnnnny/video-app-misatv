import 'dart:io';

import 'package:flutter/foundation.dart';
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
  final app = AppState(
    store: await LocalStore.create(),
    http: _FakeHttp(),
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
  // 播放器页在安卓上、useFfmpeg 为 true 时会调 fvp 的 registerWith，
  // 它用一个延迟回调做 _setupMdk，回调里第一次碰 Libfvp.instance 就
  // 要加载 fvp.dll；Windows CI 上没有随包的 fvp.dll，回调在测试结束
  // 后才跑，变成测试后的异步错误。本用例只测方向行为，与解码内核无关，
  // 关掉 FFmpeg 内核，让 _ensureFvp 直接返回，不注册 fvp。
  app.playerSettings = app.playerSettings.copyWith(useFfmpeg: false);
  return app;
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
      // 注意：bufferMinSec 不能用来测往返——fromJson 只在 bufferTuned
      // 为 true 时才采纳存盘的缓冲值（见 user_data.dart:637），
      // copyWith 改了 bufferMinSec 但没改 bufferTuned 时，toJson→fromJson
      // 会回到默认值 1.0；这是设计的（没动过缓冲设置时沿用默认值），
      // 不是 copyWith 丢字段。用 speed 测往返。
      final settings = PlayerSettings.fromJson({}).copyWith(speed: 2.5);
      final restored = PlayerSettings.fromJson(settings.toJson());
      expect(restored.speed, 2.5);
    });
  });

  testWidgets('进播放器不锁方向；方向按钮仍能手动切横/竖屏', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // 记录 flutter/platform 通道的所有调用，看进播放器调没调方向锁。
    // 注意：不用 setMockMethodCallHandler——MaterialApp 初始化时 Title
    // 会调 SystemChrome.setApplicationSwitcherDescription，那次调用在
    // 测试 mock 下解码会抛 FormatException（Message corrupted），
    // 导致 pumpWidget 直接失败；改用原始消息 handler。
    //
    // 编解码必须用 JSONMethodCodec：SystemChannels.platform 是
    // OptionalMethodChannel('flutter/platform')，编码是 JSON；之前用
    // StandardMethodCodec 解调用（永远解失败，方向锁调用一条也记不
    // 下来）又用它编回包，调用方 JSON 解回包时在首字节（Standard 的
    // 0x00 成功标记）上抛 FormatException，两处都错。
    final platformCalls = <MethodCall>[];
    const platformChannel = MethodChannel('flutter/platform');
    const codec = JSONMethodCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(platformChannel.name, (ByteData? data) async {
          if (data != null) {
            try {
              platformCalls.add(codec.decodeMethodCall(data));
            } catch (_) {
              // 非方向锁调用，解码失败时忽略（见上）。
            }
          }
          return codec.encodeSuccessEnvelope(null);
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(platformChannel.name, null),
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
    // v3.0.4 重构：控制层（顶栏 / 中央播放 / 底栏）已与画面手势层平级，
    // 不再包在全屏 GestureDetector 里，按钮点按直接落到按钮上，不再与
    // 页面的单击/双击/拖动/长按进同一个手势仲裁池——之前 tap 点不到
    // 就是仲裁把点按吞了。所以这里就是正常点按，不再直接调 onPressed。
    // onPressed 里 _applyAndroidOrientation 是异步链（先调
    // setEnabledSystemUIMode 再调 setPreferredOrientations），平台调用
    // 要等 mock handler 的微任务跑完；只 pump 一帧未必够。轮询等：
    // tooltip 翻成「横屏全屏」说明按钮真的被点到了（setState 在第一
    // 个 await 之前同步跑），再等平台调用记下来。
    expect(find.byTooltip('竖屏全屏'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('竖屏全屏'));
    await tester.tap(find.byTooltip('竖屏全屏'));
    for (var i = 0; i < 10; i++) {
      await tester.pump();
      if (find.byTooltip('横屏全屏').evaluate().isNotEmpty) break;
    }
    expect(find.byTooltip('横屏全屏'), findsOneWidget);
    for (var i = 0; i < 10 && orientationCalls().isEmpty; i++) {
      await tester.pump();
    }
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
    await tester.ensureVisible(find.byTooltip('横屏全屏'));
    await tester.tap(find.byTooltip('横屏全屏'));
    for (var i = 0; i < 10; i++) {
      await tester.pump();
      if (find.byTooltip('竖屏全屏').evaluate().isNotEmpty) break;
    }
    expect(find.byTooltip('竖屏全屏'), findsOneWidget);
    for (var i = 0; i < 10; i++) {
      await tester.pump();
      if (orientationCalls().isNotEmpty &&
          orientationsOf(orientationCalls().last)
              .contains('DeviceOrientation.landscapeLeft')) {
        break;
      }
    }
    expect(
      orientationsOf(orientationCalls().last),
      containsAll([
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]),
    );

    // debugDefaultTargetPlatformOverride 必须在用例体里就复位：用例结束
    // 时的 _verifyInvariants 在 addTearDown 之前跑，只留在 tearDown 里
    // 复位会被判定为「测试改了 foundation 调试变量」。
    debugDefaultTargetPlatformOverride = null;

    // 把 5 秒 dispose 超时放完再结束：打开失败后 _openEpisode 在等
    // `controller.dispose().timeout(5s)`（player_page.dart:1247），
    // 测试环境里 fvp 没实现、原生 dispose 一直不返回，超时计时器要
    // 到 5 秒才响；不等它响完就结束，_verifyInvariants 会报
    // 「A Timer is still pending」。这是有意设的超时、不是泄漏，
    // 6 秒足够把它放完（其他短定时器也一并走完；60 秒那个在 dispose
    // 里取消，不用等）。
    await tester.pump(const Duration(seconds: 6));

    expect(tester.takeException(), isNull);
  });
}
