import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart' show DurationRange;

import '../../../models/site_config.dart';
import '../../../models/vod.dart';
import '../../../services/diagnostics/play_diagnosis.dart';

/// 播放器 chrome 纯逻辑（B6c 从 player_page.dart 外抽）：无状态、
/// 可单测的格式化/判定函数与尾部数据类、缓冲条 painter。
/// player_page.dart 留同名薄转发与 typedef 别名，调用点零改动；
/// 播放主流程（_playNow/_openEpisode/_tryOtherSources）与
/// State 本体未动。

/// 该播放地址是否是 DASH(MPD) 清单。
///
/// 内置内核是 libmdk + 随包 ffmpeg：前者不认 MPD，后者的 `dash` 只编进去了
/// muxer（`dashenc`），没有 `dashdec` 解复用器 —— 所以 MPD 一定播不了。
/// 用来把 fvp 的 "invalid or unsupported media" 翻译成用户能照做的提示。
bool playerLooksLikeDashUrl(String url) {
  final lower = url.toLowerCase();
  if (lower.isEmpty) return false;
  return lower.contains('.mpd') ||
      lower.contains('type=mpd') ||
      lower.contains('dash%2bxml');
}

String playerEpisodeKey(List<Episode> episodes, int index) {
  final name = index >= 0 && index < episodes.length
      ? episodes[index].name.trim()
      : '';
  return name.isEmpty ? '第${index + 1}集' : name;
}

String playerFormatRate(double value) {
  final text = value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return '$text×';
}

String playerFormatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// 悬浮层的进度格式：`1:08` / `30:00` / `1:02:00`（分钟不补零）。
String playerFormatDurationOverlay(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

double? playerBufferedAheadSeconds(
  List<DurationRange> buffered,
  Duration position,
) {
  if (buffered.isEmpty) return null;
  var end = Duration.zero;
  for (final range in buffered) {
    if (range.end > end) end = range.end;
  }
  final ahead = end - position;
  return ahead.inMilliseconds <= 0 ? null : ahead.inMilliseconds / 1000;
}

/// 已缓冲到的位置（毫秒）：取所有 buffered range 里最靠后的 end。
double playerBufferedEndMs(List<DurationRange> buffered) {
  if (buffered.isEmpty) return 0;
  var end = Duration.zero;
  for (final range in buffered) {
    if (range.end > end) end = range.end;
  }
  return end.inMilliseconds.toDouble();
}

/// 跨源续播确认框的一个候选（上游 C2，砍掉 source_ranking 质量文案）。
class PlayerCrossSourceChoice {
  const PlayerCrossSourceChoice({
    required this.site,
    required this.detail,
    required this.flag,
    required this.episodeIndex,
    required this.episodeName,
    required this.workName,
    required this.year,
    required this.type,
    required this.message,
    required this.suggestedStartMs,
    required this.fromStartOnly,
    required this.requiresRuntimeCheck,
    this.item,
  });

  final SourceBean site;
  final VodDetail detail;
  final String flag;
  final int episodeIndex;
  final String episodeName;
  final String workName;
  final String year;
  final String type;
  final String message;
  final int? suggestedStartMs;
  final bool fromStartOnly;
  final bool requiresRuntimeCheck;
  final VodItem? item;
}

/// 自动换线/换源开始时固定的原始播放目标（上游 C2）。
/// memberKey 固定 'default'（流光单用户）；profileId 是匹配器用的
/// 订阅上下文，subscriptionKey 是关联决定落盘的订阅键。
class PlayerContinuationOrigin {
  const PlayerContinuationOrigin({
    required this.detail,
    required this.site,
    required this.flag,
    required this.index,
    required this.positionMs,
    required this.durationMs,
    required this.episodeName,
    required this.memberKey,
    required this.profileId,
    required this.subscriptionKey,
    required this.incognito,
  });

  final VodDetail detail;
  final SourceBean site;
  final String flag;
  final int index;
  final int positionMs;
  final int durationMs;
  final String episodeName;
  final String memberKey;
  final String profileId;
  final String subscriptionKey;
  final bool incognito;
}

/// 自动尝试失败后恢复播放器状态的快照（上游 C2）。
class PlayerStateSnapshot {
  const PlayerStateSnapshot({
    required this.detail,
    required this.site,
    required this.flag,
    required this.episodes,
    required this.index,
    required this.position,
    required this.duration,
    required this.error,
    required this.resolving,
    required this.buffering,
    required this.playing,
    required this.currentPlay,
    required this.currentPlayIndex,
    required this.rate,
  });

  final VodDetail detail;
  final SourceBean site;
  final String flag;
  final List<Episode> episodes;
  final int index;
  final Duration position;
  final Duration duration;
  final String error;
  final bool resolving;
  final bool buffering;
  final bool playing;
  final PlayResult? currentPlay;
  final int? currentPlayIndex;
  final double rate;
}

/// 不可变的请求/尝试句柄：异步任务捕获它后，旧回调无法读写新的尝试。
class PlayerDiagHandle {
  PlayerDiagHandle(this.requestId, this.token);

  final int requestId;
  final PlayAttemptToken token;

  /// 本尝试是否已冻结起播成功（后续异常按播放中断处理）。
  bool startupSucceeded = false;

  PlayDiagnosisRecorder get _r => PlayDiagnosisRecorder.instance;

  void stageStart(PlayStage stage) =>
      _r.markStageStart(requestId, token, stage);

  void stageEnd(PlayStage stage, {bool failed = false}) =>
      _r.markStageEnd(requestId, token, stage, failed: failed);

  void stageUnknown(PlayStage stage) =>
      _r.markStageUnknown(requestId, token, stage);

  void endAttempt(AttemptOutcome outcome, DiagnoseFailure failure) =>
      _r.endAttempt(requestId, token, outcome, failure: failure);

  void setRelayThroughput(ThroughputAvailability availability) =>
      _r.setRelayThroughput(requestId, token, availability);

  void firstFrameUnavailable() =>
      _r.markFirstFrameUnavailable(requestId, token);

  void freezeStartup() {
    if (startupSucceeded) return;
    startupSucceeded = true;
    _r.endAttempt(requestId, token, AttemptOutcome.success);
    _r.freezeStartup(requestId, success: true);
  }
}

class PlayerAudioOption {
  const PlayerAudioOption({
    required this.index,
    required this.codec,
    required this.channels,
    required this.language,
    required this.title,
  });

  /// 封装内的流索引（传给 fvp `setAudioTracks`）。
  final int index;
  final String codec;
  final int channels;
  final String language;
  final String title;
}

/// 桌面端从 fvp（libmdk）读到的媒体信息，供「详情」悬浮层显示。
class PlayerMediaStats {
  const PlayerMediaStats({
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.bitRate = 0,
    this.videoCodec = '',
    this.audioCodec = '',
    this.audioChannels = 0,
    this.format = '',
  });

  final int width;
  final int height;
  final double fps;

  /// 实时码率（bit/s），播放中由 libmdk 更新，用作「实时网速」。
  final int bitRate;
  final String videoCodec;
  final String audioCodec;
  final int audioChannels;
  final String format;
}

/// 进度条上的「已缓冲」条：从播放位置画到缓冲区末尾。
///
/// 与 Slider 的可见轨道对齐：轨道两端各内缩 overlay 半径（这里 12），
/// 否则缓冲条会比轨道宽出一截，看起来像错位。
class PlayerBufferedBarPainter extends CustomPainter {
  const PlayerBufferedBarPainter({
    required this.played,
    required this.buffered,
    required this.inset,
  });

  /// 已播放比例（0–1）。
  final double played;

  /// 已缓冲比例（0–1）。
  final double buffered;

  /// 轨道两端的缩进（= SliderTheme.overlayShape 的半径）。
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final track = size.width - inset * 2;
    if (track <= 0 || buffered <= played) return;
    final left = inset + track * played;
    final right = inset + track * buffered;
    final centerY = size.height / 2;
    final rect = Rect.fromLTRB(left, centerY - 1.5, right, centerY + 1.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(2)),
      Paint()..color = Colors.white.withValues(alpha: 0.45),
    );
  }

  @override
  bool shouldRepaint(covariant PlayerBufferedBarPainter oldDelegate) =>
      oldDelegate.played != played ||
      oldDelegate.buffered != buffered ||
      oldDelegate.inset != inset;
}

/// 直播时长哨兵判定：libmdk 对未知时长的直播会返回接近 Duration
/// 上限的时长，超过 24 小时即按直播处理（B6c 从 _detectLive 抽出，
/// fvp isLive() 优先的顺序仍留在播放页）。
bool playerLooksLiveByDuration(Duration duration) =>
    duration > const Duration(hours: 24);
