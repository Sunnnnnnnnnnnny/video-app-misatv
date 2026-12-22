// 上游 v1.7.1 830f0b1 选择性合并：Android 等 SurfaceView 拆除完成
// 再释放播放控制器。流光无上游 control_bar_layout_test，按释放
// 函数本身钉时序：pause+静音 → 原生解绑回执 → dispose。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/ui/pages/player/android_video_release.dart';
import 'package:video_player/video_player.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Platform extends VideoPlayerPlatform {
  final List<String> log = [];
  final _events = StreamController<VideoEvent>(onCancel: () async {});

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 0;

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events.stream;

  void finishOpen() {
    _events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(minutes: 12),
        size: const Size(640, 360),
      ),
    );
  }

  @override
  Future<void> dispose(int playerId) async => log.add('dispose');

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {
    if (volume == 0) log.add('mute');
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async => log.add('pause');

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.shrink();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.juju.player/sleep_inhibitor');

  testWidgets('解绑回执到达前不释放控制器', (tester) async {
    final platform = _Platform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final detached = Completer<void>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'awaitVideoSurfaceDisposal') {
        platform.log.add('surface');
        await detached.future;
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final controller = VideoPlayerController.networkUrl(
      Uri.parse('https://example.invalid/a.mp4'),
    );
    final opening = controller.initialize();
    platform.finishOpen();
    await opening;
    expect(controller.value.isInitialized, isTrue);

    var released = false;
    final releasing = releaseAndroidVideo(controller).then((_) {
      released = true;
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    // 已暂停静音、正在等原生解绑，控制器不能先释放。
    expect(platform.log, containsAllInOrder(['pause', 'mute', 'surface']));
    expect(platform.log, isNot(contains('dispose')));
    expect(released, isFalse);

    detached.complete();
    await tester.pump();
    await releasing;
    expect(released, isTrue);
    expect(platform.log.last, 'dispose');
  });

  testWidgets('旧页 close 不覆盖新页方向（owner 守卫）', (tester) async {
    final orientations = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientations.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final oldPage = AndroidVideoDisplay()..claim();
    final newPage = AndroidVideoDisplay()..claim();
    expect(oldPage.isCurrent, isFalse);
    expect(newPage.isCurrent, isTrue);
    await oldPage.close(
      null,
      restoreBars: false,
      keepLandscape: false,
      restoreOrientation: true,
    );
    expect(orientations, isEmpty);
    await newPage.close(
      null,
      restoreBars: false,
      keepLandscape: false,
      restoreOrientation: true,
    );
    expect(orientations, hasLength(1));
  });
}
