part of 'play_diagnosis.dart';

// B3 拆分：采集器（Recorder）。
class PlayDiagnosisRecorder {
  PlayDiagnosisRecorder({
    MonotonicClock? clock,
    int maxRecentAttempts = 50,
    this.statisticsEnabled = true,
  }) : _clock = clock ?? _defaultClock,
       _maxRecentAttempts = maxRecentAttempts.clamp(1, 500);

  /// 全局实例；测试可替换后恢复。
  static PlayDiagnosisRecorder instance = PlayDiagnosisRecorder();

  static const String scopeLabel = '当前窗口本次运行';

  final MonotonicClock _clock;
  int _maxRecentAttempts;
  int get maxRecentAttempts => _maxRecentAttempts;
  set maxRecentAttempts(int value) {
    _maxRecentAttempts = value.clamp(1, 500);
    for (final list in _recentByMember.values) {
      while (list.length > _maxRecentAttempts) {
        list.removeAt(0);
      }
    }
    for (final list in _recentRequestsByMember.values) {
      while (list.length > _maxRecentAttempts) {
        list.removeAt(0);
      }
    }
  }

  /// 禁用后不归档任何统计样本（仍可查看当前即时诊断），不污染排序。
  bool statisticsEnabled;

  void setStatisticsEnabled(bool enabled) => statisticsEnabled = enabled;

  final Map<int, _RequestRecord> _requests = {};
  final Map<String, List<RecentAttemptSample>> _recentByMember = {};
  final Map<String, List<RecentRequestSample>> _recentRequestsByMember = {};
  final Map<String, int> _activeByMember = {};
  final Map<String, int> _lastByMember = {};
  int _nextRequestId = 0;
  int _nextPublicId = 0;

  int _nowUs() => _clock();

  /// 账号登录失效 / 取链超时等分类仅由调用方给定的固定枚举决定。
  static DiagnoseFailure classifyFailure({
    int? upstreamStatus,
    String? kind,
    String? message,
    bool timedOut = false,
  }) {
    // 中继实测的上游状态优先于异常文案猜测（上游 a2a82a2）。
    if (upstreamStatus == 403) return DiagnoseFailure.upstreamForbidden;
    if (upstreamStatus == 401) return DiagnoseFailure.authExpired;
    if (upstreamStatus != null && upstreamStatus >= 400) {
      return DiagnoseFailure.linkFailed;
    }
    final text = (message ?? '').toLowerCase();
    if (text.contains('登录') ||
        text.contains('cookie') ||
        text.contains('未授权') ||
        text.contains('unauthorized') ||
        text.contains('auth')) {
      return DiagnoseFailure.authExpired;
    }
    if (timedOut) {
      return kind == 'init'
          ? DiagnoseFailure.initTimeout
          : DiagnoseFailure.linkTimeout;
    }
    if (kind == 'parse') return DiagnoseFailure.parseFailed;
    if (kind == 'relay') return DiagnoseFailure.relayFailed;
    if (kind == 'format' || text.contains('unsupported media')) {
      return DiagnoseFailure.formatError;
    }
    if (kind == 'link') return DiagnoseFailure.linkFailed;
    if (kind == 'init') return DiagnoseFailure.initFailed;
    if (kind == 'playback') return DiagnoseFailure.playbackError;
    return DiagnoseFailure.unknown;
  }

  static String safeLineRef(String raw) {
    final digest = sha256.convert(utf8.encode(raw)).toString();
    return 'line-${digest.substring(0, 10)}';
  }

  static String _stableKey(String prefix, String raw) {
    final digest = sha256.convert(utf8.encode(raw)).toString();
    return '$prefix-${digest.substring(0, 16)}';
  }

  /// 与播放器采集一致的稳定线路/来源匿名键（供排序、屏蔽与统计对齐）。
  static String stableLineKey(String lineIdentity) =>
      _stableKey('ln', lineIdentity);
  static String stableSourceKey(String sourceIdentity) =>
      _stableKey('src', sourceIdentity);

  /// 开始一次用户播放请求（同一成员的新请求会取消该成员上一进行中请求，
  /// 不影响其它成员的请求与报告）。
  int beginRequest({
    required PlayKind kind,
    required PlayPlatform platform,
    required PlayKernel kernel,
    required PlayStartKind startKind,
    bool ephemeral = false,
    String memberKey = 'default',
  }) {
    final previousId = _activeByMember[memberKey];
    if (previousId != null) {
      final previous = _requests[previousId];
      if (previous != null && !previous.closed && !previous.archived) {
        if (previous.startupFrozen &&
            previous.startupOutcome == RequestOutcome.success) {
          _closeRequest(previous);
        } else {
          _finishCancelled(previous);
        }
      }
    }
    final id = ++_nextRequestId;
    final record = _RequestRecord(
      id: id,
      publicId: 'req-${++_nextPublicId}',
      kind: kind,
      platform: platform,
      kernel: kernel,
      startKind: startKind,
      ephemeral: ephemeral,
      memberKey: memberKey,
      startUs: _nowUs(),
    );
    _requests[id] = record;
    _activeByMember[memberKey] = id;
    _lastByMember[memberKey] = id;
    // 保留最近 16 个请求；活跃/最后展示的请求不淘汰。
    final removable = _requests.keys
        .where(
          (key) =>
              !_activeByMember.containsValue(key) &&
              !_lastByMember.containsValue(key),
        )
        .toList();
    while (_requests.length > 16 && removable.isNotEmpty) {
      _requests.remove(removable.removeAt(0));
    }
    return id;
  }

