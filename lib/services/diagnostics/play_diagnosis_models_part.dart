part of 'play_diagnosis.dart';

// B3 拆分：枚举与模型层。
/// 单调时钟：返回单调递增的微秒数，不读系统时间。
typedef MonotonicClock = int Function();

final Stopwatch _defaultMonotonicStopwatch = Stopwatch()..start();

/// 默认单调时钟：用进程内经 Stopwatch 的单调计数，不读系统墙上时间，
/// 因此系统时间回拨/校时不会影响诊断耗时。
int _defaultClock() => _defaultMonotonicStopwatch.elapsedMicroseconds;

/// 播放形态。
enum PlayKind { vod, live }

/// 平台分区（未知保留 unknown）。
enum PlayPlatform { windows, android, ios, macos, linux, web, unknown }

/// 实际播放内核（未知保留 unknown）。
enum PlayKernel { fvpLibmdk, exoPlayer, mpvExternal, unknown }

/// 冷启动 / 热启动分组。
enum PlayStartKind { cold, warm, unknown }

/// 可观测阶段。
enum PlayStage {
  detail,
  link,
  resolve,
  relay,
  init,
  firstFrame,
  buffering,
  switchLine,
  retry,
  exit,
}

/// 阶段状态。
@visibleForTesting
enum StepState { notReached, unknown, completed, failed }

/// 用户播放请求的结果。
enum RequestOutcome { inProgress, success, failed, cancelled }

/// 单次线路尝试的结果。
enum AttemptOutcome { inProgress, success, failed, cancelled }

/// 固定失败分类（禁止异常字符串进入报告）。
enum DiagnoseFailure {
  none,
  authExpired,
  linkTimeout,
  linkFailed,
  parseFailed,
  relayFailed,
  upstreamForbidden,
  initTimeout,
  initFailed,
  formatError,
  playbackError,
  cancelled,
  unknown,
}

/// 吞吐可用性：区分「已测得」「直连无中继」「共享计数器无法归属」「未测量」。
enum ThroughputAvailability {
  measured,
  directNoRelay,
  unattributedSharedCounter,
  notMeasured,
}

/// 首帧观测可用性。
enum FirstFrameAvailability { observed, noRealEvent, unknown }

/// 固定建议代码（界面按代码映射固定中文文案，不携带自由文本）。
@visibleForTesting
enum AdviceCode {
  reloginAccount,
  retry,
  switchLine,
  switchSource,
  bypassRelay,
  waitOrCancel,
  checkFormatOrMpv,
  lowerQualityOrSwitchLine,
  nonActionable,
}

/// 绝对时间不进入报告；这里只保留相对请求开始的毫秒偏移。
class StageTiming {
  const StageTiming({required this.state, this.startOffsetMs, this.durationMs});

  final StepState state;
  final int? startOffsetMs;
  final int? durationMs;

  Map<String, dynamic> toJson() => {
    'state': state.name,
    if (startOffsetMs != null) 'startOffsetMs': startOffsetMs,
    if (durationMs != null) 'durationMs': durationMs,
  };
}

class AttemptReport {
  const AttemptReport({
    required this.index,
    required this.isRetry,
    required this.isSwitched,
    required this.outcome,
    required this.failure,
    required this.stages,
    required this.bufferingCount,
    required this.bufferingTotalMs,
    required this.throughput,
    required this.throughputBytesPerSecond,
    required this.mediaBitrateBps,
    required this.safeLineRef,
    this.startupMs,
    this.lineKey,
    this.sourceKey,
    this.bufferingObserved = false,
  });

  final int index;
  final bool isRetry;
  final bool isSwitched;
  final AttemptOutcome outcome;
  final DiagnoseFailure failure;
  final Map<String, StageTiming> stages;
  final int bufferingCount;
  final int bufferingTotalMs;
  final ThroughputAvailability throughput;
  final int? throughputBytesPerSecond;
  final int? mediaBitrateBps;

  /// 安全匿名线路引用（哈希前缀），不含站点/线路原始名称或地址。
  final String? safeLineRef;

