import 'package:flutter_test/flutter_test.dart';
import 'package:juju/services/diagnostics/play_performance.dart';

void main() {
  group('PlayPerformance（上游 a2a82a2+94b532f）', () {
    test('正常播放 30 秒才汇总，force 可提前结算', () {
      final monitor = PlayPerformance();
      for (var t = 0; t <= 5000; t += 250) {
        monitor.update(t, positionMs: t, buffering: false);
      }
      expect(monitor.take(5000), isNull);
      final sample = monitor.take(5000, force: true);
      expect(sample, isNotNull);
      expect(sample!.notable, isFalse);
      expect(sample.toJson()['playerCallbacks'], 21);
    });

    test('回调间隔与进度不变达到阈值标记 notable 并提前输出', () {
      final monitor = PlayPerformance();
      monitor.update(0, positionMs: 0, buffering: false);
      monitor.update(100, positionMs: 100, buffering: false);
      // 进度停住但回调继续：不变时长累积。
      for (var t = 200; t <= 1200; t += 100) {
        monitor.update(t, positionMs: 100, buffering: false);
      }
      final sample = monitor.take(1200);
      expect(sample, isNotNull);
      expect(sample!.notable, isTrue);
      expect(
        sample.toJson()['maxUnchangedPositionMs'],
        greaterThanOrEqualTo(800),
      );
    });

    test('缓冲等待计入 maxBufferingMs，interrupt 后不误报停滞', () {
      final monitor = PlayPerformance();
      monitor.update(0, positionMs: 0, buffering: false);
      monitor.update(100, positionMs: 100, buffering: true);
      monitor.update(900, positionMs: 100, buffering: false);
      final sample = monitor.take(900, force: true);
      expect(sample!.toJson()['maxBufferingMs'], 800);
      expect(sample.notable, isTrue);
    });

    test('Flutter 帧超预算计慢帧；未跟踪时不计', () {
      final monitor = PlayPerformance();
      monitor.frame(buildUs: 99999, rasterUs: 99999, refreshHz: 60);
      monitor.update(0, positionMs: 0, buffering: false);
      for (var i = 0; i < 3; i++) {
        monitor.frame(buildUs: 30000, rasterUs: 1000, refreshHz: 60);
      }
      final sample = monitor.take(100, force: true);
      expect(sample!.toJson()['flutterFrames'], 3);
      expect(sample.toJson()['flutterSlowBuilds'], 3);
      expect(sample.notable, isTrue);
    });
  });
}