  int? get activeRequestId => _activeByMember['default'];

  int? activeRequestIdFor(String memberKey) => _activeByMember[memberKey];

  bool isRequestOpen(int requestId) {
    final r = _requests[requestId];
    return r != null &&
        !r.closed &&
        !r.archived &&
        !r.startupFrozen &&
        r.outcome == RequestOutcome.inProgress;
  }

  /// 开始一次线路尝试。旧/已冻结/已关闭请求返回 null（迟到调用直接忽略）。
  PlayAttemptToken? beginAttempt(
    int requestId, {
    bool isRetry = false,
    bool isSwitched = false,
    String? lineRef,
    String? lineIdentity,
    String? sourceIdentity,
  }) {
    final request = _requests[requestId];
    if (request == null) return null;
    if (request.closed ||
        request.startupFrozen ||
        request.outcome != RequestOutcome.inProgress) {
      return null;
    }
    final identity = (lineIdentity ?? lineRef ?? '').trim();
    final attemptId = request.attempts.length + 1;
    final token = PlayAttemptToken._(
      requestId,
      attemptId,
      ++request.generation,
    );
    final attempt = _AttemptRecord(
      token: token,
      index: attemptId - 1,
      isRetry: isRetry,
      isSwitched: isSwitched,
      lineSafeRef: identity.isEmpty ? null : safeLineRef(identity),
      lineKey: identity.isEmpty ? null : _stableKey('ln', identity),
      sourceKey: sourceIdentity == null || sourceIdentity.trim().isEmpty
          ? null
          : _stableKey('src', sourceIdentity),
      startUs: _nowUs(),
    );
    request.attempts.add(attempt);
    request.latestAttempt = attempt;
    request.renderStats = null;
    return token;
  }

  _AttemptRecord? _attemptOf(int requestId, PlayAttemptToken token) {
    final request = _requests[requestId];
    if (request == null) return null;
    if (token.requestId != requestId) return null;
    if (token.generation != request.generation) return null;
    if (request.latestAttempt?.token != token) return null;
    final attempt = request.latestAttempt;
    if (attempt == null || attempt.ended) return null;
    if (request.startupFrozen || request.closed) return null;
    return attempt;
  }

  void markStageStart(int requestId, PlayAttemptToken token, PlayStage stage) {
    final attempt = _attemptOf(requestId, token);
    if (attempt == null) return;
    final record = attempt.stages[stage];
    if (record == null) return;
    if (record.state == StepState.completed ||
        record.state == StepState.failed) {
      return;
    }
    record.startUs ??= _nowUs();
  }

  void markStageEnd(
    int requestId,
    PlayAttemptToken token,
    PlayStage stage, {
    bool failed = false,
  }) {
    final attempt = _attemptOf(requestId, token);
    if (attempt == null) return;
    final record = attempt.stages[stage];
    if (record == null) return;
    if (record.state == StepState.failed) return;
    final now = _nowUs();
    record.startUs ??= now;
    record.endUs = now;
    record.state = failed ? StepState.failed : StepState.completed;
    record.failed = failed;
  }

  /// 已在进入播放器前完成的阶段：没有开始时间，只能标未知。
  void markStageUnknown(
    int requestId,
    PlayAttemptToken token,
    PlayStage stage,
  ) {
    final attempt = _attemptOf(requestId, token);
    if (attempt == null) return;
    final record = attempt.stages[stage];
    if (record == null) return;
    if (record.startUs != null || record.endUs != null) return;
    record.state = StepState.unknown;
  }

  /// 实时吞吐与共享计数器/直连分开。只有 attributed=true 才写入实测值。
  void setRelayThroughput(
    int requestId,
    PlayAttemptToken token,
    ThroughputAvailability availability, {
    int? bytesPerSecond,
  }) {
    final attempt = _attemptOf(requestId, token);
    if (attempt == null) return;
    if (availability == ThroughputAvailability.measured &&
        (bytesPerSecond == null || bytesPerSecond <= 0)) {
      attempt.throughput = ThroughputAvailability.unattributedSharedCounter;
      attempt.throughputBytesPerSecond = null;
      return;
    }
    attempt.throughput = availability;
    attempt.throughputBytesPerSecond =
        availability == ThroughputAvailability.measured ? bytesPerSecond : null;
  }

  /// 媒体标称码率单独记录，绝不作为吞吐展示。
  void setMediaBitrate(int requestId, int? bps) {
    final request = _requests[requestId];
    if (request == null) return;
    if (bps == null || bps <= 0) {
      request.mediaBitrateBps = null;
      return;
    }
    request.mediaBitrateBps = bps;
    final attempt = request.latestAttempt;
    if (attempt != null) attempt.mediaBitrateBps = bps;
  }

  void recordPerformance(int requestId, PlayPerformanceSample sample) {
    final request = _requests[requestId];
    if (request == null || request.ephemeral || !request.playing) return;
    // 导出时保留最近一次异常窗口，避免打开诊断前已恢复而丢失线索。
    if (sample.notable || request.performance?.notable != true) {
      request.performance = sample;
    }
  }

  void recordWindowsRender(int requestId, WindowsRenderStats stats) {
    final request = _requests[requestId];
    if (request == null || request.ephemeral || !request.playing) return;
    request.renderStats = stats;
  }