  /// 该次尝试冻结的起播耗时（毫秒），与后续观看时长无关。
  final int? startupMs;

  /// 稳定线路/来源匿名聚合键（含成员、订阅、来源与稳定线路标识）。
  final String? lineKey;
  final String? sourceKey;

  /// 仅当退出/关页/中断结算后才为 true；仍在播放中为 false（不把未观测显示为未发生）。
  final bool bufferingObserved;

  Map<String, dynamic> toJson() => {
    'index': index,
    'isRetry': isRetry,
    'isSwitched': isSwitched,
    'outcome': outcome.name,
    'failure': failure.name,
    'stages': {
      for (final entry in stages.entries) entry.key: entry.value.toJson(),
    },
    'bufferingCount': bufferingCount,
    'bufferingTotalMs': bufferingTotalMs,
    'bufferingObserved': bufferingObserved,
    'throughput': {
      'availability': throughput.name,
      if (throughputBytesPerSecond != null)
        'bytesPerSecond': throughputBytesPerSecond,
    },
    'mediaBitrateBps': mediaBitrateBps,
    if (startupMs != null) 'startupMs': startupMs,
    if (safeLineRef != null) 'safeLineRef': safeLineRef,
    if (lineKey != null) 'lineKey': lineKey,
    if (sourceKey != null) 'sourceKey': sourceKey,
  };
}

/// 一次播放的脱敏诊断报告（固定字段白名单，可直接序列化为预览文本）。
class PlayDiagnosisReport {
  const PlayDiagnosisReport({
    required this.requestId,
    required this.kind,
    required this.platform,
    required this.kernel,
    required this.startKind,
    required this.ephemeral,
    required this.outcome,
    required this.failure,
    required this.elapsedMs,
    required this.stuckStage,
    required this.stuckElapsedMs,
    required this.suggestions,
    required this.stages,
    required this.attempts,
    required this.firstFrameAvailability,
    required this.bufferingCount,
    required this.bufferingTotalMs,
    required this.recorded,
    this.startupFrozen = false,
    this.startupElapsedMs,
    this.playbackObserved = false,
    this.playbackInterruption = DiagnoseFailure.none,
    this.playing = false,
    this.sourceFps,
    this.displayRefreshHz,
    this.performance,
    this.renderStats,
  });

  final String requestId;
  final PlayKind kind;
  final PlayPlatform platform;
  final PlayKernel kernel;
  final PlayStartKind startKind;
  final bool ephemeral;
  final RequestOutcome outcome;
  final DiagnoseFailure failure;

  /// 起播耗时（毫秒）：起播成功后冻结，不因后续观看/退出而延长。
  final int? elapsedMs;
  final PlayStage? stuckStage;
  final int? stuckElapsedMs;
  final List<AdviceCode> suggestions;

  /// 请求级阶段汇总（详情/取链/解析/中继/初始化/首帧）。
  final Map<String, StageTiming> stages;
  final List<AttemptReport> attempts;
  final FirstFrameAvailability firstFrameAvailability;
  final int bufferingCount;
  final int bufferingTotalMs;

  /// 是否进入历史/近期聚合；无痕/丢失或无痕会话为 false。
  final bool recorded;

  /// 是否已冻结起播结果。
  final bool startupFrozen;
  final int? startupElapsedMs;

  /// 播放观测：退出/关页/中断结算后为 true；仍在播放为 false。
  final bool playbackObserved;
  final DiagnoseFailure playbackInterruption;
  final bool playing;

  /// 片源标称帧率和屏幕刷新率，均不代表实际呈现帧率。（上游 a2a82a2）
  final double? sourceFps;
  final double? displayRefreshHz;
  final PlayPerformanceSample? performance;
  final WindowsRenderStats? renderStats;

