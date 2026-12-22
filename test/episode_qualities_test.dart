import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/play_result_parser.dart';
import 'package:juju/services/player/episode_qualities.dart';

void main() {
  group('多清晰度解析（上游 a2a82a2）', () {
    test('[名称, 地址] 对解析为 alternatives，首个为默认', () {
      final play = normalizeSpiderPlay(
        jsonEncode({
          'parse': 0,
          'url': [
            '720P',
            'https://cdn.example.com/a720.m3u8',
            '1080P',
            'https://cdn.example.com/a1080.m3u8',
          ],
          'header': {'Referer': 'https://example.com/'},
        }),
        'flag',
      );
      expect(play.url, 'https://cdn.example.com/a720.m3u8');
      expect(play.qualityLabel, '720P');
      expect(play.alternatives, hasLength(1));
      expect(play.alternatives.single.qualityLabel, '1080P');
      expect(
        play.alternatives.single.headers['Referer'],
        'https://example.com/',
      );
    });

    test('Map 形态与顶层数组形态', () {
      final play = normalizeSpiderPlay(
        jsonEncode([
          {'name': '高清', 'url': 'https://cdn.example.com/hd.mp4'},
          {'quality': '4K', 'url': 'https://cdn.example.com/4k.mp4'},
        ]),
        'flag',
      );
      expect(play.qualityLabel, '高清');
      expect(play.alternatives.single.qualityLabel, '4K');
    });

    test('重复地址去重、图片地址与不可播地址跳过', () {
      final play = normalizeSpiderPlay(
        jsonEncode({
          'url': [
            '720P',
            'https://cdn.example.com/a.m3u8',
            '1080P',
            'https://cdn.example.com/a.m3u8',
            '海报',
            'https://cdn.example.com/poster.jpg',
          ],
        }),
        'flag',
      );
      expect(play.alternatives, isEmpty);
    });

    test('单地址带 resolutionName 时记录标签；可疑标签丢弃', () {
      final play = normalizeSpiderPlay(
        jsonEncode({
          'url': 'https://cdn.example.com/a.m3u8',
          'resolutionName': '1080P',
        }),
        'flag',
      );
      expect(play.qualityLabel, '1080P');
      final bad = normalizeSpiderPlay(
        jsonEncode({
          'url': 'https://cdn.example.com/a.m3u8',
          'resolutionName': 'https://evil.example.com/x?y=1',
        }),
        'flag',
      );
      expect(bad.qualityLabel, '');
    });

    test('alternatives 默认不进 toJson，显式包含时可往返', () {
      const play = PlayResult(
        url: 'https://cdn.example.com/a.m3u8',
        qualityLabel: '720P',
        alternatives: [
          PlayResult(url: 'https://cdn.example.com/b.m3u8', qualityLabel: '4K'),
        ],
      );
      expect(play.toJson().containsKey('alternatives'), isFalse);
      final restored = PlayResult.fromJson(
        play.toJson(includeAlternatives: true),
      );
      expect(restored.qualityLabel, '720P');
      expect(restored.alternatives.single.qualityLabel, '4K');
      expect(restored.alternatives.single.alternatives, isEmpty);
    });
  });

  group('EpisodeQualities', () {
    PlayResult stream(String label, String url) =>
        PlayResult(url: url, qualityLabel: label);

    test('options 同标签去重且当前优先，无标签不展示', () {
      final first = PlayResult(
        url: 'https://cdn.example.com/720a.m3u8',
        qualityLabel: '720P',
        alternatives: [
          stream('720p', 'https://cdn.example.com/720b.m3u8'),
          stream('', 'https://cdn.example.com/mirror.m3u8'),
          stream('1080P', 'https://cdn.example.com/1080.m3u8'),
        ],
      );
      final group = EpisodeQualities(first);
      final options = group.options(first.alternatives.first);
      expect(options.map((e) => e.qualityLabel), ['720p', '1080P']);
      expect(options.first.url, 'https://cdn.example.com/720b.m3u8');
    });

    test('backups 同清晰度优先、最多两个、不含当前', () {
      final first = PlayResult(
        url: 'https://cdn.example.com/720a.m3u8',
        qualityLabel: '720P',
        alternatives: [
          stream('1080P', 'https://cdn.example.com/1080.m3u8'),
          stream('720P', 'https://cdn.example.com/720b.m3u8'),
          stream('4K', 'https://cdn.example.com/4k.m3u8'),
        ],
      );
      final backups = EpisodeQualities(first).backups(first);
      expect(backups.map((e) => e.qualityLabel), ['720P', '1080P']);
    });
  });
}