  void setPlaybackRates(
    int requestId, {
    required double? sourceFps,
    required double displayRefreshHz,
  }) {
    final request = _requests[requestId];
    if (request == null || request.ephemeral || !request.playing) return;
    double? valid(double? rate) =>
        rate != null && rate.isFinite && rate > 0 ? rate : null;
    request.sourceFps = valid(sourceFps);
    request.displayRefreshHz = valid(displayRefreshHz);
  }

  /// 真实首帧事件；没有该事件时不要调用。
  void markFirstFrame(int requestId, PlayAttemptToken token) {
    final attempt = _attemptOf(requestId, token);
    if (attempt == null) return;
    final record = attempt.stages[PlayStage.firstFrame];
    if (record == null) return;
    if (record.state == StepState.completed) return;
    record.startUs ??= _nowUs();
    record.endUs = _nowUs();
    record.state = StepState.completed;
    _requests[requestId]!.firstFrameAvailability =
        FirstFrameAvailability.observed;
  }

  /// 标记「没有真实首帧事件，但初始化已完成」。
  void markFirstFrameUnavailable(int requestId, PlayAttemptToken token) {
    final request = _requests[requestId];
    if (request == null) return;
    final attempt = _attemptOf(requestId, token);
    if (attempt == null) return;
    final record = attempt.stages[PlayStage.firstFrame];
    if (record == null) return;
    if (record.state == StepState.completed) return;
    record.state = StepState.unknown;
    if (request.firstFrameAvailability != FirstFrameAvailability.observed) {
      request.firstFrameAvailability = FirstFrameAvailability.noRealEvent;
    }
  }

  /// 冻结起播结果与起播耗时；成功后可继续观测播放中缓冲、中断与退出。
  void freezeStartup(int requestId, {bool success = true}) {
    final request = _requests[requestId];
    if (request == null || request.startupFrozen) return;
    request.startupFrozen = true;
    request.startupElapsedMs = _elapsedSince(request.startUs);
    if (success) {
      request.startupOutcome = RequestOutcome.success;
      request.outcome = RequestOutcome.success;
      request.failure = DiagnoseFailure.none;
      request.playing = true;
    } else {
      request.startupOutcome = RequestOutcome.failed;
    }
  }

  /// 播放中中断（内核报错等）：起播结果保持成功，单独记录中断原因并归档一次。
  void notePlaybackFailure(
    int requestId, {
    DiagnoseFailure failure = DiagnoseFailure.playbackError,
  }) {
    final request = _requests[requestId];
    if (request == null || request.closed) return;
    if (!request.startupFrozen ||
        request.startupOutcome != RequestOutcome.success) {
      return;
    }
    request.playing = false;
    if (request.playbackInterruption == DiagnoseFailure.none) {
      request.playbackInterruption = failure == DiagnoseFailure.none
          ? DiagnoseFailure.playbackError
          : failure;
    }
    request.playbackObserved = true;
    _closeRequest(request);
  }

  /// 播放中缓冲开始：起播等待、暂停、拖动、退出都不计入。
  void markBufferingStart(
    int requestId, {
    bool userPaused = false,
    bool seeking = false,
    bool exiting = false,
    bool started = true,
  }) {
    final request = _requests[requestId];
    if (request == null || request.closed) return;
    if (!request.startupFrozen ||
        request.startupOutcome != RequestOutcome.success) {
      return;
    }
    if (!started || userPaused || seeking || exiting) return;
    if (request.bufferingStartUs != null) return;
    request.bufferingStartUs = _nowUs();
    final attempt = request.latestAttempt;
    if (attempt != null) attempt.bufferingStartUs ??= _nowUs();
  }

  void markBufferingEnd(int requestId) {
    final request = _requests[requestId];
    if (request == null || request.closed) return;
    final now = _nowUs();
    final startedAt = request.bufferingStartUs;
    if (startedAt != null) {
      request.bufferingCount++;
      request.bufferingTotalMs += _msBetween(startedAt, now);
      request.bufferingStartUs = null;
    }
    final attempt = request.latestAttempt;
    if (attempt != null) {
      final attemptStart = attempt.bufferingStartUs;
      if (attemptStart != null) {
        attempt.bufferingCount++;
        attempt.bufferingTotalMs += _msBetween(attemptStart, now);
        attempt.bufferingStartUs = null;
      }
    }
  }

  /// 结束一次线路尝试。一次尝试只结束一次；迟到/旧代次回调被忽略。
  void endAttempt(
    int requestId,
    PlayAttemptToken token,
    AttemptOutcome outcome, {
    DiagnoseFailure failure = DiagnoseFailure.none,
  }) {
    final attempt = _attemptOf(requestId, token);
    if (attempt == null) return;
    if (attempt.outcome != AttemptOutcome.inProgress) return;
    attempt.outcome = outcome;
    attempt.failure = outcome == AttemptOutcome.failed
        ? (failure == DiagnoseFailure.none ? DiagnoseFailure.unknown : failure)
        : DiagnoseFailure.none;
    attempt.ended = true;
    attempt.endUs = _nowUs();
    if (attempt.bufferingStartUs != null) {
      attempt.bufferingTotalMs += _msBetween(
        attempt.bufferingStartUs!,
        _nowUs(),
      );
      attempt.bufferingCount++;
      attempt.bufferingStartUs = null;
    }
    if (outcome == AttemptOutcome.failed) {
      for (final entry in attempt.stages.entries) {
        if (entry.value.state == StepState.failed) {
          entry.value.startUs ??= _nowUs();
          entry.value.endUs ??= _nowUs();
        }
      }
    }
  }