  Map<String, dynamic> toJson() => {
    'schema': 'play-diagnosis/v1',
    'requestId': requestId,
    'kind': kind.name,
    'platform': platform.name,
    'kernel': kernel.name,
    'startKind': startKind.name,
    'ephemeral': ephemeral,
    'recorded': recorded,
    'outcome': outcome.name,
    'failure': failure.name,
    if (elapsedMs != null) 'elapsedMs': elapsedMs,
    'startupFrozen': startupFrozen,
    if (startupElapsedMs != null) 'startupElapsedMs': startupElapsedMs,
    if (stuckStage != null) 'stuckStage': stuckStage!.name,
    if (stuckElapsedMs != null) 'stuckElapsedMs': stuckElapsedMs,
    'suggestions': suggestions.map((e) => e.name).toList(),
    'stages': {
      for (final entry in stages.entries) entry.key: entry.value.toJson(),
    },
    'attempts': attempts.map((e) => e.toJson()).toList(),
    'firstFrame': firstFrameAvailability.name,
    if (sourceFps != null) 'sourceFps': sourceFps,
    if (displayRefreshHz != null) 'displayRefreshHz': displayRefreshHz,
    if (performance != null) 'performanceWindow': performance!.toJson(),
    if (renderStats != null) 'windowsRender': renderStats!.toJson(),
    'bufferingCount': bufferingCount,
    'bufferingTotalMs': bufferingTotalMs,
    'playbackObserved': playbackObserved,
    'playbackInterruption': playbackInterruption.name,
    'playing': playing,
  };
}

class RecentGroupStats {
  const RecentGroupStats({
    required this.samples,
    required this.success,
    required this.failed,
    required this.cancelled,
  });

  final int samples;
  final int success;
  final int failed;
  final int cancelled;

  Map<String, dynamic> toJson() => {
    'samples': samples,
    'success': success,
    'failed': failed,
    'cancelled': cancelled,
  };
}

/// 单条稳定线路的近期质量摘要（供 02C 选源排序使用）。
///
/// 取消样本单列且不进入 `samples` / 成功率分母；禁用统计与无痕不会归档。
class LineQualitySummary {
  const LineQualitySummary({
    required this.lineKey,
    required this.samples,
    required this.success,
    required this.failed,
    required this.cancelled,
    required this.bufferingEvents,
    required this.bufferingTotalMs,
    required this.recentFailureCount,
    this.avgStartupMs,
    this.lastFailure,
  });

  final String lineKey;

  /// 有效起播样本（成功 + 失败，取消不计入）。
  final int samples;
  final int success;
  final int failed;
  final int cancelled;
  final int? avgStartupMs;
  final int bufferingEvents;
  final int bufferingTotalMs;

  /// 最近 3 条样本中的失败数（偶发失败可恢复）。
  final int recentFailureCount;
  final DiagnoseFailure? lastFailure;

  double? get successRate => samples == 0 ? null : success / samples;

  Map<String, dynamic> toJson() => {
    'lineKey': lineKey,
    'samples': samples,
    'success': success,
    'failed': failed,
    'cancelled': cancelled,
    if (avgStartupMs != null) 'avgStartupMs': avgStartupMs,
    'bufferingEvents': bufferingEvents,
    'bufferingTotalMs': bufferingTotalMs,
    'recentFailureCount': recentFailureCount,
    if (lastFailure != null) 'lastFailure': lastFailure!.name,
  };
}

/// 本次运行内的近期线路统计（按成员隔离、容量有限）。
class RecentLineStats {
  const RecentLineStats({
    required this.scopeLabel,
    required this.capacity,
    required this.sampleCount,
    required this.successCount,
    required this.failureCount,
    required this.cancelledCount,
    this.avgLinkMs,
    this.avgInitMs,
    required this.bufferingEvents,
    required this.bufferingTotalMs,
    required this.byKind,
    required this.byPlatform,
    required this.byKernel,
    required this.byStartKind,
    this.requestSampleCount = 0,
    this.requestSuccessCount = 0,
    this.requestFailureCount = 0,
    this.requestCancelledCount = 0,
    this.playbackInterruptedCount = 0,
    this.observedPlaybackSamples = 0,
    this.unobservedPlaybackSamples = 0,
    this.avgStartupMs,
    this.bySource = const {},
    this.byLine = const {},
  });

  final String scopeLabel;
  final int capacity;

