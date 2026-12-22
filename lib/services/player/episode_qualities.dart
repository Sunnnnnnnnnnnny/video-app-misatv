import '../../models/vod.dart';

/// 同一集的一组播放地址。备用镜像不应变成额外的清晰度。
/// （上游 a2a82a2 选择性合并；流光无清晰度偏好设置，不移植
/// preferred，默认用源返回的第一个，手动切换。）
class EpisodeQualities {
  EpisodeQualities(PlayResult first)
    : streams = [
        first,
        ...first.alternatives.where((p) => p.playable && p.parse == 0),
      ];

  final List<PlayResult> streams;

  static String key(PlayResult item) =>
      item.qualityLabel.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');

  /// 可切换的清晰度选项：同标签只留一个（当前正在播的优先），
  /// 无标签的不作为选项展示（可能是备用镜像）。
  List<PlayResult> options(PlayResult current) {
    final labels = <String, PlayResult>{};
    for (final item in streams) {
      final label = key(item);
      if (label.isEmpty) continue;
      if (item.url == current.url || !labels.containsKey(label)) {
        labels[label] = item;
      }
    }
    return labels.values.toList(growable: false);
  }

  /// 当前地址被拒时可自动尝试的备用地址：同清晰度镜像优先，
  /// 其次其他清晰度，最多两个，避免循环重取失效地址。
  List<PlayResult> backups(PlayResult chosen) {
    final seen = {chosen.url};
    final others = streams.where((e) => seen.add(e.url)).toList();
    return [
      ...others.where((e) => key(e) == key(chosen)),
      ...others.where((e) => key(e) != key(chosen)),
    ].take(2).toList(growable: false);
  }
}