  /// 结束用户请求（起播阶段成功/失败/取消的收口）。成功后会冻结起播并归档。
  void endRequest(
    int requestId, {
    RequestOutcome? outcome,
    DiagnoseFailure failure = DiagnoseFailure.none,
  }) {
    final request = _requests[requestId];
    if (request == null || request.closed || request.archived) return;
    final attempts = request.attempts;
    if (outcome == null) {
      if (request.startupFrozen &&
          request.startupOutcome == RequestOutcome.success) {
        outcome = RequestOutcome.success;
      } else if (attempts.any((a) => a.outcome == AttemptOutcome.success)) {
        outcome = RequestOutcome.success;
      } else if (attempts.isNotEmpty &&
          attempts.every((a) => a.outcome == AttemptOutcome.cancelled)) {
        outcome = RequestOutcome.cancelled;
      } else {
        outcome = RequestOutcome.failed;
      }
    }
    if (outcome == RequestOutcome.success) {
      if (attempts.isNotEmpty) {
        final last = attempts.last;
        if (last.outcome == AttemptOutcome.inProgress) {
          endAttempt(requestId, last.token, AttemptOutcome.success);
        }
      }
      freezeStartup(requestId, success: true);
      _closeRequest(request, onExit: false);
      return;
    }
    // 失败 / 取消：先收口未结束尝试。
    if (attempts.isNotEmpty) {
      final last = attempts.last;
      if (last.outcome == AttemptOutcome.inProgress) {
        final endOutcome = outcome == RequestOutcome.cancelled
            ? AttemptOutcome.cancelled
            : AttemptOutcome.failed;
        final codeFailure = outcome == RequestOutcome.cancelled
            ? DiagnoseFailure.cancelled
            : (failure == DiagnoseFailure.none
                  ? DiagnoseFailure.unknown
                  : failure);
        endAttempt(requestId, last.token, endOutcome, failure: codeFailure);
      }
    }
    if (!request.startupFrozen) {
      request.startupFrozen = true;
      request.startupOutcome = outcome;
      request.startupElapsedMs = _elapsedSince(request.startUs);
    }
    request.outcome = outcome;
    request.failure = outcome == RequestOutcome.failed
        ? (failure == DiagnoseFailure.none ? DiagnoseFailure.unknown : failure)
        : DiagnoseFailure.none;
    request.playing = false;
    request.playbackObserved = false;
    _closeRequest(request);
  }

  /// 播放退出/关页：成功起播的请求结算一次（保留起播结果与播放观测）。
  void closePlayback(
    int requestId, {
    DiagnoseFailure interruption = DiagnoseFailure.none,
  }) {
    final request = _requests[requestId];
    if (request == null || request.closed || request.archived) return;
    if (!request.startupFrozen ||
        request.startupOutcome != RequestOutcome.success) {
      endRequest(requestId, outcome: RequestOutcome.cancelled);
      return;
    }
    if (interruption != DiagnoseFailure.none &&
        request.playbackInterruption == DiagnoseFailure.none) {
      request.playbackInterruption = interruption;
    }
    request.playing = false;
    request.playbackObserved = true;
    _closeRequest(request, onExit: true);
  }

  void _finishCancelled(_RequestRecord request) {
    for (final attempt in request.attempts) {
      if (!attempt.ended) {
        attempt.outcome = AttemptOutcome.cancelled;
        attempt.failure = DiagnoseFailure.cancelled;
        attempt.ended = true;
        attempt.endUs = _nowUs();
      }
    }
    if (!request.startupFrozen) {
      request.startupFrozen = true;
      request.startupOutcome = RequestOutcome.cancelled;
      request.startupElapsedMs = _elapsedSince(request.startUs);
    }
    request.outcome = RequestOutcome.cancelled;
    request.failure = DiagnoseFailure.none;
    request.playing = false;
    _closeRequest(request);
  }