  /// 线路尝试样本（成功/失败/取消，取消不计成功率分母）。
  final int sampleCount;
  final int successCount;
  final int failureCount;
  final int cancelledCount;
  final int? avgLinkMs;
  final int? avgInitMs;
  final int bufferingEvents;
  final int bufferingTotalMs;
  final Map<String, RecentGroupStats> byKind;
  final Map<String, RecentGroupStats> byPlatform;
  final Map<String, RecentGroupStats> byKernel;
  final Map<String, RecentGroupStats> byStartKind;

  /// 用户请求样本（与线路尝试分开计数）。
  final int requestSampleCount;
  final int requestSuccessCount;
  final int requestFailureCount;
  final int requestCancelledCount;
  final int playbackInterruptedCount;
  final int observedPlaybackSamples;
  final int unobservedPlaybackSamples;
  final int? avgStartupMs;
  final Map<String, RecentGroupStats> bySource;
  final Map<String, LineQualitySummary> byLine;

  /// 取消不进入成功率分母；无有效样本时无法给出成功率。
  int get denominator => successCount + failureCount;
  double? get successRate =>
      denominator == 0 ? null : successCount / denominator;

  int get requestDenominator => requestSuccessCount + requestFailureCount;
  double? get requestSuccessRate =>
      requestDenominator == 0 ? null : requestSuccessCount / requestDenominator;

  Map<String, dynamic> toJson() => {
    'scope': scopeLabel,
    'capacity': capacity,
    'samples': sampleCount,
    'success': successCount,
    'failed': failureCount,
    'cancelled': cancelledCount,
    if (avgLinkMs != null) 'avgLinkMs': avgLinkMs,
    if (avgInitMs != null) 'avgInitMs': avgInitMs,
    'bufferingEvents': bufferingEvents,
    'bufferingTotalMs': bufferingTotalMs,
    'requestSamples': requestSampleCount,
    'requestSuccess': requestSuccessCount,
    'requestFailed': requestFailureCount,
    'requestCancelled': requestCancelledCount,
    'playbackInterrupted': playbackInterruptedCount,
    'observedPlaybackSamples': observedPlaybackSamples,
    'unobservedPlaybackSamples': unobservedPlaybackSamples,
    if (avgStartupMs != null) 'avgStartupMs': avgStartupMs,
    'byKind': {for (final e in byKind.entries) e.key: e.value.toJson()},
    'byPlatform': {for (final e in byPlatform.entries) e.key: e.value.toJson()},
    'byKernel': {for (final e in byKernel.entries) e.key: e.value.toJson()},
    'byStartKind': {
      for (final e in byStartKind.entries) e.key: e.value.toJson(),
    },
    'bySource': {for (final e in bySource.entries) e.key: e.value.toJson()},
    'byLine': {for (final e in byLine.entries) e.key: e.value.toJson()},
  };
}

/// 一次已结束线路尝试的聚合样本（只含枚举、相对耗时与安全引用）。
class RecentAttemptSample {
  const RecentAttemptSample({
    required this.kind,
    required this.platform,
    required this.kernel,
    required this.startKind,
    required this.outcome,
    required this.failure,
    this.linkMs,
    this.initMs,
    this.bufferingCount = 0,
    this.bufferingTotalMs = 0,
    this.startupMs,
    this.lineKey,
    this.sourceKey,
    this.bufferingObserved = false,
  });

  final PlayKind kind;
  final PlayPlatform platform;
  final PlayKernel kernel;
  final PlayStartKind startKind;
  final AttemptOutcome outcome;
  final DiagnoseFailure failure;
  final int? linkMs;
  final int? initMs;
  final int bufferingCount;
  final int bufferingTotalMs;
  final int? startupMs;
  final String? lineKey;
  final String? sourceKey;
  final bool bufferingObserved;
}

/// 一次用户播放请求的聚合样本（起播结果与播放中观测分开）。
class RecentRequestSample {
  const RecentRequestSample({
    required this.kind,
    required this.platform,
    required this.kernel,
    required this.startKind,
    required this.outcome,
    required this.failure,
    this.startupMs,
    this.playbackObserved = false,
    this.interrupted = false,
    this.interruptionFailure = DiagnoseFailure.none,
    this.bufferingCount = 0,
    this.bufferingTotalMs = 0,
  });

