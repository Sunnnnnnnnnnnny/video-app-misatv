import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/ui/pages/player/player_chrome_logic.dart';
import 'package:video_player/video_player.dart' show DurationRange;

/// B6c：player chrome 纯逻辑外抽的行为钉子。期望值按抽取前
/// player_page.dart 内原实现逐条核对。
void main() {
  group('playerLooksLikeDashUrl', () {
    test('mpd 后缀/type/dash+xml 命中，普通地址不命中', () {
      expect(playerLooksLikeDashUrl('https://a.example/v.mpd'), isTrue);
      expect(playerLooksLikeDashUrl('https://a.example/V.MPD?x=1'), isTrue);
      expect(playerLooksLikeDashUrl('https://a.example/play?type=mpd'), isTrue);
      expect(
        playerLooksLikeDashUrl('https://a.example/play?ct=dash%2bxml'),
        isTrue,
      );
      expect(playerLooksLikeDashUrl('https://a.example/v.m3u8'), isFalse);
      expect(playerLooksLikeDashUrl(''), isFalse);
    });
  });

  group('格式化', () {
    test('playerFormatRate 去尾零', () {
      expect(playerFormatRate(1), '1×');
      expect(playerFormatRate(1.5), '1.5×');
      expect(playerFormatRate(1.25), '1.25×');
      expect(playerFormatRate(2), '2×');
      expect(playerFormatRate(0.5), '0.5×');
    });

    test('playerFormatDuration 分钟补零', () {
      expect(playerFormatDuration(Duration.zero), '00:00');
      expect(
        playerFormatDuration(const Duration(minutes: 1, seconds: 8)),
        '01:08',
      );
      expect(
        playerFormatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });

    test('playerFormatDurationOverlay 分钟不补零', () {
      expect(
        playerFormatDurationOverlay(const Duration(minutes: 1, seconds: 8)),
        '1:08',
      );
      expect(playerFormatDurationOverlay(const Duration(minutes: 30)), '30:00');
      expect(
        playerFormatDurationOverlay(
          const Duration(hours: 1, minutes: 2, seconds: 0),
        ),
        '1:02:00',
      );
    });

    test('playerEpisodeKey 有名用名、无名/越界回退第N集', () {
      const eps = [
        Episode(name: ' 第1集 ', url: 'u1'),
        Episode(name: '', url: 'u2'),
      ];
      expect(playerEpisodeKey(eps, 0), '第1集');
      expect(playerEpisodeKey(eps, 1), '第2集');
      expect(playerEpisodeKey(eps, 5), '第6集');
      expect(playerEpisodeKey(eps, -1), '第0集');
    });
  });

  group('缓冲计算', () {
    final ranges = [
      DurationRange(Duration.zero, Duration(seconds: 30)),
      DurationRange(Duration(seconds: 40), Duration(seconds: 90)),
    ];

    test('playerBufferedEndMs 取最靠后 end、空为 0', () {
      expect(playerBufferedEndMs(ranges), 90000);
      expect(playerBufferedEndMs(const []), 0);
    });

    test('playerBufferedAheadSeconds 领先秒数、无领先返回 null', () {
      expect(
        playerBufferedAheadSeconds(ranges, const Duration(seconds: 60)),
        30,
      );
      expect(
        playerBufferedAheadSeconds(ranges, const Duration(seconds: 90)),
        isNull,
      );
      expect(playerBufferedAheadSeconds(const [], Duration.zero), isNull);
    });

    test('playerLooksLiveByDuration 24 小时哨兵', () {
      expect(playerLooksLiveByDuration(const Duration(hours: 24)), isFalse);
      expect(
        playerLooksLiveByDuration(const Duration(hours: 24, seconds: 1)),
        isTrue,
      );
      expect(playerLooksLiveByDuration(const Duration(hours: 2)), isFalse);
    });
  });

  group('PlayerBufferedBarPainter', () {
    test('shouldRepaint 只看三字段变化', () {
      const a = PlayerBufferedBarPainter(played: 0.2, buffered: 0.5, inset: 12);
      const same = PlayerBufferedBarPainter(
        played: 0.2,
        buffered: 0.5,
        inset: 12,
      );
      const diff = PlayerBufferedBarPainter(
        played: 0.2,
        buffered: 0.6,
        inset: 12,
      );
      expect(a.shouldRepaint(same), isFalse);
      expect(a.shouldRepaint(diff), isTrue);
    });

    test('paint 不抛（正常/缓冲不超已播/宽度过小）', () {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      const PlayerBufferedBarPainter(
        played: 0.2,
        buffered: 0.5,
        inset: 12,
      ).paint(canvas, const ui.Size(200, 20));
      const PlayerBufferedBarPainter(
        played: 0.5,
        buffered: 0.5,
        inset: 12,
      ).paint(canvas, const ui.Size(200, 20));
      const PlayerBufferedBarPainter(
        played: 0,
        buffered: 1,
        inset: 12,
      ).paint(canvas, const ui.Size(10, 20));
      recorder.endRecording().dispose();
    });

    test('数据类默认值', () {
      const stats = PlayerMediaStats();
      expect(stats.width, 0);
      expect(stats.format, '');
      const audio = PlayerAudioOption(
        index: 1,
        codec: 'aac',
        channels: 2,
        language: 'chi',
        title: '国语',
      );
      expect(audio.channels, 2);
    });
  });
}