  void _closeRequest(_RequestRecord request, {bool onExit = false}) {
    if (request.archived) return;
    final now = _nowUs();
    request.closed = true;
    request.endUs = now;
    if (!request.startupFrozen) {
      request.startupFrozen = true;
      request.startupOutcome = request.outcome;
      request.startupElapsedMs = _elapsedSince(request.startUs);
    }
    if (request.startupOutcome == RequestOutcome.success) {
      // 结算当前缓冲并标记观测完成（退出或中断）；仍在播放时不会走到这里。
      request.playbackObserved = true;
    }
    if (request.bufferingStartUs != null) {
      request.bufferingTotalMs += _msBetween(request.bufferingStartUs!, now);
      request.bufferingCount++;
      request.bufferingStartUs = null;
    }
    final latest = request.latestAttempt;
    if (latest != null && !latest.ended) {
      latest.outcome = request.startupOutcome == RequestOutcome.cancelled
          ? AttemptOutcome.cancelled
          : (request.startupOutcome == RequestOutcome.success
                ? AttemptOutcome.success
                : AttemptOutcome.failed);
      latest.ended = true;
      latest.endUs = now;
    }
    if (latest != null && latest.bufferingStartUs != null) {
      latest.bufferingTotalMs += _msBetween(latest.bufferingStartUs!, now);
      latest.bufferingCount++;
      latest.bufferingStartUs = null;
    }
    for (final attempt in request.attempts) {
      if (!attempt.ended) {
        attempt.outcome = AttemptOutcome.cancelled;
        attempt.failure = DiagnoseFailure.cancelled;
        attempt.ended = true;
        attempt.endUs = now;
      }
    }
    if (request.archived || request.ephemeral || !statisticsEnabled) {
      request.archived = true;
      _cleanupActive(request);
      return;
    }
    request.archived = true;
    final list = _recentByMember.putIfAbsent(request.memberKey, () => []);
    for (final attempt in request.attempts) {
      list.add(
        RecentAttemptSample(
          kind: request.kind,
          platform: request.platform,
          kernel: request.kernel,
          startKind: request.startKind,
          outcome: attempt.outcome,
          failure: attempt.failure,
          linkMs: _durationMs(attempt.stages[PlayStage.link]),
          initMs: _durationMs(attempt.stages[PlayStage.init]),
          bufferingCount: attempt == latest ? attempt.bufferingCount : 0,
          bufferingTotalMs: attempt == latest ? attempt.bufferingTotalMs : 0,
          startupMs: attempt.startupMs ?? request.startupElapsedMs,
          lineKey: attempt.lineKey,
          sourceKey: attempt.sourceKey,
          bufferingObserved: attempt == latest
              ? request.playbackObserved
              : true,
        ),
      );
    }
    while (list.length > _maxRecentAttempts) {
      list.removeAt(0);
    }
    final reqList = _recentRequestsByMember.putIfAbsent(
      request.memberKey,
      () => [],
    );
    reqList.add(
      RecentRequestSample(
        kind: request.kind,
        platform: request.platform,
        kernel: request.kernel,
        startKind: request.startKind,
        outcome: request.outcome,
        failure: request.failure,
        startupMs: request.startupElapsedMs,
        playbackObserved: request.playbackObserved,
        interrupted: request.playbackInterruption != DiagnoseFailure.none,
        interruptionFailure: request.playbackInterruption,
        bufferingCount: request.bufferingCount,
        bufferingTotalMs: request.bufferingTotalMs,
      ),
    );
    while (reqList.length > _maxRecentAttempts) {
      reqList.removeAt(0);
    }
    _cleanupActive(request);
  }

  void _cleanupActive(_RequestRecord request) {
    if (_activeByMember[request.memberKey] == request.id) {
      _activeByMember.remove(request.memberKey);
    }
  }

  int _elapsedSince(int startUs) {
    final diff = _nowUs() - startUs;
    return diff < 0 ? 0 : (diff / 1000).round();
  }

  int _msBetween(int startUs, int endUs) {
    final diff = endUs - startUs;
    return diff < 0 ? 0 : (diff / 1000).round();
  }

  int? _durationMs(_StageRecord? record) {
    if (record == null) return null;
    if (record.startUs == null || record.endUs == null) return null;
    return _msBetween(record.startUs!, record.endUs!);
  }

  PlayDiagnosisReport? report(int requestId) {
    final request = _requests[requestId];
    if (request == null) return null;
    return _buildReport(request);
  }

  /// 指定成员最近一次请求（活跃或已归档）的诊断报告；B 成员不读 A 的报告。
  PlayDiagnosisReport? reportForMember(String memberKey) {
    final id = _lastByMember[memberKey];
    if (id == null) return null;
    final request = _requests[id];
    if (request == null) return null;
    return _buildReport(request);
  }

  PlayDiagnosisReport? get currentReport => reportForMember('default');

  /// 无痕即时提示：不生成可复制报告正文。
  PlayDiagnosisReport? get currentReportForDisplay => currentReport;