  final PlayKind kind;
  final PlayPlatform platform;
  final PlayKernel kernel;
  final PlayStartKind startKind;
  final RequestOutcome outcome;
  final DiagnoseFailure failure;
  final int? startupMs;
  final bool playbackObserved;
  final bool interrupted;
  final DiagnoseFailure interruptionFailure;
  final int bufferingCount;
  final int bufferingTotalMs;
}

/// 尝试句柄：带代次，用于拒绝迟到回调。
class PlayAttemptToken {
  const PlayAttemptToken._(this.requestId, this.attemptId, this.generation);

  final int requestId;
  final int attemptId;
  final int generation;

  @override
  bool operator ==(Object other) =>
      other is PlayAttemptToken &&
      other.requestId == requestId &&
      other.attemptId == attemptId &&
      other.generation == generation;

  @override
  int get hashCode => Object.hash(requestId, attemptId, generation);
}

class _StageRecord {
  StepState state = StepState.notReached;
  int? startUs;
  int? endUs;
  bool failed = false;
}

class _AttemptRecord {
  _AttemptRecord({
    required this.token,
    required this.index,
    required this.isRetry,
    required this.isSwitched,
    required this.lineSafeRef,
    required this.lineKey,
    required this.sourceKey,
    required this.startUs,
  });

  final PlayAttemptToken token;
  final int index;
  final bool isRetry;
  final bool isSwitched;
  final String? lineSafeRef;
  final String? lineKey;
  final String? sourceKey;
  final int startUs;
  int? endUs;
  final Map<PlayStage, _StageRecord> stages = {
    PlayStage.detail: _StageRecord(),
    PlayStage.link: _StageRecord(),
    PlayStage.resolve: _StageRecord(),
    PlayStage.relay: _StageRecord(),
    PlayStage.init: _StageRecord(),
    PlayStage.firstFrame: _StageRecord(),
  };
  AttemptOutcome outcome = AttemptOutcome.inProgress;
  DiagnoseFailure failure = DiagnoseFailure.none;
  bool ended = false;
  int bufferingCount = 0;
  int bufferingTotalMs = 0;
  int? bufferingStartUs;
  ThroughputAvailability throughput = ThroughputAvailability.notMeasured;
  int? throughputBytesPerSecond;
  int? mediaBitrateBps;

  int? get startupMs {
    final end = endUs;
    if (end == null) return null;
    final diff = end - startUs;
    return diff < 0 ? 0 : (diff / 1000).round();
  }
}

class _RequestRecord {
  _RequestRecord({
    required this.id,
    required this.publicId,
    required this.kind,
    required this.platform,
    required this.kernel,
    required this.startKind,
    required this.ephemeral,
    required this.memberKey,
    required this.startUs,
  });

  final int id;
  final String publicId;
  final PlayKind kind;
  final PlayPlatform platform;
  final PlayKernel kernel;
  final PlayStartKind startKind;
  final bool ephemeral;
  final String memberKey;
  final int startUs;
  final List<_AttemptRecord> attempts = [];
  int generation = 0;
  RequestOutcome outcome = RequestOutcome.inProgress;
  DiagnoseFailure failure = DiagnoseFailure.none;
  bool startupFrozen = false;
  RequestOutcome startupOutcome = RequestOutcome.inProgress;
  int? startupElapsedMs;
  bool closed = false;
  bool archived = false;
  bool playbackObserved = false;
  DiagnoseFailure playbackInterruption = DiagnoseFailure.none;
  bool playing = false;
  int? endUs;
  _AttemptRecord? latestAttempt;
  int bufferingCount = 0;
  int bufferingTotalMs = 0;
  int? bufferingStartUs;
  FirstFrameAvailability firstFrameAvailability =
      FirstFrameAvailability.unknown;
  int? mediaBitrateBps;
  double? sourceFps;
  double? displayRefreshHz;
  PlayPerformanceSample? performance;
  WindowsRenderStats? renderStats;
}
