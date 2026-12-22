part of 'play_diagnosis.dart';

// B3 拆分：中文固定文案映射（Text）。
/// 给界面使用的中文固定文案映射（集中在此，避免散落与透传）。
class PlayDiagnosisText {
  static String outcome(RequestOutcome outcome) => switch (outcome) {
    RequestOutcome.inProgress => '进行中',
    RequestOutcome.success => '成功',
    RequestOutcome.failed => '失败',
    RequestOutcome.cancelled => '已取消',
  };

  static String stage(PlayStage stage) => switch (stage) {
    PlayStage.detail => '详情',
    PlayStage.link => '取链',
    PlayStage.resolve => '解析',
    PlayStage.relay => '中继',
    PlayStage.init => '初始化',
    PlayStage.firstFrame => '首帧',
    PlayStage.buffering => '缓冲',
    PlayStage.switchLine => '换线',
    PlayStage.retry => '重试',
    PlayStage.exit => '退出',
  };

  static String failure(DiagnoseFailure failure) => switch (failure) {
    DiagnoseFailure.none => '无',
    DiagnoseFailure.authExpired => '账号登录失效',
    DiagnoseFailure.linkTimeout => '取链超时',
    DiagnoseFailure.linkFailed => '取链失败',
    DiagnoseFailure.parseFailed => '解析失败',
    DiagnoseFailure.relayFailed => '中继失败',
    DiagnoseFailure.upstreamForbidden => '上游服务器拒绝访问（HTTP 403）',
    DiagnoseFailure.initTimeout => '初始化超时',
    DiagnoseFailure.initFailed => '初始化失败',
    DiagnoseFailure.formatError => '格式错误或不受支持',
    DiagnoseFailure.playbackError => '播放出错',
    DiagnoseFailure.cancelled => '用户取消',
    DiagnoseFailure.unknown => '未知原因',
  };

  static String advice(AdviceCode code) => switch (code) {
    AdviceCode.reloginAccount => '重新登录对应网盘账号',
    AdviceCode.retry => '重试当前线路',
    AdviceCode.switchLine => '切换到其他线路',
    AdviceCode.switchSource => '换一个订阅源',
    AdviceCode.bypassRelay => '尝试关闭中继直连',
    AdviceCode.waitOrCancel => '仍在进行，可稍候或取消本次请求',
    AdviceCode.checkFormatOrMpv => '该格式内置内核可能不支持，可换线路或使用外部播放器',
    AdviceCode.lowerQualityOrSwitchLine => '降低码率或切换线路',
    AdviceCode.nonActionable => '无需操作',
  };

  static String timing(StageTiming timing) {
    switch (timing.state) {
      case StepState.notReached:
        return '未发生';
      case StepState.unknown:
        if (timing.durationMs != null) {
          return '无法测量（${timing.durationMs} ms）';
        }
        return '未知';
      case StepState.completed:
        return timing.durationMs == null ? '已完成' : '${timing.durationMs} ms';
      case StepState.failed:
        return timing.durationMs == null ? '失败' : '失败（${timing.durationMs} ms）';
    }
  }

  static String throughput(AttemptReport attempt) {
    switch (attempt.throughput) {
      case ThroughputAvailability.measured:
        final v = attempt.throughputBytesPerSecond ?? 0;
        return '中继实测 ${_formatBytes(v)}/s';
      case ThroughputAvailability.directNoRelay:
        return '直连（无中继流量，无法测量）';
      case ThroughputAvailability.unattributedSharedCounter:
        return '无法归属当前线路（共享计数器）';
      case ThroughputAvailability.notMeasured:
        return '未测量';
    }
  }

  static String mediaBitrate(AttemptReport attempt) {
    final bps = attempt.mediaBitrateBps;
    if (bps == null || bps <= 0) return '未能测量';
    return '媒体标称 ${(bps / 1000).toStringAsFixed(0)} kb/s';
  }

  static String _formatBytes(int bytesPerSecond) {
    if (bytesPerSecond >= 1000000) {
      return '${(bytesPerSecond / 1000000).toStringAsFixed(2)} MB';
    }
    if (bytesPerSecond >= 1000) {
      return '${(bytesPerSecond / 1000).toStringAsFixed(1)} KB';
    }
    return '$bytesPerSecond B';
  }
}