  PlayDiagnosisReport _buildReport(_RequestRecord request) {
    final nowUs = _nowUs();
    final elapsedMs = request.startupFrozen
        ? (request.startupElapsedMs ?? _elapsedSince(request.startUs))
        : _elapsedSince(request.startUs);
    final stageMap = <String, StageTiming>{};
    for (final stage in const [
      PlayStage.detail,
      PlayStage.link,
      PlayStage.resolve,
      PlayStage.relay,
      PlayStage.init,
      PlayStage.firstFrame,
    ]) {
      _StageRecord? source;
      source = request.attempts.isEmpty
          ? null
          : request.attempts.last.stages[stage];
      if (source == null) {
        stageMap[stage.name] = const StageTiming(state: StepState.notReached);
        continue;
      }
      int? startOffset;
      int? duration;
      if (source.startUs != null) {
        startOffset = _msBetween(request.startUs, source.startUs!);
        final end = source.endUs ?? nowUs;
        duration = _msBetween(source.startUs!, end);
      }
      var state = source.state;
      if (!request.startupFrozen &&
          source.startUs != null &&
          source.endUs == null &&
          state == StepState.completed) {
        state = StepState.unknown;
      }
      stageMap[stage.name] = StageTiming(
        state: state,
        startOffsetMs: startOffset,
        durationMs: duration,
      );
    }

    final attemptReports = <AttemptReport>[];
    for (final attempt in request.attempts) {
      final stages = <String, StageTiming>{};
      for (final stage in const [
        PlayStage.detail,
        PlayStage.link,
        PlayStage.resolve,
        PlayStage.relay,
        PlayStage.init,
        PlayStage.firstFrame,
      ]) {
        final record = attempt.stages[stage];
        if (record == null) continue;
        final startOffset = record.startUs == null
            ? null
            : _msBetween(request.startUs, record.startUs!);
        final end = record.endUs;
        final duration = record.startUs == null || end == null
            ? null
            : _msBetween(record.startUs!, end);
        stages[stage.name] = StageTiming(
          state: record.state,
          startOffsetMs: startOffset,
          durationMs: duration,
        );
      }
      var buffering = attempt.bufferingCount;
      var bufferingMs = attempt.bufferingTotalMs;
      if (attempt.bufferingStartUs != null && !request.closed) {
        bufferingMs += _msBetween(attempt.bufferingStartUs!, nowUs);
      }
      final isLatest = attempt == request.latestAttempt;
      attemptReports.add(
        AttemptReport(
          index: attempt.index,
          isRetry: attempt.isRetry,
          isSwitched: attempt.isSwitched,
          outcome: attempt.outcome,
          failure: attempt.failure,
          stages: stages,
          bufferingCount: buffering,
          bufferingTotalMs: bufferingMs,
          throughput: attempt.throughput,
          throughputBytesPerSecond: attempt.throughputBytesPerSecond,
          mediaBitrateBps: attempt.mediaBitrateBps ?? request.mediaBitrateBps,
          safeLineRef: attempt.lineSafeRef,
          startupMs: attempt.ended ? attempt.startupMs : null,
          lineKey: attempt.lineKey,
          sourceKey: attempt.sourceKey,
          bufferingObserved:
              attempt.outcome == AttemptOutcome.success && isLatest
              ? request.playbackObserved
              : true,
        ),
      );
    }

    var bufferingCount = request.bufferingCount;
    var bufferingMs = request.bufferingTotalMs;
    if (request.bufferingStartUs != null && !request.closed) {
      bufferingMs += _msBetween(request.bufferingStartUs!, nowUs);
    }

    final effectiveOutcome = request.outcome;
    final startupSucceeded =
        request.startupFrozen &&
        request.startupOutcome == RequestOutcome.success;
    PlayStage? stuckStage;
    int? stuckElapsedMs;
    if (effectiveOutcome == RequestOutcome.failed && !startupSucceeded) {
      stuckStage = _failedStageOf(request);
      stuckElapsedMs = elapsedMs;
    } else if (effectiveOutcome == RequestOutcome.inProgress) {
      stuckStage = _pendingStageOf(request);
      stuckElapsedMs = elapsedMs;
    }
    final failureCode = effectiveOutcome == RequestOutcome.failed
        ? request.failure
        : (effectiveOutcome == RequestOutcome.cancelled
              ? DiagnoseFailure.cancelled
              : DiagnoseFailure.none);
    final adviceFailure = startupSucceeded
        ? (request.playbackInterruption == DiagnoseFailure.none
              ? DiagnoseFailure.none
              : request.playbackInterruption)
        : failureCode;
    final playingNow = request.playing && !request.closed && startupSucceeded;

    return PlayDiagnosisReport(
      requestId: request.publicId,
      kind: request.kind,
      platform: request.platform,
      kernel: request.kernel,
      startKind: request.startKind,
      ephemeral: request.ephemeral,
      outcome: effectiveOutcome,
      failure: failureCode,
      elapsedMs: elapsedMs,
      stuckStage: stuckStage,
      stuckElapsedMs: stuckElapsedMs,
      suggestions: adviceFor(
        outcome: effectiveOutcome,
        failure: adviceFailure,
        stuckStage: stuckStage,
        attempts: request.attempts.length,
      ),
      stages: stageMap,
      attempts: attemptReports,
      firstFrameAvailability: request.firstFrameAvailability,
      sourceFps: request.sourceFps,
      displayRefreshHz: request.displayRefreshHz,
      performance: request.performance,
      renderStats: request.renderStats,
      bufferingCount: bufferingCount,
      bufferingTotalMs: bufferingMs,
      recorded:
          !request.ephemeral &&
          request.archived &&
          effectiveOutcome != RequestOutcome.inProgress,
      startupFrozen: request.startupFrozen,
      startupElapsedMs: request.startupElapsedMs,
      playbackObserved: request.playbackObserved,
      playbackInterruption: request.playbackInterruption,
      playing: playingNow,
    );
  }

  PlayStage? _failedStageOf(_RequestRecord request) {
    final attempt = request.latestAttempt;
    if (attempt == null) return PlayStage.link;
    for (final stage in const [
      PlayStage.link,
      PlayStage.resolve,
      PlayStage.relay,
      PlayStage.init,
      PlayStage.firstFrame,
    ]) {
      if (attempt.stages[stage]?.state == StepState.failed) return stage;
    }
    for (final stage in const [
      PlayStage.link,
      PlayStage.resolve,
      PlayStage.relay,
      PlayStage.init,
    ]) {
      final record = attempt.stages[stage];
      if (record != null &&
          record.state != StepState.unknown &&
          record.state != StepState.completed) {
        return stage;
      }
    }
    return PlayStage.init;
  }

  PlayStage? _pendingStageOf(_RequestRecord request) {
    final attempt = request.latestAttempt;
    if (attempt == null) return PlayStage.detail;
    for (final stage in const [
      PlayStage.link,
      PlayStage.resolve,
      PlayStage.relay,
      PlayStage.init,
    ]) {
      final record = attempt.stages[stage];
      if (record != null && record.startUs != null && record.endUs == null) {
        return stage;
      }
    }
    if (attempt.stages[PlayStage.init]?.state == StepState.unknown) {
      return PlayStage.init;
    }
    return PlayStage.init;
  }

