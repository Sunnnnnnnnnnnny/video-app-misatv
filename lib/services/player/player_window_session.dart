import 'dart:convert';

import '../../models/site_config.dart';
import '../../models/vod.dart';

/// 交给独立播放器窗口的一次点播会话快照。
///
/// 子窗口有独立的 Flutter 引擎与 AppState，不能直接共享主窗口对象，
/// 所以把详情、线路、选集与已经取好的首播地址序列化过去。
class VodWindowSession {
  const VodWindowSession({
    required this.detail,
    required this.site,
    required this.flag,
    required this.episodeIndex,
    required this.episodes,
    this.initialPlay,
    this.initialFromEpisode = false,
    this.startPositionMs = 0,
    this.ephemeral = false,
    this.loadFullDetail = false,
    this.historyEpisodeIndex,
  });

  final VodDetail detail;
  final SourceBean site;
  final String flag;
  final int episodeIndex;
  final List<Episode> episodes;
  final PlayResult? initialPlay;

  /// 主窗口预取了原始剧集地址，历史中仍需保留该地址以便下次重新取链。
  final bool initialFromEpisode;
  final int startPositionMs;
  final bool ephemeral;

  /// 快速起播会话只有当前一集，子窗口启动后自行补全完整选集。
  final bool loadFullDetail;
  final int? historyEpisodeIndex;

  Map<String, dynamic> toJson() => {
    'detail': detail.toJson(),
    'site': site.toJson(),
    'flag': flag,
    'episodeIndex': episodeIndex,
    if (initialFromEpisode) 'initialFromEpisode': true,
    'episodes': episodes.map((e) => e.toJson()).toList(),
    'initialPlay': initialPlay?.toJson(includeAlternatives: true),
    'startPositionMs': startPositionMs,
    'ephemeral': ephemeral,
    'loadFullDetail': loadFullDetail,
    if (historyEpisodeIndex != null) 'historyEpisodeIndex': historyEpisodeIndex,
  };

  factory VodWindowSession.fromJson(Map<String, dynamic> json) =>
      VodWindowSession(
        detail: VodDetail.fromJson(
          Map<String, dynamic>.from(json['detail'] as Map? ?? const {}),
        ),
        site: SourceBean.fromJson(
          Map<String, dynamic>.from(json['site'] as Map? ?? const {}),
        ),
        flag: (json['flag'] ?? '').toString(),
        episodeIndex: (json['episodeIndex'] as num?)?.toInt() ?? 0,
        initialFromEpisode: json['initialFromEpisode'] == true,
        episodes: [
          for (final item
              in (json['episodes'] is List
                  ? json['episodes'] as List
                  : const []))
            if (item is Map) Episode.fromJson(Map<String, dynamic>.from(item)),
        ],
        initialPlay: json['initialPlay'] is Map
            ? PlayResult.fromJson(
                Map<String, dynamic>.from(json['initialPlay'] as Map),
              )
            : null,
        startPositionMs: (json['startPositionMs'] as num?)?.toInt() ?? 0,
        ephemeral: (json['ephemeral'] as bool?) ?? false,
        loadFullDetail: (json['loadFullDetail'] as bool?) ?? false,
        historyEpisodeIndex: (json['historyEpisodeIndex'] as num?)?.toInt(),
      );
}

/// 独立播放器窗口的启动参数前缀；后面跟载荷 JSON 文件的绝对路径。
const standalonePlayerWindowArgPrefix = 'juju-player:';

/// 从窗口参数里取出载荷文件路径。
///
/// 子窗口是 `desktop_multi_window` 用 `multi_window <id> <argument>` 重跑同一
/// 入口的，参数里带着 [standalonePlayerWindowArgPrefix]；直接把它当文件路径读
/// 会得到「载荷无效」，所以两条入口都必须先过这里。不是独立播放器窗口时返回 null。
String? standalonePlayerPayloadPath(String? raw) {
  final text = (raw ?? '').trim();
  if (!text.startsWith(standalonePlayerWindowArgPrefix)) return null;
  final path = text.substring(standalonePlayerWindowArgPrefix.length).trim();
  return path.isEmpty ? null : path;
}

/// 独立播放器窗口的载荷：只承载点播播放器。
class PlayerWindowPayload {
  const PlayerWindowPayload._({required this.kind, this.vod});

  factory PlayerWindowPayload.vod(VodWindowSession session) =>
      PlayerWindowPayload._(kind: 'vod', vod: session);

  final String kind;
  final VodWindowSession? vod;

  String encode() =>
      jsonEncode({'kind': kind, if (vod != null) 'vod': vod!.toJson()});

  static PlayerWindowPayload? decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final kind = (decoded['kind'] ?? '').toString();
      if (kind == 'vod' && decoded['vod'] is Map) {
        return PlayerWindowPayload.vod(
          VodWindowSession.fromJson(
            Map<String, dynamic>.from(decoded['vod'] as Map),
          ),
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
