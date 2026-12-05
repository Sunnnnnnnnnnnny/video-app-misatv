import 'package:flutter_test/flutter_test.dart';
import 'package:kniephos/models/vod.dart';
import 'package:kniephos/services/matching/episode_normalizer.dart';
import 'package:kniephos/services/player/auto_line_switch.dart';

/// 第 12 集换源保集数：fork 的核心验收场景。
///
/// 上游 MisaTV 已实现（见 FORK-NOTES.md）：`matchEpisodeIndex` 按集名
/// 匹配目标集，目标集不存在时返回 -1，绝不退回第 1 集；
/// `normalizeEpisodeInfo` 覆盖第12集 / EP12 / E12 / 第十二集。
/// 本文件只锁定这条行为，防止后续改动把它改坏。
Episode _ep(String name) => Episode(name: name, url: '/$name');

void main() {
  group('第 12 集换源', () {
    final episodes = List.generate(24, (i) => _ep('第${i + 1}集'));

    test('第12集在新源里按集号找到', () {
      expect(matchEpisodeIndex(episodes, '第12集', 0), 11);
    });

    test('EP12 / E12 / 第十二集都归一到第 12 集', () {
      expect(normalizeEpisodeInfo('EP12').episode, 12);
      expect(normalizeEpisodeInfo('E12').episode, 12);
      expect(normalizeEpisodeInfo('第十二集').episode, 12);
      expect(normalizeEpisodeInfo('S01E12').episode, 12);
      expect(matchEpisodes('第12集', 'EP12'), isTrue);
      expect(matchEpisodes('第12集', '第十二集'), isTrue);
    });

    test('新源只有 10 集时返回 -1，不跳回第 1 集', () {
      final short = List.generate(10, (i) => _ep('第${i + 1}集'));
      expect(matchEpisodeIndex(short, '第12集', 0), -1);
      expect(matchEpisodeIndex(short, '第12集', 11), -1);
    });

    test('换源后面板按同一下标兜底只用于无集号的电影', () {
      final movie = [_ep('正片')];
      expect(matchEpisodeIndex(movie, 'HD', 0), 0);
    });
  });
}