  /// 固定规则建议：只返回固定枚举。
  static List<AdviceCode> adviceFor({
    required RequestOutcome outcome,
    required DiagnoseFailure failure,
    PlayStage? stuckStage,
    int attempts = 0,
  }) {
    if (outcome == RequestOutcome.inProgress) {
      return const [AdviceCode.waitOrCancel];
    }
    if (outcome == RequestOutcome.cancelled) {
      return const [AdviceCode.nonActionable];
    }
    if (outcome == RequestOutcome.success && failure == DiagnoseFailure.none) {
      return const [AdviceCode.nonActionable];
    }
    switch (failure) {
      case DiagnoseFailure.authExpired:
        return const [AdviceCode.reloginAccount, AdviceCode.switchLine];
      case DiagnoseFailure.linkTimeout:
        return const [AdviceCode.retry, AdviceCode.switchLine];
      case DiagnoseFailure.upstreamForbidden:
      case DiagnoseFailure.linkFailed:
        return const [AdviceCode.switchLine, AdviceCode.switchSource];
      case DiagnoseFailure.parseFailed:
        return const [AdviceCode.switchLine, AdviceCode.switchSource];
      case DiagnoseFailure.relayFailed:
        return const [AdviceCode.bypassRelay, AdviceCode.switchLine];
      case DiagnoseFailure.initTimeout:
        return attempts <= 1
            ? const [AdviceCode.bypassRelay, AdviceCode.switchLine]
            : const [AdviceCode.switchLine, AdviceCode.switchSource];
      case DiagnoseFailure.formatError:
        return const [AdviceCode.checkFormatOrMpv, AdviceCode.switchLine];
      case DiagnoseFailure.initFailed:
      case DiagnoseFailure.playbackError:
        return const [AdviceCode.switchLine, AdviceCode.switchSource];
      case DiagnoseFailure.none:
      case DiagnoseFailure.cancelled:
      case DiagnoseFailure.unknown:
        return const [AdviceCode.switchLine, AdviceCode.retry];
    }
  }

  RecentLineStats recentStats({String memberKey = 'default'}) {
    final list = _recentByMember[memberKey] ?? const <RecentAttemptSample>[];
    final requests =
        _recentRequestsByMember[memberKey] ?? const <RecentRequestSample>[];
    var success = 0;
    var failed = 0;
    var cancelled = 0;
    var linkSum = 0;
    var linkCount = 0;
    var initSum = 0;
    var initCount = 0;
    var bufferingEvents = 0;
    var bufferingMs = 0;
    final byKind = <String, List<int>>{};
    final byPlatform = <String, List<int>>{};
    final byKernel = <String, List<int>>{};
    final byStartKind = <String, List<int>>{};
    final bySource = <String, List<int>>{};
    final lineBuckets = <String, List<RecentAttemptSample>>{};
    void bucket(Map<String, List<int>> map, String key, RecentAttemptSample s) {
      final entry = map.putIfAbsent(key, () => [0, 0, 0, 0]);
      entry[0]++;
      switch (s.outcome) {
        case AttemptOutcome.success:
          entry[1]++;
        case AttemptOutcome.failed:
          entry[2]++;
        case AttemptOutcome.cancelled:
        case AttemptOutcome.inProgress:
          entry[3]++;
      }
    }

    for (final s in list) {
      switch (s.outcome) {
        case AttemptOutcome.success:
          success++;
        case AttemptOutcome.failed:
          failed++;
        case AttemptOutcome.cancelled:
        case AttemptOutcome.inProgress:
          cancelled++;
      }
      if (s.linkMs != null) {
        linkSum += s.linkMs!;
        linkCount++;
      }
      if (s.initMs != null) {
        initSum += s.initMs!;
        initCount++;
      }
      bufferingEvents += s.bufferingCount;
      bufferingMs += s.bufferingTotalMs;
      bucket(byKind, s.kind.name, s);
      bucket(byPlatform, s.platform.name, s);
      bucket(byKernel, s.kernel.name, s);
      bucket(byStartKind, s.startKind.name, s);
      if (s.sourceKey != null) {
        bucket(bySource, s.sourceKey!, s);
      }
      if (s.lineKey != null) {
        lineBuckets.putIfAbsent(s.lineKey!, () => []).add(s);
      }
    }
    Map<String, RecentGroupStats> finish(Map<String, List<int>> map) => {
      for (final entry in map.entries)
        entry.key: RecentGroupStats(
          samples: entry.value[0],
          success: entry.value[1],
          failed: entry.value[2],
          cancelled: entry.value[3],
        ),
    };
    final byLine = <String, LineQualitySummary>{};
    for (final entry in lineBuckets.entries) {
      var lineSuccess = 0;
      var lineFailed = 0;
      var lineCancelled = 0;
      var lineStartupSum = 0;
      var lineStartupCount = 0;
      var lineBufferingEvents = 0;
      var lineBufferingMs = 0;
      DiagnoseFailure? lastFailure;
      for (final s in entry.value) {
        switch (s.outcome) {
          case AttemptOutcome.success:
            lineSuccess++;
          case AttemptOutcome.failed:
            lineFailed++;
            lastFailure = s.failure;
          case AttemptOutcome.cancelled:
          case AttemptOutcome.inProgress:
            lineCancelled++;
        }
        if (s.startupMs != null) {
          lineStartupSum += s.startupMs!;
          lineStartupCount++;
        }
        lineBufferingEvents += s.bufferingCount;
        lineBufferingMs += s.bufferingTotalMs;
      }
      final recent = entry.value.length > 3
          ? entry.value.sublist(entry.value.length - 3)
          : entry.value;
      final recentFailures = recent
          .where((s) => s.outcome == AttemptOutcome.failed)
          .length;
      byLine[entry.key] = LineQualitySummary(
        lineKey: entry.key,
        samples: lineSuccess + lineFailed,
        success: lineSuccess,
        failed: lineFailed,
        cancelled: lineCancelled,
        avgStartupMs: lineStartupCount == 0
            ? null
            : (lineStartupSum / lineStartupCount).round(),
        bufferingEvents: lineBufferingEvents,
        bufferingTotalMs: lineBufferingMs,
        recentFailureCount: recentFailures,
        lastFailure: lastFailure,
      );
    }

    var reqSuccess = 0;
    var reqFailed = 0;
    var reqCancelled = 0;
    var reqInterrupted = 0;
    var observed = 0;
    var unobserved = 0;
    var startupSum = 0;
    var startupCount = 0;
    for (final r in requests) {
      switch (r.outcome) {
        case RequestOutcome.success:
          reqSuccess++;
          if (r.startupMs != null) {
            startupSum += r.startupMs!;
            startupCount++;
          }
          if (r.interrupted) reqInterrupted++;
          if (r.playbackObserved) {
            observed++;
          } else {
            unobserved++;
          }
        case RequestOutcome.failed:
          reqFailed++;
          if (r.startupMs != null) {
            startupSum += r.startupMs!;
            startupCount++;
          }
        case RequestOutcome.cancelled:
          reqCancelled++;
        case RequestOutcome.inProgress:
          break;
      }
    }
    return RecentLineStats(
      scopeLabel: scopeLabel,
      capacity: _maxRecentAttempts,
      sampleCount: list.length,
      successCount: success,
      failureCount: failed,
      cancelledCount: cancelled,
      avgLinkMs: linkCount == 0 ? null : (linkSum / linkCount).round(),
      avgInitMs: initCount == 0 ? null : (initSum / initCount).round(),
      bufferingEvents: bufferingEvents,
      bufferingTotalMs: bufferingMs,
      byKind: finish(byKind),
      byPlatform: finish(byPlatform),
      byKernel: finish(byKernel),
      byStartKind: finish(byStartKind),
      requestSampleCount: requests.length,
      requestSuccessCount: reqSuccess,
      requestFailureCount: reqFailed,
      requestCancelledCount: reqCancelled,
      playbackInterruptedCount: reqInterrupted,
      observedPlaybackSamples: observed,
      unobservedPlaybackSamples: unobserved,
      avgStartupMs: startupCount == 0
          ? null
          : (startupSum / startupCount).round(),
      bySource: finish(bySource),
      byLine: byLine,
    );
  }

