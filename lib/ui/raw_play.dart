import 'package:material_ui/material_ui.dart';

import '../state/app_scope.dart';
import '../models/media_server.dart';
import '../models/site_config.dart';
import '../models/vod.dart';
import '../services/player/media_server_item_identity.dart';
import 'open_player.dart';
import 'pages/player_page.dart';

/// Emby/Jellyfin 历史续播：只依赖本地历史记录，不复用旧直链/令牌，
/// 起播时由播放器重新 PlaybackInfo 取源。服务器已删/条目无效时明确提示。
Future<void> openMediaServerHistory(
  BuildContext context, {
  required String sourceKey,
  required String itemId,
  bool fromStart = false,
}) async {
  final app = AppScope.of(context);
  void message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  final item = app.historyFor(sourceKey, itemId);
  if (item == null || item.sourceKey != sourceKey || item.vodId != itemId) {
    message('找不到这条观看记录');
    return;
  }
  final server = sourceKey.startsWith('media:')
      ? app.mediaServers.byId(sourceKey.substring('media:'.length))
      : null;
  if (server == null) {
    message('原媒体服务器已移除，请到媒体库重新选择');
    return;
  }
  final url = app.mediaServers.streamUrl(
    server,
    MediaItem(id: itemId, name: item.name),
  );
  if (itemId.isEmpty || mediaServerItemIdFromUrl(url) != itemId) {
    message('媒体条目标识无效，请到媒体库重新选择');
    return;
  }
  await openRawPlayback(
    context,
    title: item.name,
    subtitle: '${server.kind.label} · ${server.name}',
    episodes: [
      Episode(
        name: item.episodeName.isEmpty ? '正片' : item.episodeName,
        url: url,
      ),
    ],
    detailId: itemId,
    ephemeral: false,
    sourceKey: sourceKey,
    flag: server.name,
    historyEpisodeIndex: item.episodeIndex,
    startPositionMs: fromStart || item.positionMs < 0 ? 0 : item.positionMs,
  );
}

/// 用内置播放器打开一组「外来直链」（WebDAV 目录里的文件 / 磁力流等）。
///
/// 这些地址不属于任何订阅源，所以造一个最小会话：剧名 = 列表标题，
/// 线路 = 目录（或磁力）名，每一集就是一条直链；播放/换集仍走既有播放器与历史记录。
Future<void> openRawPlayback(
  BuildContext context, {
  required String title,
  required String subtitle,
  required List<Episode> episodes,
  int initialIndex = 0,
  int? historyEpisodeIndex,
  String? detailId,
  bool ephemeral = true,
  String sourceKey = 'local',
  String flag = '本机',
  Map<String, String> headers = const {},
  int startPositionMs = 0,
  bool forceEmbedded = false,
}) async {
  if (episodes.isEmpty) return;
  final index = initialIndex.clamp(0, episodes.length - 1);
  final detail = VodDetail(
    id: detailId ?? title,
    name: title,
    flags: [flag],
    episodes: {flag: episodes},
    sourceKey: sourceKey,
  );
  final site = SourceBean(key: sourceKey, name: subtitle, type: 0, api: '');
  final app = AppScope.of(context);
  await openVodPlayer(
    context,
    app,
    PlayerSession(
      detail: detail,
      site: site,
      flag: flag,
      episodeIndex: index,
      historyEpisodeIndex: historyEpisodeIndex,
      episodes: episodes,
      initialPlay: PlayResult(url: episodes[index].url, headers: headers),
      startPositionMs: startPositionMs,
      ephemeral: ephemeral,
    ),
    forceEmbedded: forceEmbedded,
  );
}