  List<RecentAttemptSample> recentAttempts({String memberKey = 'default'}) =>
      List<RecentAttemptSample>.unmodifiable(
        _recentByMember[memberKey] ?? const <RecentAttemptSample>[],
      );

  List<RecentRequestSample> recentRequests({String memberKey = 'default'}) =>
      List<RecentRequestSample>.unmodifiable(
        _recentRequestsByMember[memberKey] ?? const <RecentRequestSample>[],
      );

  /// 某成员某条稳定线路的质量摘要（02C 排序用；无样本返回 null）。
  LineQualitySummary? lineQuality(String memberKey, String lineKey) =>
      recentStats(memberKey: memberKey).byLine[lineKey];

  /// 清空指定成员（或全部）的当前报告与近期统计；仅影响所选成员/范围，
  /// 丢弃进行中的请求但不产生取消样本，也不触碰其它成员。
  void clear({String? memberKey}) {
    if (memberKey == null) {
      _recentByMember.clear();
      _recentRequestsByMember.clear();
      _requests.clear();
      _activeByMember.clear();
      _lastByMember.clear();
      return;
    }
    _recentByMember.remove(memberKey);
    _recentRequestsByMember.remove(memberKey);
    final active = _activeByMember.remove(memberKey);
    if (active != null) {
      _requests.remove(active);
    }
    _lastByMember.remove(memberKey);
    _requests.removeWhere((id, r) => r.memberKey == memberKey && r.archived);
  }

  /// 仅清空所选成员的近期线路统计（保留当前播放诊断报告）。
  void clearRecent({String? memberKey}) {
    if (memberKey == null) {
      _recentByMember.clear();
      _recentRequestsByMember.clear();
    } else {
      _recentByMember.remove(memberKey);
      _recentRequestsByMember.remove(memberKey);
    }
  }

  /// 生成脱敏预览文本：只来自报告白名单字段 JSON，不含任何自由文本。
  String buildPreview(PlayDiagnosisReport report) {
    if (report.ephemeral) {
      // 无痕会话不进入复制缓存：只给固定提示，不返回任何报告内容。
      return jsonEncode(const {
        'schema': 'play-diagnosis/v1',
        'ephemeral': true,
        'recorded': false,
        'message': 'incognitoSessionNotRecorded',
      });
    }
    return const JsonEncoder.withIndent('  ').convert(report.toJson());
  }
}
