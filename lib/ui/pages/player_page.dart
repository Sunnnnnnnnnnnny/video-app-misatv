import 'dart:async';
import 'dart:io';
import 'dart:ui' show FlutterView, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart' show XTypeGroup;
import 'package:fvp/fvp.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../state/app_scope.dart';
import '../../core/utils/responsive.dart';
import '../parse_play.dart';
import 'player/android_video_release.dart';
import 'player/player_chrome_logic.dart';
import 'player/chrome_auto_hide.dart';
import 'player/chrome_visibility.dart';
import 'player/seek_gesture.dart';
import 'player/system_volume_key.dart';
import 'player/danmaku_search_dialog.dart';
import 'player/subtitle_menu.dart';
import '../../core/logging/app_log.dart';
import '../../core/logging/log_redact.dart';
import '../../core/platform/player_engine.dart';
import '../../core/platform/sleep_inhibitor.dart';
import '../../core/platform/window_service.dart';
import '../../models/player_fit.dart';
import '../../models/site_config.dart';
import '../../models/user_data.dart';
import '../../models/viewer_identity.dart';
import '../../models/vod.dart';
import '../../models/video_download.dart';
import '../widgets/danmaku_overlay.dart';
import '../widgets/hover_marquee_text.dart';
import '../widgets/mouse_drag_scroll.dart';
import '../widgets/player_overlay_settings.dart';
import '../widgets/play_diagnosis_panel.dart';
import '../widgets/player_key_help.dart';
import '../widgets/sleep_timer_sheet.dart';
import '../widgets/volume_hud.dart';
import '../widgets/volume_sheet.dart';
import '../../services/diagnostics/play_diagnosis.dart';
import '../../services/matching/association_store.dart';
import '../../services/matching/episode_continuation.dart';
import '../../services/matching/episode_matcher.dart';
import '../../services/drive/drive_line_hint.dart';
import '../../services/download/video_download_service.dart';
import '../../services/torrent/magnet.dart';
import '../../services/boss_key/boss_key_service.dart';
import '../../services/artwork/artwork_service.dart';
import '../../core/utils/text_utils.dart' show splitUrlHeadersClean;
import '../../services/player/auto_line_switch.dart';
import '../../services/player/episode_qualities.dart';
import '../../services/player/drive_slow_switch.dart';
import '../../services/player/history_playlist.dart';
import '../../services/player/network_speed_smoother.dart';
import '../../services/player/external_players.dart';
import '../../services/player/frame_capture.dart';
import '../../services/player/player_assistant_prefs.dart';
import '../../services/player/subtitle_offset_files.dart';
import '../../services/player/skip_segments.dart';
import '../../services/player/sleep_timer.dart';
import '../../services/player/track_language.dart';
import '../../services/relay/local_relay.dart';
import '../../services/relay/play_response_watch.dart';
import '../../services/relay/play_seek_probe.dart';
import '../../services/relay/play_speed_meter.dart';
import '../../services/mpv_extension.dart';
import '../../services/play_page_unwrap.dart';
import '../../services/danmaku/danmaku_endpoints.dart';
import '../../services/danmaku/danmaku_models.dart';
import '../../services/danmaku/danmaku_query.dart';
import '../../services/danmaku/danmaku_service.dart';
import '../../services/danmaku/danmaku_settings.dart';
import '../../models/subtitle_sidecar.dart';
import '../../services/player/media_server_item_identity.dart';
import '../../services/subtitle/sidecar.dart';
import '../../services/subtitle/subtitle_models.dart';
import '../../services/subtitle/embedded_subtitle.dart';
import '../../services/subtitle/pick_entry.dart' show epOf;
import '../../services/file_dialog_service.dart';
import '../../services/lan/flow_client.dart';
import '../../services/lan/flow_payload.dart';
import '../../services/lan/lan_discovery.dart';
import '../widgets/subtitle_panel.dart';
import '../widgets/video_download_dialog.dart';
import '../../state/app_state.dart';
import '../widgets/drive_login_prompt.dart';

part 'player/assistant_part.dart';
part 'player/cast_part.dart';
part 'player/danmaku_part.dart';
part 'player/download_part.dart';
part 'player/flow_part.dart';
part 'player/performance_part.dart';
part 'player/playback_part.dart';
part 'player/subtitle_part.dart';

bool _looksLikeDashUrl(String url) => playerLooksLikeDashUrl(url);

class PlayerSession {
  const PlayerSession({
    required this.detail,
    required this.site,
    required this.flag,
    required this.episodeIndex,
    required this.episodes,
    this.initialPlay,
    this.startPositionMs = 0,
    this.ephemeral = false,
    this.loadFullDetail,
    this.onClosedProgress,
    this.historyEpisodeIndex,
  });

  final VodDetail detail;
  final SourceBean site;
  final String flag;
  final int episodeIndex;
  final List<Episode> episodes;

  /// 已取到的播放地址；为 null 时播放器页自己取链（详情页因此可以秒开播放器）。
  final PlayResult? initialPlay;
  final int startPositionMs;

  /// 临时会话（WebDAV 目录 / 磁力流等不属于订阅源的直链）：
  /// 不写观看历史、不记跳过片头片尾 —— 这些记录在收藏页无法恢复。
  final bool ephemeral;

  /// 快速起播时只带当前一集；播放器在后台补全完整选集。
  ///
  /// 历史续播不再先 `await` 一次详情（JAR / 加固壳详情可能几十秒），
  /// 先带着原始集数地址进播放器，由这里异步补全线路与选集。
  final Future<VodDetail?> Function()? loadFullDetail;

  /// 退出播放器时回调最后一次进度（只回调一次）。
  ///
  /// 流转接收端用它把进度回传给推送方：接收端是 [ephemeral]，不写本机历史。
  final void Function(int positionMs, int durationMs)? onClosedProgress;

  /// 原线路下标，独立于快速起播单集列表中的下标。
  final int? historyEpisodeIndex;

  bool isHistoryPlaceholder(List<Episode> playlist) =>
      loadFullDetail != null && identical(playlist, episodes);

  /// 历史和字幕记忆共享完整选集下标，补齐选集或切换线路后直接用当前下标。
  int persistentEpisodeIndex(List<Episode> playlist, int index) =>
      // 服务器历史只有当前条目、没有 loadFullDetail，仍保留原集序号。
      identical(playlist, episodes) ? historyEpisodeIndex ?? index : index;
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.session,
    this.preResolvedPlay,
    this.onInitialPlayResolved,
    this.onExit,
    this.onSwitchSource,
    this.onVideoAspect,
  });

  final PlayerSession session;

  /// 默认外部播放器预取的结果。不要改写 session.initialPlay，历史快开
  /// 依赖它区分原始剧集地址和旧版只存最终直链的记录。
  final PlayResult? preResolvedPlay;

  /// 首次取链还需登录 / 嗅探时，解析完先尝试移交，再决定是否创建内核。
  final Future<bool> Function(
    PlayResult play,
    bool Function() isCurrent,
    VoidCallback onLaunched,
  )?
  onInitialPlayResolved;

  /// 独立窗口模式下退出播放器（关闭子窗口）；为空 = 普通路由返回。
  final Future<void> Function()? onExit;

  /// 独立窗口模式下「换源」：把片名交给主窗口搜索，然后关闭子窗口。
  final Future<void> Function(String keyword)? onSwitchSource;

  /// 独立窗口模式下的竖版适配：拿到视频分辨率后回调（内嵌播放器传 null）。
  final Future<void> Function(double videoWidth, double videoHeight)?
  onVideoAspect;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  VideoPlayerController? _controller;
  late final AnimationController _fsAnim;
  late int _index = widget.session.episodeIndex;

  /// 自动换线 / 换源后，详情、站点、线路和选集都可能变化。
  late VodDetail _detail = widget.session.detail;
  late SourceBean _site = widget.session.site;
  late String _flag = widget.session.flag;
  late List<Episode> _episodes = widget.session.episodes;
  late bool _ephemeral = widget.session.ephemeral;
  final _episodeSheetRevision = ValueNotifier(0);
  bool _closedProgressReported = false;
  bool _opened = false;
  bool _controls = true;
  bool _cursorVisible = true;
  bool _sleepHeld = false;
  bool _buffering = true;

  /// 缓冲超过一小段时间才亮转圈：轻微补帧不会闪一下遮住画面。
  bool _bufferingHint = false;
  Timer? _bufferingHintTimer;
  Timer? _bufferTimeout;
  Duration? _bufferAnchor;
  bool _bufferRetried = false;
  bool _playbackVisible = true;
  bool _playing = false;
  bool _fullscreen = false;
  bool _fsToggling = false;
  bool _resolving = false;
  bool _completedHandled = false;
  bool _mpvReady = false;

  /// 睡眠定时器：到点暂停当前播放。
  ///
  /// 放在播放器页而不是全局 AppState：定时器的生命周期应该跟着这一集走，
  /// 关掉播放器就自然失效，避免退出后还在后台倒计时。
  late final SleepTimer _sleepTimer = SleepTimer(
    onExpire: _onSleepTimerExpired,
    onChanged: (_) {
      if (mounted) setState(() {});
    },
  );

  /// 定时器到点：暂停播放并提示。
  void _onSleepTimerExpired() {
    if (!mounted) return;
    _controller?.pause();
    setState(() => _playing = false);
    _toast('睡眠定时器已到点，播放已暂停');
  }

  String _error = '';
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _rate = 1.0;

  /// 打开播放器时绑定的订阅 profileId（按剧倍速/书签的作品键维度）：
  /// 防播放中途切订阅把记忆串写到另一套订阅下。
  String _sessionProfileId = '';

  /// 书签 id 序号（与微秒时间戳拼唯一 id）。
  int _bookmarkSeq = 0;

  /// 截图进行中防重入。
  bool _capturingFrame = false;
  double _volume = 1.0;
  bool _danmakuEnabled = false;
  List<DanmakuLine> _danmaku = const [];

  /// 当前集拉到的全量弹幕；屏蔽词变化时据此重新过滤。
  List<DanmakuLine> _allDanmaku = const [];
  int _danmakuSeq = 0;

  /// 当前集弹幕的匹配来源（手动/自动），切集/换线时清掉。
  final _danmakuMatch =
      ValueNotifier<({DanmakuCandidate candidate, bool manual})?>(null);
  List<SubtitleSidecar> _sidecars = const [];
  String _subtitleStatus = '';
  List<EmbeddedSubtitle> _subtitleTracks = const [];
  int? _activeSubtitle;
  String _subtitleMode = 'auto';
  int _subtitleSeq = 0;
  int _subtitleOffsetMs = 0;
  int _subtitlePreviewSeq = 0;
  int _subtitleShiftSeq = 0;
  String? _subtitleSourceText;
  String? _subtitleSourcePath;
  String _subtitleSourceName = '';
  bool _subtitleOffsetAvailable = false;

  /// 无痕会话写出的临时字幕副本：切轨/切集/退出时删除，不留在应用支持目录。
  final Set<String> _incognitoSubtitleFiles = <String>{};

  void _trackIncognitoSubtitle(String path) {
    if (!_ephemeral) return;
    _incognitoSubtitleFiles.add(path);
    _pruneIncognitoSubtitleFiles(keep: path);
  }

  void _pruneIncognitoSubtitleFiles({String? keep}) {
    final stale = _incognitoSubtitleFiles
        .where((path) => path != keep)
        .toList(growable: false);
    for (final path in stale) {
      _incognitoSubtitleFiles.remove(path);
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  void _clearIncognitoSubtitleFiles() {
    _pruneIncognitoSubtitleFiles();
    _incognitoSubtitleFiles.clear();
  }

  PlayerFit _fit = PlayerFit.contain;
  int _skipIntro = 0;
  int _skipOutro = 0;
  String _skipInheritedFrom = '';
  bool _outroFired = false;

  /// 已经写进当前内核的缓冲参数：设置页改动后据此判断要不要重新下发。
  double? _lastAppliedBufferMin;
  double? _lastAppliedBufferMax;
  bool _holdingRate = false;
  double? _rateBeforeHold;
  double? _holdAppliedRate;
  bool _holdRateChipVisible = false;
  Timer? _holdRateChipTimer;
  int _holdGeneration = 0;
  bool _mini = false;

  /// 运行时识别出的直播流：隐藏进度条 / 弹幕 / 片头片尾，底部显示「直播」。
  bool _live = false;

  /// 手机全屏横向滑动进度：拖动起点与拖动中的目标位置（null = 未在拖动）。
  Duration? _seekDragTarget;
  Duration _seekDragBase = Duration.zero;
  double _seekScreens = 0;

  /// 进度条右键单击 / 双击判定：双击清除记录，单击取点。
  /// 单击要等过双击窗口才执行，否则第二次按下时第一次的设置已经落盘，撤不回来。
  Timer? _skipTapTimer;
  DateTime? _lastSecondaryTapAt;
  double _lastSecondaryTapDx = 0;

  bool _landscapeUiApplied = false;
  bool _exiting = false;
  // 旧页异步释放播放器时，不能覆盖新播放页的屏幕方向。
  final _androidDisplay = AndroidVideoDisplay();
  static const MethodChannel _androidDeviceChannel = MethodChannel(
    'com.juju.player/sleep_inhibitor',
  );
  bool _portraitFullscreen = false;
  String? _verticalDragMode;
  double? _androidBrightness;
  bool _brightnessOverridden = false;
  bool _brightnessHudVisible = false;
  Timer? _brightnessHudTimer;

  /// 同一集取链进行中的标记：用于忽略重复点击（`_openSeq` 只负责作废旧结果）。
  int? _loadingIndex;

  /// 正在切换外部 MPV：防止连续点击开出多个播放器。
  bool _openingMpv = false;

  /// 已把当前播放地址交给外部播放器：页面 dispose 时不能回收取流 JVM，
  /// 否则外部播放器随后请求本机 `/chunk` 只会拿到 404。
  bool _handedToExternalPlayer = false;

  /// 该集是否已经因「本机取流地址打不开」自动重取过一次，防止死循环。
  int _mediaRetriedEpisode = -1;

  /// 该集是否已经因初始化超时尝试过绕过本机中继直连，防止反复超时。
  int _directRetriedEpisode = -1;

  /// 该集是否已经因「网盘直链读不出索引」改用壳内 serve host 重取过。
  ///
  /// 夸克/UC/百度的直链交给 libmdk 打开大 mkv 时会纯顺序读、拿不到尾部
  /// Cues（实测 25 秒只读到 142MB / 6422MB 后超时）；而同一份数据经壳的
  /// `/chunk` 是秒开。这条重试只在直链超时后走一次，避免死循环。
  int _serveRetriedEpisode = -1;

  /// 直链持续低速的采样计时器与防重入标记。
  Timer? _driveSlowTimer;
  int _driveSlowEpisode = -1;
  int _driveSlowSwitchedEpisode = -1;
  Completer<void>? _driveSwitchDone;

  /// 已经确认「网盘直链读不出尾部索引」的线路（`站点|线路`）。
  ///
  /// 夸克/UC 的部分大 mkv 交给 libmdk 时会纯顺序读、永远摸不到文件尾的
  /// Cues（实测 18:11:53 玩偶「嫁金钗」6.0GB E08：25 秒走到 209MB / 6422MB）。
  /// 这类线路一旦被证实，同一线路的下一集就**直接**走壳内取流，不再让用户
  /// 每集都白等一次 25 秒超时。换线路 / 换站点不受影响（key 含站点与线路名）。
  final Set<String> _driveServePreferred = {};

  /// 本次打开是否已记录过播放内核错误（原生内核闪退前通常只有这一条线索）。
  bool _errorLogged = false;

  /// 自动换线：已尝试过的「站点|详情|线路|集名」，避免回环。
  final Set<String> _autoTriedAttempts = {};

  /// 已经搜索并尝试过的其他源（同一源只换一次）。
  final Set<String> _autoTriedSources = {};

  /// 自动换线的完成信号，用户手动操作会作废旧的一轮。
  Completer<void>? _autoSwitchDone;
  bool get _autoSwitching => _autoSwitchDone != null;

  /// 当前这次打开是否已经触发过自动换线（内核 error 回调会重复）。
  bool _autoErrorHandled = false;

  /// 用户手动切集 / 换线路计数；自动流程发现它变化就中止。
  int _manualSeq = 0;

  /// 自动换源搜索的订阅 / 超时 / 完成信号；离开播放器时主动收掉。
  Completer<void>? _autoSearchDone;
  StreamSubscription<SearchProgress>? _autoSearchSub;
  Timer? _autoSearchTimer;

  /// 跨源人工确认弹窗状态（上游 1f69c60 C2）：拒绝关联后不再自动建议；
  /// 60 秒无人确认自动关闭，走现有失败收尾，避免无人值守时挂住。
  bool _crossSourceChoiceRejected = false;
  bool _crossSourceChoiceTimedOut = false;

  /// 最近一次有效播放位置/时长：内核报错时错误值会把二者清零，续播链
  /// 必须固定错误发生前的原始目标位置与时长（上游 C2）。
  int _lastGoodPositionMs = 0;
  int _lastGoodDurationMs = 0;

  /// 自动换线正在异步释放旧 controller；手动切换前也要等它完成。
  Future<void>? _controllerDisposePending;

  /// 刚被看门狗判死的那个 controller —— 换路重开时**不必等它释放**。
  ///
  /// ★ 为什么要记这个（2026-11-17 20:01:24 实测，玩偶「嫁金钗」[6.0GB]E08）：
  ///
  ///   看门狗 5.3 秒判定「只顺读、读不到尾部索引」后走换路分支，换路取链
  ///   只花 2.6 秒（20:01:30.3 → 20:01:32.9），但下一集真正开始打开要到
  ///   **20:01:40.9** —— 中间白等 8.0 秒，正好是
  ///   `await old.dispose().timeout(const Duration(seconds: 8))` 的满额超时。
  ///
  ///   而那个 dispose 必然超时：`VideoPlayerController.dispose()` 第一件事是
  ///   `await _creatingCompleter!.future`，等的是原生 `prepare()` 返回；
  ///   而 prepare 正卡在「顺序扫 6.4GB 找 Cues」上，永远不返回。
  ///
  ///   既然我们已经**确知**这只内核卡死了，就不该再为它等 8 秒：直接放弃
  ///   释放（线程池里的僵尸 libmdk 实例不影响新建），立刻打开新地址。
  ///   这是 17.4 秒 → 9.4 秒的关键。
  bool _deadControllerPending = false;

  /// 滚轮调音量的落盘防抖：连续滚动时只在停下后写一次播放设置。
  Timer? _volumeWheelTimer;

  /// 快捷键 / 滚轮调音量时短暂显示的音量条。
  bool _volumeHudVisible = false;
  Timer? _volumeHudTimer;

  /// 本次播放会话的窗口置顶状态（不落盘，离开播放器即复位）。
  bool _alwaysOnTop = false;

  /// 进入小窗前的置顶选择，退出小窗时恢复。
  bool _pinnedBeforeMini = false;
  List<_AudioOption> _audioOptions = const [];
  int? _activeAudio;

  /// 当前这一集已解析出的播放地址（投屏时据此解出真实上游地址）。
  PlayResult? _currentPlay;

  /// `_currentPlay` 在线路中的集数下标，换线路或换源时清空。
  int? _currentPlayIndex;

  /// 本集同次取链的多清晰度组（上游 a2a82a2）；单清晰度为 null。
  EpisodeQualities? _episodeQualities;

  List<PlayResult> get _qualityOptions {
    final current = _currentPlay;
    if (current == null || _currentPlayIndex != _index || _resolving || _live) {
      return const [];
    }
    return _episodeQualities?.options(current) ?? const [];
  }

  String get _qualitySummary {
    final label = _currentPlay?.qualityLabel ?? '';
    if (label.isNotEmpty) return label;
    return _resolutionLabel.isNotEmpty ? _resolutionLabel : '默认';
  }

  PlayResult? get _cachedCurrentPlay {
    final play = _currentPlay;
    if (play == null || !play.playable || _currentPlayIndex != _index) {
      return null;
    }
    return play;
  }

  /// 静音前的音量，取消静音时恢复。
  double _lastVolume = 1.0;
  int _openSeq = 0;

  // 本次播放诊断（上游 1f69c60 C1 组）：请求/尝试句柄只用于记录
  // 相对耗时与固定枚举，纯内存不落盘，埋点不改变任何播放控制流。
  int? _diagRequestId;
  _DiagHandle? _diag;
  bool _diagInitialized = false;
  bool _diagBufferingActive = false;
  int _diagLastPositionMs = 0;
  DiagnoseFailure _lastDiagFailure = DiagnoseFailure.unknown;
  _PerformanceLog? _performanceLog;

  // Windows 的纹理由内核独立提交。进度回调只通知实际需要刷新的区域，
  // 不反复构建视频、焦点树和整组控制栏。（上游 a2a82a2）
  final _timelineTick = ValueNotifier<int>(0);
  final _danmakuTick = ValueNotifier<int>(0);
  final _detailsTick = ValueNotifier<int>(0);
  bool _diagHadRequest = false;

  /// 光标自动隐藏的计时器（只负责光标）。
  ///
  /// 与控制栏的倒计时分成两套：控制栏那份可能被「鼠标停在栏上」随时取消，
  /// 光标这份是独立的，共用一个 Timer 会让它们互相打断。
  Timer? _hideTimer;
  Timer? _saveTimer;

  /// 首屏 3 秒后收起控制栏的计时器（进播放器先直接看画面）。
  ///
  /// 单独一个 Timer，不借用 `_hideTimer`（光标专用）也不用
  /// `_chromeAutoHide`（暂停时不生效，而此刻还没开始播放）。以前是
  /// 裸 `Future.delayed`，dispose 时取消不掉，页面都关了它还挂着
  /// （测试里表现为「widget tree disposed 后仍有 Timer 待处理」）。
  Timer? _initialHideTimer;

  /// 控制栏（顶栏 / 底栏）的自动隐藏策略。
  ///
  /// 原来的 4 秒定时从「单击唤出」那一刻起算，用户还在栏里找按钮就整条消失，
  /// 经常来不及点。现在鼠标停在上下栏上时保持显示，离开后重新计时。
  /// 规则与单测都在 `player/chrome_auto_hide.dart`。
  late final PlayerChromeAutoHide _chromeAutoHide = PlayerChromeAutoHide(
    hideDelay: const Duration(seconds: 4),
    isPlaying: () => _playing,
    onHide: () {
      if (!mounted) return;
      setState(() {
        _controls = false;
        _cursorVisible = false;
      });
    },
  );

  /// 播放器「详情」悬浮层开关与每秒刷新时钟 / 网速的计时器。
  bool _detailsVisible = false;
  Timer? _detailsTimer;

  /// 「详情」用的媒体信息缓存：只在 1 秒采样时读一次 fvp，避免播放器
  /// 每帧回调都把瞬时码率直接画到屏幕上（会剧烈跳动、出现关键帧尖峰）。
  _MediaStats? _mediaStats;

  /// 顶栏显示的当前视频分辨率（`宽×高`）；未知时为空串。
  ///
  /// 只在播放器尺寸变化时重算：[_onPlayerValue] 每次回调都会 setState，
  /// 直接在 build 里读 fvp 的 MediaInfo 太浪费。
  String _resolutionLabel = '';

  /// 平滑后的展示值，避免 libmdk 实时码率的尖峰直接上屏。
  final NetworkSpeedSmoother _netSmoother = NetworkSpeedSmoother();
  late AppState _app;

  /// 正在刷新取流（防止连点重复起播放器）。
  bool _refreshing = false;

  /// fvp（libmdk）在桌面端始终接管 video_player；移动端默认不接管，
  /// 安卓端需用户开启 FFmpeg 内核并显式 registerWith 后才走 libmdk/FFmpeg。
  /// 该 getter 只表达「平台是否支持 fvp」，是否真正启用另由 useFfmpeg 决定。
  bool get _mdkEnabled =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// 安卓端视频输出走 SurfaceView（平台视图），不走 Flutter 纹理。
  ///
  /// 纹理模式要把每一帧经 ImageReader 拷进 Flutter 的 GPU 管线，和 UI 合成
  /// 不同步：帧率被 UI 渲染拖低，画面还会撕裂。SurfaceView 有独立显示层，
  /// 由 SurfaceFlinger 按屏幕刷新直接合成，帧率与显示同步、不会撕裂。
  /// fvp 与官方 ExoPlayer 实现都支持这个 viewType。
  bool get _useSurfaceView => _isAndroid;

  /// 安卓端在用户开启 FFmpeg 内核时显式注册 fvp：fvp 默认只在桌面接管
  /// video_player，移动端需要主动 registerWith 才会走 libmdk/FFmpeg 解码。
  /// 桌面端由启动处统一注册，这里只在安卓补一次；用静态标记避免重复注册。
  static bool _fvpRegistered = false;
  void _ensureFvp() {
    if (_fvpRegistered || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    if (!_app.playerSettings.useFfmpeg) return;
    try {
      registerWith();
      _fvpRegistered = true;
    } catch (_) {
      // 注册失败则退回系统 ExoPlayer，不影响其余播放逻辑
    }
  }

  String get _episodeName =>
      _index >= 0 && _index < _episodes.length ? _episodes[_index].name : '';

  String _episodeKey(int index) => playerEpisodeKey(_episodes, index);

  /// 独立窗口里按视频分辨率切竖版；内嵌播放器没有回调，什么都不做。
  void _applyVideoAspect(VideoPlayerController controller) {
    final apply = widget.onVideoAspect;
    if (apply == null && !_isAndroid) return;
    var size = controller.value.size;
    if (size.width <= 0 || size.height <= 0) {
      // fvp 偶尔不给 VideoPlayerValue 尺寸，退回 libmdk 的 MediaInfo。
      final stats = _readMediaStats();
      if (stats == null) return;
      size = Size(stats.width.toDouble(), stats.height.toDouble());
    }
    if (size.width <= 0 || size.height <= 0) return;
    if (apply != null) {
      unawaited(apply(size.width, size.height));
    }
    // 不按视频比例锁方向：竖屏视频竖着播、横屏视频横着播，由画面比例
    // 决定，不由方向锁决定；手机物理旋转仍可转（方向不锁 = 跟随传感器）。
    // 想固定横 / 竖屏用播放器里的方向按钮手动切。
  }

  void _syncAudioTracks(VideoPlayerController controller) {
    if (!_mdkEnabled || controller != _controller) return;
    try {
      final info = controller.getMediaInfo();
      final list = <_AudioOption>[];
      final audio = info?.audio;
      if (audio != null) {
        for (final item in audio) {
          final meta = item.metadata;
          list.add(
            _AudioOption(
              index: item.index,
              codec: item.codec.codec,
              channels: item.codec.channels,
              language: (meta['language'] ?? meta['lang'] ?? '').toString(),
              title: (meta['title'] ?? meta['handler_name'] ?? '').toString(),
            ),
          );
        }
      }
      final active = controller.getActiveAudioTracks();
      if (!mounted) return;
      setState(() {
        _audioOptions = list;
        _activeAudio = (active != null && active.isNotEmpty)
            ? active.first
            : (list.isNotEmpty ? list.first.index : null);
      });
    } catch (_) {
      // 非 fvp / 内核未就绪：没有音轨信息，不显示音轨入口
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 全屏过渡动画：Windows 走瞬切（见 [_fsInstant]），这里只为其他平台准备。
    _fsAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: 1,
    );
    if (_isDesktop) {
      windowFullScreen.addListener(_onNativeFullScreenChanged);
    }
    // 首屏先把控制栏收起来（进播放器就直接看画面），用户单击再唤出。
    //
    // 不用 `_hideTimer`：那个计时器归光标逻辑所有（[_onPointerMove] 会重建它），
    // 借用会被后续的鼠标移动覆盖掉。也不用 `_chromeAutoHide`：它刻意在暂停时
    // 不生效，而此刻还没开始播放。
    _initialHideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_playing && _controls) {
        setState(() {
          _controls = false;
          _cursorVisible = false;
        });
      }
    });
    // 设备流转要靠它判断「是否正在播放」，决定直接播还是先弹确认。
    // 用 postFrame 是因为 initState 里还不能安全地 notifyListeners。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _app.isPlayingSomething = true;
    });
    MpvExtension.instance.isInstalled.then((value) {
      if (mounted) setState(() => _mpvReady = value);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_opened) {
      // 设置页改了缓冲参数：当前播放器立刻跟随，不必等下一集起播。
      final settings = _app.playerSettings;
      if (settings.bufferMinSec != _lastAppliedBufferMin ||
          settings.bufferMaxSec != _lastAppliedBufferMax) {
        _lastAppliedBufferMin = settings.bufferMinSec;
        _lastAppliedBufferMax = settings.bufferMaxSec;
        final controller = _controller;
        if (controller != null) _applyBufferRange(controller);
      }
      return;
    }
    _opened = true;
    if (_isAndroid) _androidDisplay.claim();
    _app = AppScope.of(context);
    // 安卓端：用户开启 FFmpeg 内核时让 fvp 接管 video_player（桌面端已在启动处注册）。
    _ensureFvp();
    // 设置里的全局无痕模式：本次播放默认就不写历史 / 进度。
    // 播放器里的「无痕播放」开关仍可对本次播放单独关掉，不改全局设置。
    _ephemeral = _ephemeral || _app.playerSettings.incognito;
    _lastAppliedBufferMin = _app.playerSettings.bufferMinSec;
    _lastAppliedBufferMax = _app.playerSettings.bufferMaxSec;
    // 不自动横屏：进播放器保持手机当前方向，不锁方向也不强制沉浸；
    // 想横屏用播放器里的全屏按钮（_toggleFullscreen）或方向按钮
    // （_applyAndroidOrientation）手动切。
    if (_isAndroid) {
      unawaited(_syncAndroidDeviceState());
    }
    BossKeyService.instance.bindPlayer(
      this,
      pause: _pauseForBossKey,
      resume: _resumeFromBossKey,
    );
    _sessionProfileId = _app.activeProfileId ?? '';
    // 按剧倍速：记住过的剧用记忆值，否则用全局默认倍速。
    _rate = _initialSeriesRate();
    _fit = normalizePlayerFit(_app.playerSettings.fit);
    _volume = _app.playerSettings.volume.clamp(0.0, 1.0).toDouble();
    if (_volume > 0.001) _lastVolume = _volume;
    _danmakuEnabled = _app.danmakuSettings.enabled;
    // 「详情」开关跨启动记忆：上次开着就继续开，关掉也保持关闭。
    _detailsVisible = _app.playerSettings.overlayVisible;
    if (_detailsVisible) _startDetailsTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final opening = _openEpisode(
        index: widget.session.episodeIndex,
        play: widget.preResolvedPlay ?? widget.session.initialPlay,
        startMs: widget.session.startPositionMs,
      );
      await _hydrateDetailFromSession(opening);
    });
  }

  /// 后台补全历史快速起播时的完整选集。
  ///
  /// 等首播及同集重试结束，再把取流进程让给详情请求。
  Future<void> _hydrateDetailFromSession(Future<bool> opening) async {
    final session = widget.session;
    final loader = session.loadFullDetail;
    final openSeq = _openSeq;
    await opening;
    if (_handedToExternalPlayer ||
        loader == null ||
        session.episodeIndex < 0 ||
        session.episodeIndex >= session.episodes.length) {
      return;
    }
    bool isCurrent() =>
        mounted &&
        _openSeq == openSeq &&
        identical(_site, session.site) &&
        _flag == session.flag &&
        identical(_episodes, session.episodes);
    final episode = session.episodes[session.episodeIndex];
    VodDetail? detail;
    while (isCurrent()) {
      // 详情请求期间也可能触发低速换路，等播放器用原选集完成重开。
      final recovery = _driveSwitchDone ?? _autoSwitchDone;
      if (recovery != null) {
        await recovery.future;
        continue;
      }
      if (detail != null) break;
      detail = await _loadHistoryDetail(loader);
      if (detail == null) return;
    }
    if (detail == null || !isCurrent()) return;
    final match = locateHistoryEpisode(
      detail,
      flag: session.flag,
      name: episode.name,
      rawUrl: session.initialPlay == null ? episode.url : '',
      historyIndex: session.historyEpisodeIndex,
    );
    if (match == null) return;
    final episodes = detail.episodeList(match.flag);
    final updatedDetail = detail.copyWith(id: session.detail.id);
    setState(() {
      if (_currentPlayIndex == _index) _currentPlayIndex = match.index;
      if (_driveSlowEpisode == _index) _driveSlowEpisode = match.index;
      if (_driveSlowSwitchedEpisode == _index) {
        _driveSlowSwitchedEpisode = match.index;
      }
      if (_directRetriedEpisode == _index) _directRetriedEpisode = match.index;
      if (_serveRetriedEpisode == _index) _serveRetriedEpisode = match.index;
      if (_mediaRetriedEpisode == _index) _mediaRetriedEpisode = match.index;
      _detail = updatedDetail;
      _flag = match.flag;
      _episodes = episodes;
      _index = match.index;
    });
    _episodeSheetRevision.value++;
    AppLog.i('player', '历史续播已补全选集 ${episodes.length} 集 flag=$_flag');
  }

  Future<VodDetail?> _loadHistoryDetail(
    Future<VodDetail?> Function() loader,
  ) async {
    try {
      return await loader();
    } catch (e) {
      AppLog.w('player', '历史续播补全选集失败（保持单集）', e);
      return null;
    }
  }

  void _onPlayerValue() {
    final controller = _controller;
    if (controller == null || !mounted || _exiting) return;
    final value = controller.value;
    final previousResolution = _resolutionLabel;
    _syncResolutionLabel(value);
    // libmdk 对未知时长的直播会给一个接近 Duration 上限的时长；识别到以后
    // 不再显示进度、弹幕与片头片尾逻辑。
    final live = _live || value.duration > const Duration(hours: 24);
    if (!value.hasError && !live && value.duration.inMilliseconds > 0) {
      _lastGoodDurationMs = value.duration.inMilliseconds;
      if (value.position.inMilliseconds > 0) {
        _lastGoodPositionMs = value.position.inMilliseconds;
      }
    }
    final positionChanged = _position != value.position;
    // 纯进度回调（Windows）：只刷时间轴/弹幕/详情分区，不整页 setState。
    final progressOnly =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows &&
        value.isInitialized &&
        !_resolving &&
        !value.hasError &&
        !value.isCompleted &&
        _error.isEmpty &&
        _playing == value.isPlaying &&
        _buffering == value.isBuffering &&
        _live == live &&
        _duration == value.duration &&
        previousResolution == _resolutionLabel &&
        (value.isPlaying || _cursorVisible);
    if (progressOnly) {
      _position = value.position;
      if (_controls && !_mini && !live) _timelineTick.value++;
      if (positionChanged &&
          _danmakuEnabled &&
          _danmaku.isNotEmpty &&
          !live &&
          !_mini) {
        _danmakuTick.value++;
      }
      if (_detailsVisible && !_mini) _detailsTick.value++;
    } else {
      setState(() {
        _live = live;
        _position = value.position;
        _duration = value.duration;
        _playing = value.isPlaying;
        _buffering = value.isBuffering;
        if (!value.isPlaying) _cursorVisible = true;
        if (value.hasError) {
          _error = value.errorDescription ?? '播放失败';
          _buffering = false;
        }
      });
    }
    _syncBufferingHint(_buffering);
    _watchBuffer(controller);
    _diagTrackBuffering(value);
    _performanceLog?.update(value);
    if (value.hasError) {
      _diagNotePlaybackFailure();
    }
    if (value.hasError && !_errorLogged) {
      _errorLogged = true;
      AppLog.w(
        'player',
        '播放内核报错：$_error url=${redactUrl(_currentPlay?.url ?? '')}',
      );
    }
    if (value.hasError && !_autoErrorHandled && !_autoSwitching) {
      _autoErrorHandled = true;
      unawaited(
        _scheduleAutoSwitch(
          value.errorDescription ?? '播放失败',
          startMs: value.position.inMilliseconds,
        ),
      );
    }
    _syncSleepInhibitor();
    if (!_live && value.isCompleted && !_completedHandled) {
      _completedHandled = true;
      _onCompleted();
    }
    if (!_live &&
        !_outroFired &&
        shouldSkipOutro(
          value.position.inMilliseconds,
          value.duration.inMilliseconds,
          _skipOutro,
          _outroFired,
        )) {
      _outroFired = true;
      _onOutroReached();
    }
  }

  void _onOutroReached() {
    if (!_app.playerSettings.autoPlayNext) return;
    if (_index + 1 >= _episodes.length) return;
    _toast('已跳过片尾，播放下一集');
    _switchTo(_index + 1);
  }

  Future<bool> _openEpisode({
    required int index,
    PlayResult? play,
    int startMs = 0,
    bool allowLogin = true,
    bool bypassRelay = false,
    bool autoAttempt = false,
    int? retryOf,

    /// 续播目标时长校验（上游 C2）：目标控制器初始化拿到真实时长后，
    /// 与原版本时长比对（阈值 max(10% 片长, 120s)）。自动路径不兼容
    /// 跳过该候选（不静默从头播）；手动/人工确认路径改为从头播并 toast。
    int? validateSourceDurationMs,

    /// 用户已在确认框里明确选择续播：时长不兼容时从头播而不是跳过候选。
    bool confirmedContinuation = false,

    /// 清晰度切换/备用恢复时剩余可试的同集地址；非空表示本次打开
    /// 不重新建立清晰度组。手动切换失败时恢复原清晰度。
    List<PlayResult>? remainingChoices,
    bool stayPaused = false,
    bool manualQualityChange = false,
    bool bufferRetry = false,
  }) async {
    final app = _app;
    if (!mounted || _exiting || index < 0 || index >= _episodes.length) {
      return false;
    }
    // 媒体库的 initialPlay 只携带条目标识。每次起播（含切集）都要向
    // 对应服务器重新获取当前 MediaSourceId 和 PlaySessionId。
    final mediaServer = _detail.sourceKey.startsWith('media:');
    if (mediaServer) play = null;
    _cancelHoldRate();
    // 同集重试沿用本次打开的序号，外部切集、换线或重试会作废旧请求。
    if (retryOf != null && retryOf != _openSeq) return false;
    if (!autoAttempt && !bufferRetry) {
      // 用户手动切集 / 重试：作废正在进行的自动换线，并允许重新尝试全部线路。
      _manualSeq++;
      _autoErrorHandled = false;
      _autoTriedAttempts.clear();
      _autoTriedSources.clear();
      _autoSwitchDone = null;
      final done = _autoSearchDone;
      if (done != null && !done.isCompleted) done.complete();
      final sub = _autoSearchSub;
      if (sub != null) unawaited(sub.cancel());
      _autoSearchDone = null;
      _autoSearchSub = null;
      _autoSearchTimer?.cancel();
      _autoSearchTimer = null;
    }
    _driveSlowTimer?.cancel();
    _driveSlowEpisode = -1;
    if (index != _index) {
      _directRetriedEpisode = -1;
      _serveRetriedEpisode = -1;
      // 判死标记不在这里清：它描述的是当前旧内核，由退役函数消费，
      // 否则早期退役拿不到判死信息、还要为它等满释放时限。
    }
    // 同一集正在取链时重复点击直接忽略：否则会并发拉多个常驻取流进程、
    // 同时初始化多个 controller，最后真的会同时播放好几份。
    if (play == null && _loadingIndex == index) return false;
    _cancelBufferTimeout();
    _syncBufferingHint(false);
    if (retryOf == null && !bufferRetry && !autoAttempt) {
      _bufferRetried = false;
    }
    final seq = retryOf ?? ++_openSeq;
    // 取链可能需要数秒。收到切换请求后即停止旧画面和声音，同时释放旧内核，
    // 不等新地址返回才停播（旧音频退役，上游 2b5640d）。新内核仍需等待
    // 正常的释放完成（见下方 await _controllerDisposePending）。
    // 行为变化：切集即停播；取链失败时旧集不再继续播，走错误页+自动换线。
    if (_controller != null) {
      if (_currentPlayIndex == _index) {
        unawaited(_saveProgress().catchError((_) {}));
      }
      unawaited(_disposeControllerForSwitch(wait: const Duration(seconds: 8)));
    }
    _saveTimer?.cancel();
    if (_index != index) {
      // 切集后取链可能先于建播放器失败：清晰度组与当前地址必须指向
      // 刚选的那一集，不得沿用上一集（上游 a2a82a2）。
      _currentPlayIndex = null;
      _episodeQualities = null;
    }
    setState(() {
      _playing = false;
      _resolving = true;
      _error = '';
    });
    if (retryOf == null &&
        (!autoAttempt ||
            _diagRequestId == null ||
            !PlayDiagnosisRecorder.instance.isRequestOpen(_diagRequestId!))) {
      _diagBeginRequest();
    }
    final diagReq = _diagRequestId;
    final diag = _diagBeginAttempt(
      diagReq,
      retry: retryOf != null || bufferRetry,
      switched: autoAttempt,
    );
    if (play == null) {
      _diagStageStart(diag, PlayStage.link);
    } else {
      // 进入播放器前已完成且没有开始时间：标未知。
      _diagStageUnknown(diag, PlayStage.detail);
      _diagStageUnknown(diag, PlayStage.link);
      _diagStageUnknown(diag, PlayStage.resolve);
    }
    _loadingIndex = play == null ? index : null;
    PlayResult? resolved;
    try {
      resolved = mediaServer
          ? await app.mediaServers.resolveEpisode(
              _detail.sourceKey,
              _episodes[index].url,
            )
          : play ?? await _resolve(index);
      if (play == null) _diagStageEnd(diag, PlayStage.link);
    } catch (e) {
      if (seq != _openSeq || !mounted) {
        _diagFailAttempt(
          diag,
          AttemptOutcome.cancelled,
          DiagnoseFailure.cancelled,
        );
        return false;
      }
      if (play == null) _loadingIndex = null;
      if (play == null) _diagStageEnd(diag, PlayStage.link, failed: true);
      final failure = PlayDiagnosisRecorder.classifyFailure(
        kind: 'link',
        message: '$e',
        timedOut: e is TimeoutException,
      );
      _diagFailAttempt(diag, AttemptOutcome.failed, failure);
      setState(() {
        _resolving = false;
        _buffering = false;
        _error = '取链失败：$e';
      });
      _afterFailure('取链失败：$e', autoAttempt: autoAttempt, startMs: startMs);
      return false;
    }
    if (seq != _openSeq || !mounted) {
      _diagFailAttempt(
        diag,
        AttemptOutcome.cancelled,
        DiagnoseFailure.cancelled,
      );
      return false;
    }
    if (resolved == null) {
      if (play == null) _loadingIndex = null;
      final failure = PlayDiagnosisRecorder.classifyFailure(
        kind: 'link',
        message: 'no address',
      );
      _diagFailAttempt(diag, AttemptOutcome.failed, failure);
      setState(() {
        _resolving = false;
        _buffering = false;
        _error = '没有取到播放地址';
      });
      _afterFailure('没有取到播放地址', autoAttempt: autoAttempt, startMs: startMs);
      return false;
    }
    var target = resolved;
    if (target.parse != 0 && target.externalLink.isEmpty) {
      _diagStageStart(diag, PlayStage.resolve);
    } else {
      _diagStageUnknown(diag, PlayStage.resolve);
    }
    try {
      if (target.parse != 0 && target.externalLink.isEmpty) {
        target = await resolveParsedPlay(
          context,
          app,
          _site,
          target,
          rawUrl: _episodes[index].url,
        );
        if (seq != _openSeq || !mounted) {
          _diagFailAttempt(
            diag,
            AttemptOutcome.cancelled,
            DiagnoseFailure.cancelled,
          );
          return false;
        }
        _diagStageEnd(diag, PlayStage.resolve);
      }
      // 详情页“立即播放”传来的地址也可能是云播 HTML 页面。
      target = await app.unwrapPlayPage(target);
    } catch (e) {
      if (seq != _openSeq || !mounted) {
        _diagFailAttempt(
          diag,
          AttemptOutcome.cancelled,
          DiagnoseFailure.cancelled,
        );
        return false;
      }
      if (play == null) _loadingIndex = null;
      if (target.parse != 0 && target.externalLink.isEmpty) {
        _diagStageEnd(diag, PlayStage.resolve, failed: true);
      }
      _diagFailAttempt(
        diag,
        AttemptOutcome.failed,
        DiagnoseFailure.parseFailed,
      );
      setState(() {
        _resolving = false;
        _buffering = false;
        _error = '解析播放地址失败：$e';
      });
      _afterFailure('解析播放地址失败：$e', autoAttempt: autoAttempt, startMs: startMs);
      return false;
    }
    if (seq != _openSeq || !mounted) {
      _diagFailAttempt(
        diag,
        AttemptOutcome.cancelled,
        DiagnoseFailure.cancelled,
      );
      return false;
    }
    // 源站把海报 / 截图当播放地址返回：fvp/libmdk 在图像解码路径上可能整进程闪退，
    // 打开前直接拦下并提示换线路。
    if (target.playable && looksLikeImageMediaUrl(target.url)) {
      if (play == null) _loadingIndex = null;
      AppLog.w('player', '拒绝播放图片地址 ${redactUrl(target.url)}');
      _diagFailAttempt(diag, AttemptOutcome.failed, DiagnoseFailure.linkFailed);
      setState(() {
        _error = '该线路返回的是图片地址（源站解析异常），请改用其他线路';
        _resolving = false;
        _buffering = false;
      });
      _afterFailure('该线路返回的是图片地址', autoAttempt: autoAttempt, startMs: startMs);
      return false;
    }
    if (!target.playable) {
      // 换集时没登录对应网盘：直接弹扫码，成功后自动重试一次。
      // 可选增强（哔哩）跳过：没 Cookie 也会回低画质直链，重试只会白跑一次。
      if (allowLogin) {
        final hint = driveHintFromMessage(target.message);
        if (hint != null && hint.supported && !hint.optional) {
          if (!mounted) return false;
          final ready = await promptDriveLogin(
            context,
            hint,
            message: target.message,
          );
          if (seq != _openSeq || !mounted) return false;
          if (ready) {
            _loadingIndex = null;
            return _openEpisode(
              index: index,
              startMs: startMs,
              allowLogin: false,
              autoAttempt: autoAttempt,
              retryOf: seq,
              validateSourceDurationMs: validateSourceDurationMs,
              confirmedContinuation: confirmedContinuation,
            );
          }
        }
      }
      if (play == null) _loadingIndex = null;
      final message = target.message.isEmpty ? '无法播放这一集' : target.message;
      _diagFailAttempt(
        diag,
        AttemptOutcome.failed,
        PlayDiagnosisRecorder.classifyFailure(kind: 'link', message: message),
      );
      setState(() {
        _error = message;
        _resolving = false;
      });
      _afterFailure(message, autoAttempt: autoAttempt, startMs: startMs);
      return false;
    }
    if (play == null) _loadingIndex = null;
    final handoff = widget.onInitialPlayResolved;
    if (handoff != null && seq == 1 && !_handedToExternalPlayer) {
      bool current() => mounted && !_exiting && seq == _openSeq;
      final opened = await handoff(
        target,
        current,
        () => _handedToExternalPlayer = true,
      );
      if (!current()) return false;
      if (opened) {
        await _exitPage();
        return true;
      }
    }
    if (remainingChoices == null) {
      _episodeQualities = target.alternatives.isEmpty
          ? null
          : EpisodeQualities(target);
      // 缓冲重连沿用当前清晰度，不因重取链跳回偏好清晰度。
      final previous = _currentPlay;
      final quality = previous == null ? '' : EpisodeQualities.key(previous);
      if (bufferRetry && quality.isNotEmpty && _episodeQualities != null) {
        target = _episodeQualities!.streams.firstWhere(
          (item) => EpisodeQualities.key(item) == quality,
          orElse: () => target,
        );
      }
    }
    // ★ 这条线路先前已被证实「网盘直链读不出尾部索引」，直接走壳内取流。
    //
    //   否则用户每换一集都要再白等一次 25 秒超时（实测 18:11:53 → 18:12:18
    //   点 E08 白等 25 秒才失败；换到 1.3GB 的 E24 立刻能播 —— 小文件
    //   libmdk 能一路顺读到尾，6GB 的 E08 就永远等不到）。
    //   只对「同一站点 + 同一线路名」生效，换线路不受影响。
    // ★ 这里**不要**加 `play == null`。
    //
    //   `preferServe` 的语义是「这条线路的直链读不动」，和「这一集有没有
    //   预取到地址」无关。加了那个条件后，从详情页点播 / 页面内连点下一集
    //   （`play != null`）都会绕过它，于是每集都要重新走一遍
    //   「直链 → 等判死 → 换壳内」。
    //
    //   实测代价（2026-11-18 15:42，E11 那一集）：
    //
    //     15:42:04.323  K8m5IUFf  start=0
    //     15:42:04.524  206 len=8388608          首段 8MB，0.2 秒
    //     15:42:05.070  K8m5IUFf  start=8388608
    //     15:42:26.940  K8m5IUFf  start=41943040    ← 22 秒后才要下一段
    //
    //     那一个 32MB 分片拉了 22 秒 = 1.5 MB/s。这 22 秒里僵尸请求全被
    //     拒绝了（日志只有「拒绝僵尸请求」，零字节）—— 不是带宽被分走，
    //     是这条直链本身就这么慢。
    //
    //   去掉条件后：第一集判死一次（约 6 秒），后续每集直接从壳内取流
    //   （约 5 秒），不再每集白等 20 秒，也不再产生僵尸播放器。
    final preferServe =
        _driveServePreferred.contains('${_site.key}|$_flag') &&
        _site.isJarSpider &&
        !bypassRelay;
    if (preferServe && PlayPageUnwrap.isDriveCdnUrl(target.url)) {
      AppLog.i(
        'player',
        '该线路直链读不动，直接走壳内取流 index=$index url=${redactUrl(target.url)}',
      );
      final warm = await app.sourceService.replayViaServe(
        site: _site,
        config: app.config ?? const SiteConfig(),
        flag: _flag,
        rawUrl: _episodes[index].url,
      );
      if (seq != _openSeq || !mounted) return false;
      if (warm != null && warm.playable) {
        target = warm;
      } else {
        AppLog.w('player', '壳内取流未取到，本次仍用直链 index=$index');
        _driveServePreferred.remove('${_site.key}|$_flag');
      }
    }
    // 打开前的「64KB 头体检」曾经在这里：拉文件头看 SeekHead 有没有 Cues 指针，
    // 没有就直接走壳内取流。2026-11-17 全天实测 41 次体检里 **判出 linearOnly
    // 0 次** —— 能取到头的文件（26 次）SeekHead 里都写了 Cues，取不到头的
    // （11 次 403）只能回 unknown。也就是说它一次都没能省下看门狗的时间，
    // 反而每次白花 0.2~0.6 秒。已删除，统一由下面的顺读看门狗负责。
    if (bypassRelay) {
      _diagStageUnknown(diag, PlayStage.relay);
    } else {
      _diagStageStart(diag, PlayStage.relay);
    }
    final source = bypassRelay
        ? target
        : app.preparePlay(target, forceRelay: true);
    if (!bypassRelay) _diagStageEnd(diag, PlayStage.relay);
    if (diag != null) {
      if (bypassRelay) {
        diag.setRelayThroughput(ThroughputAvailability.directNoRelay);
      } else {
        // PlaySpeedMeter.instance 是全进程共享计数器，无法稳定归属当前线路。
        diag.setRelayThroughput(
          ThroughputAvailability.unattributedSharedCounter,
        );
      }
    }
    _currentPlay = target;
    _currentPlayIndex = index;
    final resource = '${_detail.sourceKey}|${_detail.id}';
    final episodeKey = _episodeKey(index);
    final skip = _ephemeral ? null : app.skipFor(resource, episodeKey);
    final effectiveStart = startMs > 0 ? startMs : (skip?.intro ?? 0) * 1000;
    setState(() {
      _index = index;
      _resolving = true;
      _error = '';
      _buffering = true;
      _completedHandled = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      _resetSubtitles();
      _sidecars = target.sidecars.isNotEmpty
          ? target.sidecars
          : resolved!.sidecars;
      _danmaku = const [];
      _allDanmaku = const [];
      _danmakuSeq++;
      _danmakuMatch.value = null;
      _skipIntro = skip?.intro ?? 0;
      _skipOutro = skip?.outro ?? 0;
      _skipInheritedFrom = skip?.inheritedFrom ?? '';
      _outroFired = false;
      _lastGoodPositionMs = 0;
      _lastGoodDurationMs = 0;
      _audioOptions = const [];
      _activeAudio = null;
      _errorLogged = false;
      _mediaStats = null;
      _resolutionLabel = '';
      _netSmoother.reset();
      // 换集/换线路：中继的累计字节归零，否则上一集的流量会算进本集速度。
      PlaySpeedMeter.instance.reset();
      _live = false;
    });
    // 换集 / 换线路：立刻掐掉中继上一条播放的转发会话。
    //
    // 播放器换 URL 时不会通知中继，旧那一集的转发会继续从上游拉数据 ——
    // 实测 2026-11-18 13:21：82.2GB 奥德赛开播后，前一部「复仇者联盟」
    // （Ent9tGSS）的上游连接还在拉，一直拉到 13:21:58。结果是同一个 CDN
    // 连接池被多个片分掉：单独跑 32MB 分片能到 12.27 MB/s，实际播放只有
    // 4.47 MB/s，而这条片码率 5.90 MB/s —— 立刻卡。
    LocalRelay.instance.releasePlaySessions();
    // ★ 这一集如果之前被判死过，先解除标记 —— 用户主动点回来就该给它
    //   一次机会。真读不动的话看门狗 2.5 秒会再判一次，代价可接受。
    LocalRelay.instance.revivePlayTarget(target.url);
    // ★ 同时清空探针窗口。这里正好是「确实换片了」的语义边界。
    //
    //   探针现在是滑动时间窗口，不清就会把上一集的样本带进新一集：
    //   实测 2026-11-18 14:00:45 直链判死后换到 `/chunk`，chunk 自己只发了
    //   1 条请求，但窗口里还积压着 9 条直链的样本 —— 250 毫秒后
    //   `looksSequentialOnly()` 仍然成立，刚打开的 chunk 立刻被判死。
    //
    //   放在这里而不是 `_watchSequentialOnly()` 里，是因为后者每个实例都会
    //   调一次，连点几集时会互相清空（那正是上一版的 bug）。
    PlaySeekProbe.instance.reset();
    // 取链与正常旧内核释放并行，创建新内核前仍等待释放。
    // _controllerDisposePending 存的是已限时（8s/5s）的 future，不会重现
    // prepare 卡住时 dispose 无限挂起的 562 秒黑屏；判死内核不入 pending，
    // 由退役函数后台释放。
    final pendingDispose = _controllerDisposePending;
    if (pendingDispose != null) await pendingDispose;
    if (seq != _openSeq || !mounted) return false;
    AppLog.i(
      'player',
      '开始打开 ${_detail.name} · ${_episodeName.isEmpty ? '正片' : _episodeName} '
          'url=${redactUrl(source.url)}',
    );
    var attemptInitialized = false;
    PlayResponseWatch? responseWatch;
    try {
      if (LocalRelay.instance.isRelayUrl(source.url)) {
        responseWatch = PlayResponseWatch.start(source.url);
      }
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(source.url),
        httpHeaders: source.headers,
        // 安卓走 SurfaceView：独立显示层，帧率与屏幕刷新同步、不撕裂。
        viewType: _useSurfaceView
            ? VideoViewType.platformView
            : VideoViewType.textureView,
      );
      _controller = controller;
      bool isCurrent() =>
          mounted && seq == _openSeq && identical(_controller, controller);
      controller.addListener(_onPlayerValue);
      // 4K / HDR 线路经过本机中继时，个别清单会让 fvp 一直没首帧；
      // 25 秒没有初始化完成就放弃，后面会尝试绕过中继直连。
      //
      // ★ 但「等满 25 秒」对大文件网盘直链来说太浪费：实测 libmdk 打开
      //   夸克 6.0GB mkv 时会从 0 开始纯顺序读，25 秒只走到 209MB，
      //   期间**没有任何请求落在文件尾部**（Cues 索引在 6.42GB）。
      //   这种模式注定打不开 —— 等 25 秒只是让用户多黑屏 20 秒。
      //   所以并行挂一个看门狗：中继的 PlaySeekProbe 一旦确认「只顺读、
      //   从不摸尾部、5 秒还不到 20%」，就提前放弃这一次，立刻换壳内取流。
      final initSw = Stopwatch()..start();
      _diagStageStart(diag, PlayStage.init);
      final deathWatch = _watchSequentialOnly(source.url);
      try {
        await Future.any<void>([
          controller.initialize().timeout(const Duration(seconds: 25)),
          deathWatch.future,
        ]);
        if (!isCurrent()) return false;
        if (deathWatch.fired()) {
          // 看门狗先到：抛一个带标记的超时，让下面的失败分支走「换路重取」。
          //
          // ★ 同时打上「这只内核已判死」的标记：它正卡在原生 prepare 里
          //   （顺序扫 Cues），dispose 一定等到超时。换路时不该为它再等 8 秒。
          _deadControllerPending = true;
          // ★★ 立刻掐掉这条已经判死的直链转发。
          //
          //   不掐的话，从判死到换路取链成功之间（实测 14:00:45.25 →
          //   14:00:53.02，约 8 秒）旧连接还在从 CDN 拉 32MB 分片 ——
          //   日志里 14:00:47 / 14:00:49 / 14:00:52 三条 `bytes=...` 就是它。
          //   这 8 秒的带宽全是浪费，而且会和壳内取流抢同一个 CDN 名额。
          AppLog.i('player', '判死的直链连接立刻释放');
          LocalRelay.instance.releasePlaySessions();
          throw TimeoutException(
            '顺序读 ${PlaySeekProbe.instance}',
            const Duration(seconds: 25),
          );
        }
      } finally {
        deathWatch.cancel();
        responseWatch?.close();
      }
      _diagStageEnd(diag, PlayStage.init);
      attemptInitialized = true;
      // 没有真实首帧事件：只记录初始化完成，不用播放标志冒充首帧。
      diag?.firstFrameUnavailable();
      AppLog.i(
        'player',
        '打开就绪 ${_episodeName.isEmpty ? '正片' : _episodeName} '
            'initialize=${initSw.elapsedMilliseconds}ms',
      );
      // 缓冲参数要在起播前设好：fvp 的 bufferRange 只影响后续拉流。
      _applyBufferRange(controller);
      final live = _detectLive(controller);
      _live = live;
      await controller.setPlaybackSpeed(_rate);
      if (!isCurrent()) return false;
      await controller.setVolume(_volume);
      if (!isCurrent()) return false;
      final durationMs = controller.value.duration.inMilliseconds;
      // 片头记录/续播位置可能超过片长：越界就不跳；续播还必须在目标
      // 控制器初始化后校验真实时长（版本/时长证据不足时绝不盲目 seek）。
      // 直播没有时间轴，不做起播跳转。
      var appliedStart = live ? 0 : effectiveStart;
      if (!live &&
          appliedStart > 0 &&
          autoAttempt &&
          startMs > 0 &&
          !confirmedContinuation) {
        // 自动续播路径：目标过短、片长不相容或无法判断时跳过本候选，
        // 不静默改成从头播放、不落历史，交给后续候选或用户确认。
        String? skipReason;
        if (durationMs <= 0) {
          skipReason = '目标时长未知，无法确认时间轴';
        } else if (appliedStart >= durationMs - 1000) {
          skipReason = '目标时长短于续播位置';
        } else if (validateSourceDurationMs != null &&
            validateSourceDurationMs > 0) {
          final diff = (durationMs - validateSourceDurationMs).abs();
          final threshold = validateSourceDurationMs * 0.1 > 120000
              ? validateSourceDurationMs * 0.1
              : 120000.0;
          if (diff > threshold) {
            skipReason = '目标片长与原版本差异明显';
          }
        }
        if (skipReason != null) {
          AppLog.i('player', '自动续播候选不兼容（$skipReason），跳过并继续下一候选');
          _diagFailAttempt(
            diag,
            AttemptOutcome.cancelled,
            DiagnoseFailure.cancelled,
          );
          await _disposeControllerForSwitch();
          if (mounted && seq == _openSeq) {
            setState(() {
              _resolving = false;
              _buffering = false;
              _playing = false;
            });
          }
          return false;
        }
      } else if (!live && appliedStart > 0) {
        // 手动换线 / 人工确认续播：时长不兼容改为从头播放并说明，
        // 不把用户已选定的线路/来源整条丢掉。
        if (durationMs > 0) {
          if (appliedStart >= durationMs - 1000) {
            appliedStart = 0;
            if (validateSourceDurationMs != null) {
              _toast('目标线路时长短于当前进度，已改为从头播放');
            }
          } else if (validateSourceDurationMs != null &&
              validateSourceDurationMs > 0) {
            final diff = (durationMs - validateSourceDurationMs).abs();
            final threshold = validateSourceDurationMs * 0.1 > 120000
                ? validateSourceDurationMs * 0.1
                : 120000.0;
            if (diff > threshold) {
              appliedStart = 0;
              _toast('目标线路片长与当前版本差异明显，已改为从头播放');
            }
          }
        } else if (validateSourceDurationMs != null) {
          // 目标时长未知时无法验证时间轴，不冒险带入进度。
          appliedStart = 0;
          _toast('目标线路时长未知，无法确认时间轴，已改为从头播放');
        }
      }
      if (appliedStart > 0) {
        await controller.seekTo(Duration(milliseconds: appliedStart));
      }
      if (!isCurrent()) return false;
      if (!stayPaused) await controller.play();
      if (!isCurrent()) return false;
      _diagFreezeStartup(diag);
      _startPerformanceLog(diag, controller);
      AppLog.i(
        'player',
        '打开成功 ${_detail.name} · ${_episodeName.isEmpty ? '正片' : _episodeName} '
            'url=${redactUrl(source.url)}',
      );
      _mediaRetriedEpisode = -1;
      _directRetriedEpisode = -1;
      _serveRetriedEpisode = -1;
      setState(() {
        _resolving = false;
        _buffering = controller.value.isBuffering;
        _live = live;
        _position = controller.value.position;
        _duration = controller.value.duration;
        _playing = controller.value.isPlaying;
      });
      // play() 可能已经发出最后一次 buffering 回调，不能再等下一次回调才计时。
      _syncBufferingHint(_buffering);
      _syncSleepInhibitor();
      _syncAudioTracks(controller);
      if (!live) unawaited(_autoRestoreSubtitle(controller));
      if (!bypassRelay && PlayPageUnwrap.isRangeThrottledDriveCdn(target.url)) {
        _watchDriveThroughput(
          index: index,
          target: target,
          startMs: appliedStart,
        );
      }
      _watchBuffer(controller);
      _applyVideoAspect(controller);
      if (!_ephemeral) {
        final session = widget.session;
        final temporaryHistoryPlaylist = session.isHistoryPlaceholder(
          _episodes,
        );
        await app.recordHistory(
          detail: _detail,
          site: _site,
          flag: _flag,
          episodeName: _episodeName,
          episodeIndex: session.persistentEpisodeIndex(_episodes, _index),
          url: target.url,
          rawUrl: temporaryHistoryPlaylist && session.initialPlay != null
              ? ''
              : _episodes[_index].url,
          headers: target.headers,
          positionMs: appliedStart,
        );
      }
      if (!isCurrent()) return false;
      _startSaveTimer();
      _showControls();
      if (_danmakuEnabled && !live) unawaited(_loadDanmaku());
      return true;
    } catch (e) {
      // ★ 先记日志，再判断要不要继续。
      //
      //   原先是「seq 变了 / 页面已关 → 直接 return false」，连日志都不打。
      //   结果：用户点一条卡死的线路，25 秒超时之后**日志里什么都没有**，
      //   既看不到超时、也看不到「改用直连重试」—— 排查时只能靠猜。
      //   实测 13:49:44 与 13:51:01 两次点 5.7GB E05 就是这样：只有
      //   「开始打开」，之后 129 秒一片空白。
      //
      //   日志是观测手段，不该被状态守卫吞掉；`seq`/`mounted` 只决定后面
      //   要不要 setState / 自动重试。
      final stale = seq != _openSeq;
      AppLog.e(
        'player',
        '打开失败 ${_detail.name} · ${_episodeName.isEmpty ? '正片' : _episodeName} '
            '${stale ? '(已切走) ' : ''}url=${redactUrl(target.url)}',
        e,
      );
      if (stale || !mounted) {
        _diagFailAttempt(
          diag,
          AttemptOutcome.cancelled,
          DiagnoseFailure.cancelled,
        );
        return false;
      }
      final timedOut = e is TimeoutException;
      // 初始化期间中继实测的上游状态（上游 a2a82a2）：明确被拒时
      // 不再按超时/格式猜测，也不再等满重试链。
      final upstreamStatus = attemptInitialized ? null : responseWatch?.status;
      final rejected = upstreamStatus != null && upstreamStatus >= 400;
      final diagFailure = timedOut && !rejected
          ? DiagnoseFailure.initTimeout
          : PlayDiagnosisRecorder.classifyFailure(
              upstreamStatus: upstreamStatus,
              kind:
                  _looksLikeDashUrl(target.url) ||
                      PlayPageUnwrap.isDriveCdnUrl(target.url)
                  ? 'format'
                  : 'init',
              message: '$e',
            );
      if (diag != null && diag.startupSucceeded) {
        // 已起播后的异常单独记录为播放中断，不抹掉起播成功结果。
        _diagNotePlaybackFailure();
      } else {
        if (!attemptInitialized) {
          _diagStageEnd(diag, PlayStage.init, failed: true);
        }
        _diagFailAttempt(diag, AttemptOutcome.failed, diagFailure);
      }
      // ★ 网盘直链读不出索引 → 立刻改用壳内 serve host 的 `/chunk` 重取。
      //
      //   必须放在 dispose **之前**：`VideoPlayerController.dispose()` 第一件事是
      //   `await _creatingCompleter!.future`，而 prepare 卡住时它不返回，这里要
      //   白等 5 秒（实测 18:12:18 失败 → 18:12:23 才走到下面的分支）。
      //   更糟的是这 5 秒里用户往往已经点了别的线路，`seq` 一变，换路分支就
      //   永远进不去 —— 18:11:53 那次就是这样：失败后 0.9 秒用户换了 E24，
      //   日志里连一条「改用壳内取流」都没有。
      //
      //   实测依据（2026-11-17 18:11:53，玩偶「嫁金钗」[6.0GB]E08.mkv，夸克直链）：
      //     libmdk 从 0 开始按 32MB 步长纯顺序读，25 秒只走到 209MB / 6422MB，
      //     期间**一次也没请求文件尾部**；mkv 的 Cues 索引在文件尾，
      //     读不到索引就只有黑屏。同一部剧的「叫金钗 DV」走 JVM `/chunk`：
      //     18:13:50 开始 → 18:13:53 就绪，initialize=2768ms。
      // 手动切的清晰度打不开：恢复原清晰度（remainingChoices 首个），
      // 保进度与暂停状态，不走通用重试把新地址反复试。
      if (manualQualityChange &&
          remainingChoices != null &&
          remainingChoices.isNotEmpty) {
        _toast('所选清晰度无法播放，正在恢复原清晰度');
        return _openEpisode(
          index: index,
          play: remainingChoices.first,
          startMs: startMs,
          retryOf: seq,
          remainingChoices: remainingChoices.skip(1).toList(growable: false),
          stayPaused: stayPaused,
          validateSourceDurationMs: validateSourceDurationMs,
          confirmedContinuation: confirmedContinuation,
        );
      }
      // 已经明确收到 HTTP 拒绝，先用源在同一集提供的其他清晰度。
      // 只消费本次取链的去重候选，不循环重取同一个失效地址。
      final backupChoices =
          remainingChoices ??
          _episodeQualities?.backups(target) ??
          const <PlayResult>[];
      if (!autoAttempt &&
          const {403, 404, 410}.contains(upstreamStatus) &&
          backupChoices.isNotEmpty) {
        AppLog.w('player', '上游 HTTP $upstreamStatus，尝试同集备用清晰度');
        return _openEpisode(
          index: index,
          play: backupChoices.first,
          startMs: startMs,
          retryOf: seq,
          remainingChoices: backupChoices.skip(1).toList(growable: false),
          stayPaused: stayPaused,
          validateSourceDurationMs: validateSourceDurationMs,
          confirmedContinuation: confirmedContinuation,
        );
      }
      final driveDirect = PlayPageUnwrap.isDriveCdnUrl(target.url);
      if (!autoAttempt &&
          timedOut &&
          driveDirect &&
          _serveRetriedEpisode != index &&
          _site.isJarSpider &&
          index >= 0 &&
          index < _episodes.length) {
        _serveRetriedEpisode = index;
        // 记住「这条线路的网盘直链读不动」：同一线路的下一集直接走壳内取流，
        // 不再让用户每集都白等一次超时。
        _driveServePreferred.add('${_site.key}|$_flag');
        AppLog.w(
          'player',
          '网盘直链读不到索引，改用壳内取流重试 index=$index '
              'url=${redactUrl(target.url)}',
        );
        setState(() {
          _resolving = true;
          _buffering = true;
          _error = '';
        });
        _toast('大文件直链读取超时，正在改用壳内取流');
        final again = await app.sourceService.replayViaServe(
          site: _site,
          config: app.config ?? const SiteConfig(),
          flag: _flag,
          rawUrl: _episodes[index].url,
        );
        if (seq != _openSeq || !mounted) return false;
        if (again == null || !again.playable) {
          AppLog.w('player', '壳内取流也未取到，改走直连（本集不再重试壳内）index=$index');
          // ★ 这里**不能**把 `_serveRetriedEpisode` 重置回 -1。
          //
          //   实测 2026-11-18 11:02:43 → 11:03:02 出现过死循环：壳内取流失败
          //   → 重置标记 → 用直链重开 → 看门狗 2.5 秒又判死 → 再次尝试壳内
          //   → 又失败……每 6.5 秒一轮，用户看到的是「一直在转圈」。
          //
          //   现在保留标记：本集的壳内取流已经试过且失败了，就老实用直链，
          //   由看门狗之外的正常流程处理（`bypassRelay: true` 让 libmdk 自己
          //   去顺序读，5.7GB 虽然慢但不至于原地打转）。
          _driveServePreferred.remove('${_site.key}|$_flag');
          return _openEpisode(
            index: index,
            play: target,
            startMs: startMs,
            bypassRelay: true,
            retryOf: seq,
            validateSourceDurationMs: validateSourceDurationMs,
            confirmedContinuation: confirmedContinuation,
          );
        }
        return _openEpisode(
          index: index,
          play: again,
          startMs: startMs,
          retryOf: seq,
          validateSourceDurationMs: validateSourceDurationMs,
          confirmedContinuation: confirmedContinuation,
        );
      }
      // 统一走退役：先 pause+静音再限时释放，判死内核后台释放不等待，
      // 否则后面「自动重新取链 / 换源」的重试永远不会开始。
      await _disposeControllerForSwitch();
      // ★ `await` 之后必须重新检查 mounted：dispose 释放内核可能要几百毫秒，
      //   这期间用户完全可能已经退出播放页（或切集把本页 pop 掉）。
      //   下面几处 `setState` 都在这条 await 之后 —— 漏检会在已销毁的
      //   State 上调 setState，抛 `Null check operator used on a null value`
      //   （栈顶是 framework.dart 的 State.setState）。实测今天报过 6 次，
      //   每次都是「某条线路失败后立刻切集 / 返回」的场景。
      if (seq != _openSeq || !mounted) return false;
      // 加固壳/网盘源的地址是本机 JVM 的 /chunk、/proxy：JVM 已退出或端口没起来时
      // fvp 只会报 invalid or unsupported media。自动重新取链一次（会重起常驻进程）。
      final localSpiderUrl =
          target.url.contains('127.0.0.1') &&
          (target.url.contains('/chunk') || target.url.contains('/proxy'));
      // 4K / 大码率清单经中继初始化超时：再试一次直连上游，避免一直转圈。
      // 自动换线尝试不再占用时间做直连重试，直接交给下一条线路。
      if (!autoAttempt &&
          timedOut &&
          !driveDirect &&
          !bypassRelay &&
          source.url != target.url &&
          _directRetriedEpisode != index) {
        _directRetriedEpisode = index;
        AppLog.w(
          'player',
          '初始化超时，改用直连上游地址重试 index=$index url=${redactUrl(target.url)}',
        );
        setState(() {
          _resolving = true;
          _buffering = true;
          _error = '';
        });
        _toast('线路加载超时，正在尝试直连播放');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return _openEpisode(
          index: index,
          play: target,
          startMs: startMs,
          bypassRelay: true,
          retryOf: seq,
          validateSourceDurationMs: validateSourceDurationMs,
          confirmedContinuation: confirmedContinuation,
        );
      }
      if (!autoAttempt && localSpiderUrl && _mediaRetriedEpisode != index) {
        _mediaRetriedEpisode = index;
        AppLog.w('player', '本机取流地址打不开，自动重新取链一次 index=$index');
        setState(() {
          _resolving = true;
          _error = '';
        });
        _toast('取流进程未就绪，正在重新取链');
        await Future<void>.delayed(const Duration(milliseconds: 800));
        return _openEpisode(
          index: index,
          startMs: startMs,
          retryOf: seq,
          validateSourceDurationMs: validateSourceDurationMs,
          confirmedContinuation: confirmedContinuation,
        );
      }
      // 远程直链被防盗链拒绝（403 / 过期签名）时，fvp 同样只报
      // `invalid or unsupported media`。历史续播复用的是上一次解析出的地址，
      // 旧记录没存请求头、新记录的头也可能过期 —— 重新取一次链即可恢复。
      final mediaOpenFailed =
          e is PlatformException &&
          '$e'.contains('invalid or unsupported media');
      final canResolveAgain =
          index >= 0 &&
          index < _episodes.length &&
          _episodes[index].url.trim().isNotEmpty &&
          _episodes[index].url != target.url &&
          !_looksLikeDashUrl(target.url);
      if (!autoAttempt &&
          mediaOpenFailed &&
          canResolveAgain &&
          _mediaRetriedEpisode != index) {
        _mediaRetriedEpisode = index;
        AppLog.w(
          'player',
          '播放地址打不开，自动重新取链一次 index=$index url=${redactUrl(target.url)}',
        );
        setState(() {
          _resolving = true;
          _buffering = true;
          _error = '';
        });
        _toast('播放地址可能已过期，正在重新获取');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return _openEpisode(
          index: index,
          startMs: startMs,
          retryOf: seq,
          validateSourceDurationMs: validateSourceDurationMs,
          confirmedContinuation: confirmedContinuation,
        );
      }
      _mediaRetriedEpisode = -1;
      // DASH(MPD) 线路：内置内核（libmdk + 随包 ffmpeg 只有 muxer、没有 dashdec）
      // 解不了这种清单，fvp 只会回 "invalid or unsupported media"。这不是
      // 网络或防盗链问题，换线路才有用 —— 给出可操作的说明，而不是英文原文。
      // 实测：wex 的 BiliGuard（高中课堂 / 少儿教育）只下发 dash+xml。
      final dashLine = _looksLikeDashUrl(target.url);
      final message = rejected
          ? '上游服务器返回 HTTP $upstreamStatus，请切换线路或更新订阅'
          : timedOut
          ? '播放器加载超时：该线路可能是 4K / HDR 或编码不受支持，请换线路或改用外部播放器'
          : dashLine
          ? '该线路是 DASH(MPD) 格式，内置播放内核不支持；请切换到其它线路'
          : '播放器打开失败：$e';
      // 走到这里可能已经过若干 async 分支，同样要防止在已销毁的 State 上 setState。
      if (seq != _openSeq || !mounted) return false;
      setState(() {
        _resolving = false;
        _buffering = false;
        _error = message;
      });
      _afterFailure(message, autoAttempt: autoAttempt, startMs: startMs);
      return false;
    }
  }

  /// 看门狗：判定「播放器只在纯顺序读、从不 seek 文件尾」就提前失败。
  ///
  /// 实测依据（2026-11-17 18:11:53，玩偶「嫁金钗」[6.0GB]E08.mkv，夸克直链）：
  ///
  /// ```
  /// 18:11:53  Range bytes=0-          → 8MB
  /// 18:11:55  Range bytes=8388608-    → +32MB
  /// 18:11:59  Range bytes=41943040-   → +32MB
  /// …         每 3~5 秒推进 32MB，25 秒共走到 209MB / 6422MB
  /// 18:12:18  打开失败 TimeoutException after 0:00:25
  /// ```
  ///
  /// mkv 的 Cues 索引在文件尾 6.42GB 处，读不到索引就没有首帧。同一部剧的
  /// mp4（1.3GB）第二个请求就是 `bytes=1398159625-`（正好文件尾），968ms 开画。
  ///
  /// 判据全部来自该样本，留足余量：≥3 条请求、走过 <20%、从未摸尾部。
  ///
  /// ★ 观察窗口从 5 秒缩到 2.5 秒（2026-11-17 20:01:24 实测依据）：
  ///   那台盘的 CDN 当时 32MB 一片只要 0.15~3.3 秒，3 条请求在 **5.3 秒**内
  ///   就凑齐了（日志 `requests=3 … elapsed=5329ms`）。判据是「≥3 条请求」，
  ///   时间只是防止刚起播就误判的下限；5 秒这个数字让每一次要换路的情况都
  ///   白等 1.7 秒。缩到 2.5 秒仍比 3 条请求的自然耗时短得多，不会误伤。
  ({Future<void> future, void Function() cancel, bool Function() fired})
  _watchSequentialOnly(String url) {
    var done = false;
    var hit = false;
    final completer = Completer<void>();
    // ★ 这里**不能**调 PlaySeekProbe.instance.reset()。
    //
    //   连点几集时多个播放器实例共存，每个实例进来都重置一次，会把别的实例
    //   刚写入的样本清掉 —— 计时永远从 0 开始，判据永远不成立。
    //   实测 2026-11-18：单独播放能正常判死（13:15 / 13:16 / 13:31），
    //   而 13:23 连续切三集时三次全部走满 25 秒超时，一次都没判死。
    //
    //   现在探针是滑动时间窗口，靠样本自身过期，不需要也不允许外部重置。
    final timer = Timer.periodic(const Duration(milliseconds: 250), (t) {
      if (done) {
        t.cancel();
        return;
      }
      final snap = PlaySeekProbe.instance;
      if (!snap.looksSequentialOnly()) {
        return;
      }
      hit = true;
      done = true;
      t.cancel();
      AppLog.w('player', '判定为纯顺序读（从不 seek 尾部），提前放弃 ${redactUrl(url)} | $snap');
      if (!completer.isCompleted) completer.complete();
    });
    return (
      future: completer.future,
      cancel: () {
        done = true;
        timer.cancel();
      },
      fired: () => hit,
    );
  }

  /// 网盘直链能初始化，但持续低速/缓冲时改用壳内 `/chunk`。
  ///
  /// 直链超时分支只在「完全打不开」时触发；这里补的是「能播但一直缓冲」：
  /// 夸克/UC/百度的部分 CDN 单连接只有 1~2 MB/s，5.2GB 的 4K mkv 会一直转圈。
  /// 采样 `PlaySpeedMeter.totalBytes`，宽限期 8 秒后连续 4 个样本里至少 3 个
  /// buffering 且 3 个低于 2.5 MB/s，才换路，避免起播/seek 被误判。
  void _watchDriveThroughput({
    required int index,
    required PlayResult target,
    required int startMs,
  }) {
    _driveSlowTimer?.cancel();
    _driveSlowEpisode = index;
    if (_driveSlowSwitchedEpisode == index ||
        !_site.isJarSpider ||
        !PlayPageUnwrap.isRangeThrottledDriveCdn(target.url)) {
      return;
    }
    AppLog.i('player', '网盘直链开始监测下行 index=$index url=${redactUrl(target.url)}');
    final started = DateTime.now();
    var lastAt = started;
    var lastBytes = PlaySpeedMeter.instance.totalBytes;
    var samples = 0;
    var stalls = 0;
    var lowSpeed = 0;

    _driveSlowTimer = Timer.periodic(DriveSlowSwitchPolicy.sampleInterval, (
      timer,
    ) {
      final index = _driveSlowEpisode;
      if (!mounted ||
          index < 0 ||
          _index != index ||
          _error.isNotEmpty ||
          _handedToExternalPlayer) {
        timer.cancel();
        return;
      }
      final now = DateTime.now();
      if (now.difference(started) < DriveSlowSwitchPolicy.warmup) {
        lastAt = now;
        lastBytes = PlaySpeedMeter.instance.totalBytes;
        return;
      }
      final bytes = PlaySpeedMeter.instance.totalBytes;
      final elapsedMs = now.difference(lastAt).inMilliseconds;
      final speed = elapsedMs > 0
          ? (bytes - lastBytes) * 1000 / elapsedMs
          : 0.0;
      lastAt = now;
      lastBytes = bytes;
      // 暂停时不采样；buffering 时 _playing 可能仍为 true。
      if (!_playing && !_buffering) return;
      samples++;
      if (_buffering) stalls++;
      if (speed < DriveSlowSwitchPolicy.lowSpeedBytesPerSecond) lowSpeed++;
      if (DriveSlowSwitchPolicy.shouldSwitch(
        samples: samples,
        stallSamples: stalls,
        lowSpeedSamples: lowSpeed,
        isDriveCdn: true,
        isJarSpider: _site.isJarSpider,
        alreadyRetried: _driveSlowSwitchedEpisode == index,
      )) {
        timer.cancel();
        unawaited(
          _switchDriveToServe(index: index, target: target, startMs: startMs),
        );
      }
    });
  }

  Future<void> _switchDriveToServe({
    required int index,
    required PlayResult target,
    required int startMs,
  }) async {
    if (_driveSwitchDone != null ||
        _driveSlowSwitchedEpisode == index ||
        !_site.isJarSpider ||
        !PlayPageUnwrap.isRangeThrottledDriveCdn(target.url) ||
        index < 0 ||
        index >= _episodes.length) {
      return;
    }
    final done = _driveSwitchDone = Completer<void>();
    final openSeq = _openSeq;
    final lineKey = '${_site.key}|$_flag';
    _driveSlowSwitchedEpisode = index;
    _serveRetriedEpisode = index;
    _driveServePreferred.add(lineKey);
    final resume = _controller?.value.position.inMilliseconds ?? startMs;
    AppLog.w(
      'player',
      '网盘直链持续低速，改用壳内取流 index=$index resume=${resume}ms '
          'url=${redactUrl(target.url)}',
    );
    _toast('网盘直链速度过慢，正在改用壳内取流');
    try {
      final again = await _app.sourceService.replayViaServe(
        site: _site,
        config: _app.config ?? const SiteConfig(),
        flag: _flag,
        rawUrl: _episodes[index].url,
      );
      if (!mounted || _openSeq != openSeq) return;
      if (again == null || !again.playable) {
        _driveServePreferred.remove(lineKey);
        AppLog.w('player', '壳内取流未取到，保持当前直链 index=$index');
        _toast('壳内取流未取到，继续使用当前直链');
        return;
      }
      await _openEpisode(
        index: index,
        play: again,
        startMs: resume,
        retryOf: openSeq,
      );
    } finally {
      _driveSwitchDone = null;
      done.complete();
    }
  }

  Future<PlayResult?> _resolve(int index) async {
    if (index < 0 || index >= _episodes.length) return null;
    final app = _app;
    if (_detail.sourceKey.startsWith('media:')) {
      return app.mediaServers.resolveEpisode(
        _detail.sourceKey,
        _episodes[index].url,
      );
    }
    return resolveSubscriptionEpisode(
      context,
      app,
      _site,
      _flag,
      _episodes[index].url,
    );
  }

  /// 一次播放失败后的收尾：手动播放才触发自动换线，自动尝试由外层继续。
  void _afterFailure(
    String reason, {
    required bool autoAttempt,
    int startMs = 0,
  }) {
    if (autoAttempt) return;
    if (!_app.playerSettings.autoSwitchLine || _ephemeral) {
      _diagEndRequest(RequestOutcome.failed, _lastDiagFailure);
      return;
    }
    // startMs 是这一次打开想要的起播位置；不能拿全局 _position 代替，
    // 否则「上一集播到 30 分钟、这一集取链失败」会把这一集也跳到 30 分钟。
    unawaited(_scheduleAutoSwitch(reason, startMs: startMs));
  }

  /// 当前会话的订阅上下文（上游 C2）：用打开播放器时捕获的
  /// [_sessionProfileId]，为空时兜底 'local-workspace'——当前来源与同站
  /// 线路仍属于同一已知工作区，不应被匹配器判成「旧订阅未知」。
  String get _matchProfileId {
    final id = _sessionProfileId.trim();
    return id.isEmpty ? 'local-workspace' : id;
  }

  /// 固定原始播放目标：同站尝试失败/状态被改写后，跨源仍按最初详情、
  /// 线路、集下标、位置、时长与订阅判断（上游 C2）。位置用
  /// [_lastGoodPositionMs] 兜底，内核报错清零位置时不丢进度。
  /// memberKey 全传 'default'（流光单用户，无成员档案体系）。
  _ContinuationOrigin _captureContinuationOrigin({int startMs = 0}) {
    final detailEpisodes = _detail.episodeList(_flag);
    // 历史快速起播占位单集时 _episodes 与完整详情同下标不是同一集：
    // 把当前选集列表并回详情副本，保证匹配器读到的源集名正确。
    final detail = identical(detailEpisodes, _episodes)
        ? _detail
        : VodDetail(
            id: _detail.id,
            detailRequestId: _detail.detailRequestId,
            name: _detail.name,
            pic: _detail.pic,
            type: _detail.type,
            year: _detail.year,
            area: _detail.area,
            director: _detail.director,
            actor: _detail.actor,
            des: _detail.des,
            remarks: _detail.remarks,
            flags: _detail.flags.contains(_flag)
                ? _detail.flags
                : [..._detail.flags, _flag],
            episodes: {..._detail.episodes, _flag: _episodes},
            folders: _detail.folders,
            sourceKey: _detail.sourceKey,
          );
    final position = startMs > 0
        ? startMs
        : (_lastGoodPositionMs > 0
              ? _lastGoodPositionMs
              : _position.inMilliseconds);
    final duration = _lastGoodDurationMs > 0
        ? _lastGoodDurationMs
        : _duration.inMilliseconds;
    return _ContinuationOrigin(
      detail: detail,
      site: _site,
      flag: _flag,
      index: _index,
      positionMs: position,
      durationMs: duration > 0 ? duration : 0,
      episodeName: _episodeName,
      memberKey: 'default',
      profileId: _matchProfileId,
      subscriptionKey: _sessionProfileId,
      incognito: _ephemeral || _app.playerSettings.incognito,
    );
  }

  /// 当前订阅的关联账本（持久化决定；拒绝过的源不再建议）。
  AssociationBook _associationBookNow(_ContinuationOrigin origin) {
    try {
      return AssociationStore(_app.store).bookFor(
        memberKey: origin.memberKey,
        subscriptionKey: origin.subscriptionKey,
      );
    } catch (_) {
      return AssociationBook();
    }
  }

  Future<void> _recordAssociationDecision({
    required _ContinuationOrigin origin,
    required SourceBean candidateSite,
    required VodDetail candidateDetail,
    required String flag,
    required String episodeName,
    required AssociationState state,
    required bool automatic,
    VodItem? candidateItem,
  }) async {
    if (origin.incognito) return;
    try {
      final store = AssociationStore(_app.store);
      final pairKey = crossSourceAssociationPairKey(
        sourceDetail: origin.detail,
        sourceSiteKey: origin.site.key,
        sourceProfileId: origin.profileId,
        candidateDetail: candidateDetail,
        candidateSiteKey: candidateSite.key,
        candidateItem: candidateItem,
      );
      final canonical = canonicalWorkKey(
        subscriptionKey: origin.subscriptionKey,
        name: origin.detail.name,
        year: origin.detail.year,
        type: origin.detail.type,
      );
      // 决定 ID 必须包含候选条目身份：同站同线路的两个不同条目不能共用一条决定。
      final itemId = candidateItem?.id.trim().isNotEmpty == true
          ? candidateItem!.id.trim()
          : candidateDetail.id;
      final decision = AssociationDecision(
        id:
            '$canonical|${origin.memberKey}|${candidateSite.key}|'
            '${candidateDetail.id}|$itemId|$flag',
        memberKey: origin.memberKey,
        subscriptionKey: origin.subscriptionKey,
        canonicalKey: canonical,
        pairKey: pairKey,
        siteKey: candidateSite.key,
        flag: flag,
        episodeName: episodeName,
        sourceTitle: origin.detail.name,
        sourceSiteKey: origin.site.key,
        sourceFlag: origin.flag,
        sourceEpisodeName: origin.episodeName,
        state: state,
        decidedBy: automatic
            ? AssociationEvidence.trustedMetadata
            : AssociationEvidence.human,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (automatic) {
        // 自动路径只记录可信候选，不写人工事实、不占人工撤销栈。
        if (decision.state != AssociationState.candidate ||
            decision.decidedBy != AssociationEvidence.trustedMetadata) {
          return;
        }
        await store.applyAutomaticSuggestion(
          decision,
          incognito: origin.incognito,
        );
      } else {
        await store.humanDecision(decision, incognito: origin.incognito);
      }
    } catch (e) {
      AppLog.w('player', '保存关联决定失败：$e');
    }
  }

  _PlayerStateSnapshot _capturePlayerSnapshot() => _PlayerStateSnapshot(
    detail: _detail,
    site: _site,
    flag: _flag,
    episodes: _episodes,
    index: _index,
    position: _position,
    duration: _duration,
    error: _error,
    resolving: _resolving,
    buffering: _buffering,
    playing: _playing,
    currentPlay: _currentPlay,
    currentPlayIndex: _currentPlayIndex,
    rate: _rate,
  );

  void _restorePlayerSnapshot(_PlayerStateSnapshot snapshot) {
    if (!mounted) return;
    setState(() {
      _detail = snapshot.detail;
      _site = snapshot.site;
      _flag = snapshot.flag;
      _episodes = snapshot.episodes;
      _index = snapshot.index;
      _position = snapshot.position;
      _duration = snapshot.duration;
      _error = snapshot.error;
      _resolving = snapshot.resolving;
      _buffering = snapshot.buffering;
      _playing = snapshot.playing;
      _currentPlay = snapshot.currentPlay;
      _currentPlayIndex = snapshot.currentPlayIndex;
      _rate = snapshot.rate;
    });
  }

  /// 当前源线路全部失败后，换到其他源的同名资源继续尝试。
  ///
  /// 保留流光「逐条试」骨架，只把同集判定换成上游 C2 的
  /// [resolveSameSiteContinuation]：只接受强阳性唯一同集，歧义/缺集
  /// 绝不按下标回退猜集；起播位置用 suggestedStartMs 并做目标时长校验。
  Future<void> _scheduleAutoSwitch(String reason, {int startMs = 0}) async {
    if (_autoSwitching || !mounted) return;
    if (!_app.playerSettings.autoSwitchLine || _ephemeral) return;
    final done = _autoSwitchDone = Completer<void>();
    final manual = _manualSeq;
    final origin = _captureContinuationOrigin(startMs: startMs);
    try {
      // 旧 controller 必须在下一只初始化前彻底释放；否则 fvp/libmdk 的
      // 销毁与初始化并发会把播放内核拖崩。失败时旧画面也可能还在放。
      await _disposeControllerForSwitch();
      if (!mounted || manual != _manualSeq) return;
      // 当前这条线路已经失败，先记入已尝试集合，避免下一步又切回来。
      _autoTriedAttempts.add(
        _attemptKey(
          origin.site.key,
          origin.detail.id,
          origin.flag,
          origin.episodeName,
        ),
      );
      final associations = _associationBookNow(origin);
      for (final flag in nextLineCandidates(origin.detail.flags, origin.flag)) {
        if (!mounted || manual != _manualSeq) return;
        final episodes = origin.detail.episodeList(flag);
        if (episodes.isEmpty) continue;
        final match = resolveSameSiteContinuation(
          detail: origin.detail,
          sourceFlag: origin.flag,
          sourceIndex: origin.index,
          targetFlag: flag,
          targetEpisodes: episodes,
          positionMs: origin.positionMs,
          profileId: origin.profileId,
          siteKey: origin.site.key,
          sourceDurationMs: origin.durationMs > 0 ? origin.durationMs : null,
          associations: associations,
          memberKey: origin.memberKey,
          incognito: origin.incognito,
          sourceEpisodeName: origin.episodeName,
        );
        // 同站自动换线也只接受强阳性唯一同集；歧义/版本冲突等不自动猜。
        if (match.status != ContinuationStatus.autoPlay ||
            match.chosen == null ||
            match.chosen!.requiresConfirmation) {
          continue;
        }
        final chosen = match.chosen!;
        final index = chosen.episodeIndex;
        if (index < 0 || index >= episodes.length) continue;
        final key = _attemptKey(
          origin.site.key,
          origin.detail.id,
          flag,
          episodes[index].name,
        );
        if (!_autoTriedAttempts.add(key)) continue;
        AppLog.i('player', '自动换线路 ${origin.flag} → $flag index=$index');
        final snapshot = _capturePlayerSnapshot();
        _applyAutoAttempt(origin.site, origin.detail, flag, episodes, index);
        _toast('线路「${origin.flag}」播放失败，正在自动切换…');
        final ok = await _openEpisode(
          index: index,
          startMs: chosen.suggestedStartMs ?? origin.positionMs,
          allowLogin: false,
          autoAttempt: true,
          validateSourceDurationMs: origin.durationMs > 0
              ? origin.durationMs
              : null,
        );
        if (ok) return;
        _restorePlayerSnapshot(snapshot);
        if (!mounted || manual != _manualSeq) return;
      }
      await _tryOtherSources(reason: reason, origin: origin, manual: manual);
    } finally {
      if (identical(_autoSwitchDone, done)) _autoSwitchDone = null;
      if (!done.isCompleted) done.complete();
    }
  }

  /// 当前源没有可用线路时，搜索其他源里同名（优先同年）的资源。
  ///
  /// 保留流光全源搜索 + 同年优先排序 + 逐个候选试播骨架（不做上游
  /// 流式早校验/source_ranking）；每个候选的全部线路一次评估
  /// [resolveCrossSourceContinuation]：autoPlay 直接试播带进度，
  /// needsConfirmation 先收集、等自动候选都试完再弹确认框，
  /// noCandidate 跳过。身份校验不一致绝不回退取第一条。
  Future<void> _tryOtherSources({
    required String reason,
    required _ContinuationOrigin origin,
    required int manual,
  }) async {
    if (!mounted || manual != _manualSeq) return;
    setState(() {
      _resolving = true;
      _buffering = true;
      _error = '';
    });
    _toast('本源线路不可用，正在搜索其他源的《${origin.detail.name}》…');
    // 资源名常带「《…》动漫高清完整版在线观看」这类后缀，直接拿去搜索
    // 和比对会找不到同名资源；先归一成剧名再搜索。
    final searchTitle = ArtworkService.dramaTitle(origin.detail.name).trim();
    final keyword = searchTitle.isEmpty ? origin.detail.name : searchTitle;
    AppLog.i('player', '自动换源搜索 $keyword（资源名 ${origin.detail.name}）');
    final app = _app;
    final filter = app.contentFilter;
    final sites = filter.active
        ? app.usableSites.where((s) => !filter.blocksSource(s)).toList()
        : app.usableSites;
    final stream = app.searchService.search(keyword, sites, autoSwitch: true);
    final fetched = <String, List<VodItem>>{};
    final done = _autoSearchDone = Completer<void>();
    final sub = _autoSearchSub = stream.listen(
      (progress) {
        fetched.clear();
        fetched.addAll(progress.sourceItems);
        if (progress.finished && !done.isCompleted) done.complete();
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    _autoSearchTimer = Timer(const Duration(seconds: 60), () {
      if (!done.isCompleted) done.complete();
    });
    await done.future;
    _autoSearchTimer?.cancel();
    _autoSearchTimer = null;
    try {
      await sub.cancel();
    } catch (_) {}
    if (identical(_autoSearchSub, sub)) _autoSearchSub = null;
    if (identical(_autoSearchDone, done)) _autoSearchDone = null;
    if (!mounted || manual != _manualSeq) return;

    final targetTitle = titleSignature(
      ArtworkService.dramaTitle(origin.detail.name),
    );
    final targetYear = origin.detail.year.trim();
    final candidates = <({SourceBean site, VodItem item})>[];
    final seen = <String>{};
    for (final entry in fetched.entries) {
      if (entry.key == origin.site.key ||
          _autoTriedSources.contains(entry.key)) {
        continue;
      }
      final site = _siteByKey(entry.key);
      if (site == null || !app.isSiteUsable(site)) continue;
      for (final item in entry.value) {
        if (titleSignature(ArtworkService.dramaTitle(item.name)) !=
            targetTitle) {
          continue;
        }
        if (item.id.trim().isEmpty) continue;
        if (!seen.add('${site.key}|${item.id}')) continue;
        candidates.add((site: site, item: item));
      }
    }
    candidates.sort((a, b) {
      final ay = targetYear.isNotEmpty && a.item.year.trim() == targetYear
          ? 0
          : 1;
      final by = targetYear.isNotEmpty && b.item.year.trim() == targetYear
          ? 0
          : 1;
      if (ay != by) return ay - by;
      final an = a.item.name == origin.detail.name ? 0 : 1;
      final bn = b.item.name == origin.detail.name ? 0 : 1;
      return an - bn;
    });
    if (candidates.isEmpty) {
      _autoFail('没有找到其他源的相同片名：$reason');
      return;
    }

    final manualChoices = <_CrossSourceChoice>[];
    void addManualChoice(_CrossSourceChoice choice) {
      final key =
          '${choice.site.key}|${choice.detail.id}|${choice.item?.id ?? ''}|'
          '${choice.flag}|${choice.episodeIndex}|${choice.fromStartOnly}';
      if (manualChoices.any(
        (e) =>
            '${e.site.key}|${e.detail.id}|${e.item?.id ?? ''}|${e.flag}|'
                '${e.episodeIndex}|${e.fromStartOnly}' ==
            key,
      )) {
        return;
      }
      manualChoices.add(choice);
    }

    final originEpisodeCount = origin.detail.episodeList(origin.flag).length;
    for (final candidate in candidates) {
      if (!mounted || manual != _manualSeq) return;
      _autoTriedSources.add(candidate.site.key);
      VodDetail? detail;
      try {
        // 自动换源同样优先于后台搜索：先释放搜索占用的 JAR host。
        app.searchService.cancelActiveRound();
        detail = await app.sourceService.detail(
          candidate.site,
          candidate.item.id,
          name: candidate.item.name,
        );
      } catch (e) {
        AppLog.w('player', '自动换源详情失败 ${candidate.site.key} $e');
      }
      if (!mounted || manual != _manualSeq) return;
      if (detail == null || detail.episodes.isEmpty) continue;
      if (titleSignature(ArtworkService.dramaTitle(detail.name)) !=
          targetTitle) {
        continue;
      }
      // 同名但类型不同（单集电影 ↔ 多集剧集）：不要拿电影去配剧集第 1 集。
      if (originEpisodeCount == 1 &&
          detail.episodes.values.any((list) => list.length > 1)) {
        continue;
      }
      final continuation = resolveCrossSourceContinuation(
        sourceDetail: origin.detail,
        sourceFlag: origin.flag,
        sourceIndex: origin.index,
        sourceSiteKey: origin.site.key,
        sourceProfileId: origin.profileId,
        positionMs: origin.positionMs,
        candidates: [
          CrossSourceCandidate(
            siteKey: candidate.site.key,
            siteName: candidate.site.displayName,
            detail: detail,
            item: candidate.item,
          ),
        ],
        sourceDurationMs: origin.durationMs > 0 ? origin.durationMs : null,
        associations: _associationBookNow(origin),
        memberKey: origin.memberKey,
        incognito: origin.incognito,
      );
      if (continuation.status == ContinuationStatus.autoPlay &&
          continuation.chosen != null &&
          !continuation.chosen!.requiresConfirmation) {
        final chosen = continuation.chosen!;
        // 必须用 candidateIndex 定位实际选中的条目并交叉校验站点；
        // 索引越界/身份不一致时绝不回退取第一条，转人工确认。
        if (chosen.candidateIndex != 0 ||
            chosen.siteKey != candidate.site.key) {
          for (final option in continuation.options) {
            if (option.candidateIndex != 0 ||
                option.siteKey != candidate.site.key) {
              continue;
            }
            addManualChoice(
              _CrossSourceChoice(
                site: candidate.site,
                detail: detail,
                flag: option.flag,
                episodeIndex: option.episodeIndex,
                episodeName: option.episodeName,
                workName: option.workName,
                year: option.year,
                type: option.type,
                message: '候选身份校验不一致，请人工确认来源。',
                suggestedStartMs: option.suggestedStartMs,
                fromStartOnly: option.fromStartOnly,
                requiresRuntimeCheck: option.requiresRuntimeTimelineCheck,
                item: candidate.item,
              ),
            );
          }
          continue;
        }
        final episodes = detail.episodeList(chosen.flag);
        if (chosen.episodeIndex < 0 || chosen.episodeIndex >= episodes.length) {
          continue;
        }
        final key = _attemptKey(
          candidate.site.key,
          detail.id,
          chosen.flag,
          episodes[chosen.episodeIndex].name,
        );
        if (!_autoTriedAttempts.add(key)) continue;
        AppLog.i(
          'player',
          '自动换源 ${candidate.site.key} · ${chosen.flag} '
              'index=${chosen.episodeIndex}',
        );
        final snapshot = _capturePlayerSnapshot();
        _applyAutoAttempt(
          candidate.site,
          detail,
          chosen.flag,
          episodes,
          chosen.episodeIndex,
        );
        _toast('已切换到其他源「${candidate.site.displayName}」·「${chosen.flag}」');
        final ok = await _openEpisode(
          index: chosen.episodeIndex,
          startMs: chosen.suggestedStartMs ?? origin.positionMs,
          allowLogin: false,
          autoAttempt: true,
          validateSourceDurationMs: origin.durationMs > 0
              ? origin.durationMs
              : null,
        );
        if (ok) {
          final strongAuto =
              continuation.raw?.decision == MatchDecision.autoSelect &&
              chosen.match.decision == MatchDecision.autoSelect;
          if (strongAuto) {
            await _recordAssociationDecision(
              origin: origin,
              candidateSite: candidate.site,
              candidateDetail: detail,
              flag: chosen.flag,
              episodeName: chosen.episodeName,
              state: AssociationState.candidate,
              automatic: true,
              candidateItem: candidate.item,
            );
          }
          return;
        }
        _restorePlayerSnapshot(snapshot);
        if (!mounted || manual != _manualSeq) return;
        // 自动候选失败（含时长不兼容被跳过）：把决定权留给用户确认，
        // 同时继续试下一个自动候选。
        addManualChoice(
          _CrossSourceChoice(
            site: candidate.site,
            detail: detail,
            flag: chosen.flag,
            episodeIndex: chosen.episodeIndex,
            episodeName: chosen.episodeName,
            workName: chosen.workName,
            year: chosen.year,
            type: chosen.type,
            message: '自动续播候选未能播放，可确认后重试或从头播放',
            suggestedStartMs: null,
            fromStartOnly: true,
            requiresRuntimeCheck: false,
            item: candidate.item,
          ),
        );
        continue;
      }
      if (continuation.status == ContinuationStatus.needsConfirmation) {
        for (final option in continuation.options) {
          if (option.candidateIndex != 0 ||
              option.siteKey != candidate.site.key) {
            continue;
          }
          addManualChoice(
            _CrossSourceChoice(
              site: candidate.site,
              detail: detail,
              flag: option.flag,
              episodeIndex: option.episodeIndex,
              episodeName: option.episodeName,
              workName: option.workName,
              year: option.year,
              type: option.type,
              message: continuation.message,
              suggestedStartMs: option.suggestedStartMs,
              fromStartOnly: option.fromStartOnly,
              requiresRuntimeCheck: option.requiresRuntimeTimelineCheck,
              item: candidate.item,
            ),
          );
        }
      }
      // noCandidate（含人工拒绝过的关联）：不建议、不回退，继续下一候选。
    }

    if (!mounted || manual != _manualSeq) return;
    if (manualChoices.isNotEmpty) {
      _crossSourceChoiceRejected = false;
      _crossSourceChoiceTimedOut = false;
      final picked = await _showCrossSourceChoiceDialog(
        manualChoices,
        origin: origin,
      );
      if (_crossSourceChoiceRejected) {
        _autoFail('已拒绝该来源的续播关联，不再自动建议');
        return;
      }
      if (_crossSourceChoiceTimedOut) {
        _autoFail('确认续播超时，所有线路和其他源都失败');
        return;
      }
      if (picked != null && mounted && manual == _manualSeq) {
        final choice = picked.choice;
        final episodes = choice.detail.episodeList(choice.flag);
        if (choice.episodeIndex >= 0 && choice.episodeIndex < episodes.length) {
          final key = _attemptKey(
            choice.site.key,
            choice.detail.id,
            choice.flag,
            episodes[choice.episodeIndex].name,
          );
          // 人工确认的重试允许绕过已尝试集合（自动失败过的候选也可能
          // 是时长不兼容被跳过，确认后从头/带校验重试有意义）。
          _autoTriedAttempts.add(key);
          AppLog.i(
            'player',
            '人工确认换源 ${choice.site.key} · ${choice.flag} '
                'index=${choice.episodeIndex} fromStart=${picked.fromStart}',
          );
          final snapshot = _capturePlayerSnapshot();
          _applyAutoAttempt(
            choice.site,
            choice.detail,
            choice.flag,
            episodes,
            choice.episodeIndex,
          );
          final ok = await _openEpisode(
            index: choice.episodeIndex,
            startMs: picked.fromStart
                ? 0
                : (choice.suggestedStartMs ?? origin.positionMs),
            allowLogin: false,
            autoAttempt: true,
            // 人工确认续播：时长不兼容改为从头播并 toast，不整条丢弃。
            confirmedContinuation: !picked.fromStart,
            validateSourceDurationMs: !picked.fromStart
                ? (origin.durationMs > 0 ? origin.durationMs : null)
                : null,
          );
          if (ok) {
            await _recordAssociationDecision(
              origin: origin,
              candidateSite: choice.site,
              candidateDetail: choice.detail,
              flag: choice.flag,
              episodeName: choice.episodeName,
              state: AssociationState.confirmed,
              automatic: false,
              candidateItem: choice.item,
            );
            _toast(
              picked.fromStart
                  ? '已切换「${choice.site.displayName}」并从头播放'
                  : '已确认切换到「${choice.site.displayName}」续播',
            );
            return;
          }
          _restorePlayerSnapshot(snapshot);
        }
      }
    }
    if (!mounted || manual != _manualSeq) return;
    _autoFail(_error.isNotEmpty ? '所有线路和其他源都失败：$_error' : '所有线路和其他源都失败');
  }

  /// 跨源续播确认框（上游 _showCrossSourceChoiceDialog 适配）：
  /// Apple 风格圆角对话框，平板限宽居中；60 秒无人确认自动关闭，
  /// 防无人值守/投屏时挂住（超时走现有失败收尾）。
  Future<({_CrossSourceChoice choice, bool fromStart})?>
  _showCrossSourceChoiceDialog(
    List<_CrossSourceChoice> choices, {
    required _ContinuationOrigin origin,
  }) async {
    final visible = choices.take(6).toList();
    BuildContext? dialogContext;
    final timer = Timer(const Duration(seconds: 60), () {
      _crossSourceChoiceTimedOut = true;
      final ctx = dialogContext;
      if (ctx != null && ctx.mounted) Navigator.of(ctx).pop();
    });
    try {
      return await showDialog<({_CrossSourceChoice choice, bool fromStart})>(
        context: context,
        builder: (ctx) {
          dialogContext = ctx;
          final theme = Theme.of(ctx);
          final maxHeight = MediaQuery.sizeOf(ctx).height * 0.8;
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 24,
            ),
            title: const Text('确认续播来源'),
            content: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (visible.isNotEmpty)
                      Text(
                        visible.first.message,
                        style: theme.textTheme.bodySmall,
                      ),
                    const SizedBox(height: 8),
                    for (final c in visible) ...[
                      Text(
                        '${c.site.displayName} · '
                        '${c.flag.isEmpty ? '默认线路' : c.flag} · '
                        '${c.workName}${c.year.isEmpty ? '' : '（${c.year}）'} · '
                        '${c.episodeName}',
                        style: theme.textTheme.bodyMedium,
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (origin.positionMs > 0)
                            TextButton(
                              key: ValueKey(
                                'cross-source-carry-${c.site.key}-'
                                '${c.detail.id}-${c.flag}-${c.episodeIndex}',
                              ),
                              onPressed: () =>
                                  Navigator.of(ctx)
                                      .pop((choice: c, fromStart: false)),
                              child: const Text('确认续播'),
                            ),
                          TextButton(
                            key: ValueKey(
                              'cross-source-start-${c.site.key}-'
                              '${c.detail.id}-${c.flag}-${c.episodeIndex}',
                            ),
                            onPressed: () =>
                                Navigator.of(ctx)
                                    .pop((choice: c, fromStart: true)),
                            child: const Text('从头播放'),
                          ),
                          TextButton(
                            key: ValueKey(
                              'cross-source-reject-${c.site.key}-'
                              '${c.detail.id}-${c.flag}-${c.episodeIndex}',
                            ),
                            onPressed: () {
                              _crossSourceChoiceRejected = true;
                              unawaited(
                                _recordAssociationDecision(
                                  origin: origin,
                                  candidateSite: c.site,
                                  candidateDetail: c.detail,
                                  flag: c.flag,
                                  episodeName: c.episodeName,
                                  state: AssociationState.rejected,
                                  automatic: false,
                                  candidateItem: c.item,
                                ),
                              );
                              Navigator.of(ctx).pop();
                            },
                            child: const Text('拒绝此关联'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                key: const Key('cross-source-cancel'),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
            ],
          );
        },
      );
    } finally {
      timer.cancel();
    }
  }

  /// 退役当前旧内核：先 pause+静音立刻停掉旧音频，再释放。
  ///
  /// [wait] 是正常内核释放的等待上限；存入 [_controllerDisposePending] 的
  /// 是已限时的 future，创建新内核前 await 它不会无限挂起（562 秒黑屏）。
  /// 判死内核（prepare 阻塞）后台释放、不入 pending、不等待。
  Future<void> _disposeControllerForSwitch({
    Duration wait = const Duration(seconds: 5),
  }) async {
    _cancelBufferTimeout();
    final old = _controller;
    if (old == null) return;
    // 硬筛选和自动换线可能直接等待释放。Android 必须立即触发旧视图卸载，
    // 等 SurfaceView 拆除完成再释放控制器（上游 830f0b1）。
    if (_isAndroid && mounted) {
      setState(() => _controller = null);
    } else {
      _controller = null;
    }
    old.removeListener(_onPlayerValue);
    // 先断开旧画面和声音，再释放其取流会话。即使原生销毁阻塞也不继续播放。
    // 自动换线同理：旧线路的转发会话必须先掐掉，否则它会继续占着带宽。
    LocalRelay.instance.releasePlaySessions();
    // 换线路就是换片：探针窗口同样要清，理由见 _openEpisode 里的说明。
    PlaySeekProbe.instance.reset();
    final dead = _deadControllerPending;
    _deadControllerPending = false;

    Future<void> retire() async {
      if (_isAndroid) {
        await releaseAndroidVideo(old);
        return;
      }
      if (old.value.isInitialized) {
        try {
          await Future.wait<void>([old.pause(), old.setVolume(0)])
              .timeout(const Duration(seconds: 1));
        } catch (_) {
          // 个别后端已经报错；仍继续请求销毁。
        }
      }
      await old.dispose();
    }

    final retirement = retire();
    if (dead) {
      // 看门狗已确认 prepare 阻塞；沿用既有后台释放策略，绝口不等它。
      AppLog.i('player', '跳过已判死内核的释放等待（省 8s），直接打开新地址');
      unawaited(retirement.catchError((_) {}));
      return;
    }
    final future = retirement.timeout(wait).catchError((_) {});
    _controllerDisposePending = future;
    try {
      await future;
    } finally {
      if (identical(_controllerDisposePending, future)) {
        _controllerDisposePending = null;
      }
    }
  }

  void _applyAutoAttempt(
    SourceBean site,
    VodDetail detail,
    String flag,
    List<Episode> episodes,
    int index,
  ) {
    if (!mounted) return;
    setState(() {
      _site = site;
      _detail = detail;
      _flag = flag;
      _episodes = episodes;
      _index = index;
      _currentPlayIndex = null;
      _driveSlowSwitchedEpisode = -1;
      _resolving = true;
      _buffering = true;
      _playing = false;
      _error = '';
      _autoErrorHandled = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      // 换线/换源后按新作品的倍速记忆（没有则全局默认）起播。
      _rate = _preferredRateForDetail(detail);
      _resetSubtitles();
      _danmaku = const [];
      _allDanmaku = const [];
      _danmakuSeq++;
      _danmakuMatch.value = null;
      _audioOptions = const [];
      _activeAudio = null;
      _errorLogged = false;
      _mediaStats = null;
      _resolutionLabel = '';
      _netSmoother.reset();
      _live = false;
    });
  }

  void _autoFail(String message) {
    _diagEndRequest(RequestOutcome.failed, _lastDiagFailure);
    if (!mounted) return;
    setState(() {
      _resolving = false;
      _buffering = false;
      _error = message;
    });
    _toast(message);
  }

  String _attemptKey(
    String siteKey,
    String detailId,
    String flag,
    String episodeName,
  ) => '$siteKey|$detailId|$flag|${episodeSignature(episodeName)}';

  SourceBean? _siteByKey(String key) {
    for (final site in _app.config?.sites ?? const <SourceBean>[]) {
      if (site.key == key) return site;
    }
    return null;
  }

  /// 打开睡眠定时器弹层并应用选择。
  Future<void> _openSleepTimer() async {
    final choice = await showSleepTimerSheet(
      context: context,
      current: _sleepTimer.state,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (choice == null || !mounted) return;
    if (choice.cancel) {
      _sleepTimer.cancel();
      _toast('已关闭睡眠定时');
      return;
    }
    if (choice.atEndOfVideo) {
      _sleepTimer.startAtEndOfVideo();
      _toast('这一集播完后暂停，不会自动连播');
      return;
    }
    final duration = choice.duration;
    if (duration != null) {
      _sleepTimer.startForDuration(duration);
      _toast('${SleepTimer.formatDuration(duration.inMilliseconds)} 后自动暂停');
    }
  }

  void _onCompleted() {
    if (_live) return;
    // 睡眠定时器优先于自动连播：「播完当前视频后暂停」就是让这一集播完后停下，
    // 不能被下面的自动连播逻辑抢先切到下一集。
    if (_sleepTimer.handleVideoEnded()) {
      _controller?.pause();
      _toast('已播完，睡眠定时器已暂停播放');
      return;
    }
    if (_outroFired) return; // 片尾跳过已经接管了切集
    final app = _app;
    if (!app.playerSettings.autoPlayNext) return;
    if (_index + 1 < _episodes.length) {
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        if (mounted) _switchTo(_index + 1);
      });
    }
  }

  Future<void> _switchTo(int index, {bool allowLogin = true}) {
    // 取链 / 打开过程中忽略换集点击，避免并发打开多份。
    if (_resolving) return Future<void>.value();
    if (index != _index) {
      // 新的一集重新开始自动换线记录，避免上一集的失败源被误跳过。
      _autoTriedAttempts.clear();
      _autoTriedSources.clear();
    }
    return _openEpisode(index: index, allowLogin: allowLogin);
  }

  /// 选集面板里手动换线路（上游 C2 _manualSwitchLine 逻辑适配）：
  /// 点的集若被同集定位确认为当前集，带进度切换并做目标时长校验
  /// （时长不兼容改为从头播并 toast，见 [_openEpisode]）；定位歧义且
  /// 点的集在候选里时弹「确认续播线路」对话框；明确点了另一集则按
  /// 用户选择从头播那一集。缺集绝不回退同下标/第 1 集——确认框里
  /// 不提供上游的「同下标从头播放」按钮。
  Future<void> _switchLine(String flag, int index) async {
    if (_resolving) return;
    if (flag == _flag) {
      if (index != _index) await _switchTo(index);
      return;
    }
    final episodes = _detail.episodeList(flag);
    if (index < 0 || index >= episodes.length) return;
    final origin = _captureContinuationOrigin();
    final result = resolveSameSiteContinuation(
      detail: origin.detail,
      sourceFlag: origin.flag,
      sourceIndex: origin.index,
      targetFlag: flag,
      targetEpisodes: episodes,
      positionMs: origin.positionMs,
      profileId: origin.profileId,
      siteKey: origin.site.key,
      sourceDurationMs: origin.durationMs > 0 ? origin.durationMs : null,
      associations: _associationBookNow(origin),
      memberKey: origin.memberKey,
      incognito: origin.incognito,
      sourceEpisodeName: origin.episodeName,
    );
    if (result.status == ContinuationStatus.autoPlay &&
        result.chosen != null &&
        !result.chosen!.requiresConfirmation &&
        result.chosen!.episodeIndex == index) {
      final chosen = result.chosen!;
      await _applyManualLineSwitch(
        flag,
        index,
        startMs: chosen.suggestedStartMs ?? origin.positionMs,
        validateSourceDurationMs: origin.durationMs > 0
            ? origin.durationMs
            : null,
      );
      return;
    }
    final ambiguousOption =
        result.status == ContinuationStatus.needsConfirmation
        ? result.options.where((o) => o.episodeIndex == index).firstOrNull
        : null;
    if (ambiguousOption != null && origin.positionMs > 0) {
      if (!mounted) return;
      final picked = await _showManualLineChoiceDialog(
        flag: flag,
        episodeName: episodes[index].name,
        message: result.message,
      );
      if (picked == null || !mounted) return;
      await _applyManualLineSwitch(
        flag,
        index,
        startMs: picked ? origin.positionMs : 0,
        validateSourceDurationMs: picked && origin.durationMs > 0
            ? origin.durationMs
            : null,
      );
      return;
    }
    // 明确点了另一集（或当前集在目标线路缺失、用户改选了别的集）：
    // 按用户选择从头播放，不猜集、不带旧进度。
    await _applyManualLineSwitch(flag, index, startMs: 0);
  }

  Future<void> _applyManualLineSwitch(
    String flag,
    int index, {
    required int startMs,
    int? validateSourceDurationMs,
  }) async {
    final episodes = _detail.episodeList(flag);
    if (index < 0 || index >= episodes.length) return;
    setState(() {
      _flag = flag;
      _episodes = episodes;
      _index = index;
      _currentPlayIndex = null;
      _error = '';
      _directRetriedEpisode = -1;
      _mediaRetriedEpisode = -1;
      _serveRetriedEpisode = -1;
      _driveSlowSwitchedEpisode = -1;
    });
    _toast('已切换到线路「${flag.isEmpty ? '默认线路' : flag}」');
    await _openEpisode(
      index: index,
      startMs: startMs,
      validateSourceDurationMs: validateSourceDurationMs,
    );
  }

  /// 手动换线歧义确认框：确认续播（带进度、时长校验）或从头播放；
  /// 返回 true=续播，false=从头，null=取消。平板限宽居中。
  Future<bool?> _showManualLineChoiceDialog({
    required String flag,
    required String episodeName,
    required String message,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          title: const Text('确认续播线路'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(message, style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                Text(
                  '${flag.isEmpty ? '默认线路' : flag} · $episodeName',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const Key('continuation-cancel'),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              key: const Key('continuation-from-start'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('从头播放'),
            ),
            TextButton(
              key: const Key('continuation-carry'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认续播'),
            ),
          ],
        );
      },
    );
  }

  void _startSaveTimer() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveProgress(),
    );
  }

  Future<void> _saveProgress() async {
    if (_live) return;
    final app = _app;
    if (_ephemeral) return;
    if (!app.playerSettings.rememberProgress) return;
    if (_duration.inMilliseconds <= 0) return;
    // 媒体服务器切集后按当前集 itemId 写进度，与 recordHistory 的 key 同步，
    // 每集独立历史条目，续播不串集。
    var vodId = _detail.id;
    if (_detail.sourceKey.startsWith('media:') &&
        _index >= 0 &&
        _index < _episodes.length) {
      final itemId = mediaServerItemIdFromUrl(_episodes[_index].url);
      if (itemId.isNotEmpty) vodId = itemId;
    }
    final key = '${_detail.sourceKey}|$vodId';
    await app.updateHistoryProgress(
      key,
      _position.inMilliseconds,
      _duration.inMilliseconds,
    );
  }

  void _showControls() {
    if (!mounted) return;
    setState(() {
      _controls = true;
      _cursorVisible = true;
    });
    _chromeAutoHide.schedule();
  }

  /// 鼠标进入 / 离开顶栏与底栏。
  ///
  /// 进入：取消倒计时，控制栏保持显示；
  /// 离开：重新开始倒计时，行为与「唤出后不作任何操作」一致。
  void _onChromeHover(bool hovering) => _chromeAutoHide.setHovering(hovering);

  /// 鼠标移动的处理。
  ///
  /// 开了「鼠标移动唤出控制栏」（默认）时：移动即唤出顶栏 / 底栏，静止后由
  /// [_chromeAutoHide] 收起——无边框播放器窗口只有顶栏能拖动，必须先点一下才能
  /// 看到顶栏的旧行为等于「想移动窗口得先点一下」。
  ///
  /// 关掉该项时保持旧行为：只负责光标，控制栏收起时光标也跟着隐藏，此时移动
  /// 鼠标必须能看见指针，否则用户既看不到控制栏、也看不到自己在点哪里。
  void _onPointerMove() {
    if (!mounted) return;
    if (_app.playerSettings.chromeOnMouseMove) {
      if (_controls) {
        // 已在显示：移动鼠标算一次交互，重新开始自动收起倒计时。
        _chromeAutoHide.schedule();
        return;
      }
      _showControls();
      return;
    }
    if (_controls) return;
    if (!_cursorVisible) setState(() => _cursorVisible = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_controls) setState(() => _cursorVisible = false);
    });
  }

  /// 缓冲提示：短暂缓冲（不到 350ms）不亮转圈。
  ///
  /// 最大缓冲偏小时，每个分片交界处都可能出现一次很短的 buffering；
  /// 立刻盖一层转圈会让本来只是轻微补帧的播放看起来「一卡一卡」。
  void _cancelBufferTimeout() {
    _bufferTimeout?.cancel();
    _bufferTimeout = null;
    _bufferAnchor = null;
  }

  bool _waitingForData(VideoPlayerController controller) {
    final value = controller.value;
    return mounted &&
        !_exiting &&
        _playbackVisible &&
        identical(_controller, controller) &&
        value.isInitialized &&
        value.isBuffering &&
        value.isPlaying &&
        !value.isCompleted &&
        !value.hasError &&
        _error.isEmpty &&
        !_resolving &&
        !_live &&
        !_ephemeral &&
        !_handedToExternalPlayer &&
        _seekDragTarget == null &&
        _currentPlayIndex == _index;
  }

  /// Windows 网络点播在续播 seek 后可能只报一次 buffering，随后连进度回调也停止。
  /// 计时独立于性能日志；短暂缺数据、暂停或仍在走时的画面不能触发重开。
  void _watchBuffer(VideoPlayerController controller) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    if (!_waitingForData(controller)) {
      if (_bufferTimeout != null) _cancelBufferTimeout();
      return;
    }
    final position = controller.value.position;
    if (_bufferTimeout != null && _bufferAnchor == position) return;
    _cancelBufferTimeout();
    final url = _currentPlay?.url ?? '';
    if (!url.startsWith('https://') && !url.startsWith('http://')) return;
    _bufferAnchor = position;
    final seq = _openSeq;
    // 已有的网盘低速换路优先，避免两个流程同时发起取链。
    final minimum = _driveSlowTimer?.isActive == true ? 20 : 10;
    // 用户调高了预缓冲时，留出时间让内核填满启动缓冲。
    final timeout = (_app.playerSettings.bufferMinSec.ceil() + 5).clamp(
      minimum,
      35,
    );
    _bufferTimeout = Timer(Duration(seconds: timeout), () {
      _bufferTimeout = null;
      if (seq != _openSeq || !_waitingForData(controller)) return;
      if (_autoSwitching ||
          _driveSwitchDone != null ||
          _refreshing ||
          controller.value.position != position) {
        _watchBuffer(controller);
        return;
      }
      final resume = position.inMilliseconds > 0
          ? position.inMilliseconds
          : _lastGoodPositionMs;
      AppLog.w(
        'player',
        '连续缓冲 ${timeout}s 进度未变 index=$_index positionMs=$resume retried=$_bufferRetried',
      );
      if (_bufferRetried) {
        const message = '重新连接后仍未收到播放数据，请重试或切换线路';
        _syncBufferingHint(false);
        unawaited(_disposeControllerForSwitch());
        setState(() {
          _playing = false;
          _buffering = false;
          _error = message;
        });
        _syncSleepInhibitor();
        _afterFailure(message, autoAttempt: false, startMs: resume);
        return;
      }
      _bufferRetried = true;
      _toast('缓冲时间过长，正在从当前进度重新连接');
      // 历史快开有时只有最终地址，没有可用于重新取链的原始条目。
      final placeholder =
          widget.session.isHistoryPlaceholder(_episodes) &&
          widget.session.initialPlay != null;
      unawaited(
        _openEpisode(
          index: _index,
          play: placeholder ? _currentPlay : null,
          startMs: resume,
          allowLogin: false,
          bufferRetry: true,
        ),
      );
    });
  }

  void _syncBufferingHint(bool buffering) {
    if (buffering) {
      if (_bufferingHint || _bufferingHintTimer != null) return;
      _bufferingHintTimer = Timer(const Duration(milliseconds: 350), () {
        _bufferingHintTimer = null;
        if (!mounted || !_buffering) return;
        setState(() => _bufferingHint = true);
      });
    } else {
      _bufferingHintTimer?.cancel();
      _bufferingHintTimer = null;
      if (_bufferingHint) setState(() => _bufferingHint = false);
    }
  }

  /// 播放中阻止系统自动休眠 / 关屏；暂停、出错时立即恢复系统策略。
  void _syncSleepInhibitor() {
    final active = _error.isEmpty && (_playing || _buffering);
    if (active && !_sleepHeld) {
      _sleepHeld = true;
      SleepInhibitor.acquire();
    } else if (!active && _sleepHeld) {
      _sleepHeld = false;
      SleepInhibitor.release();
    }
  }

  /// 单击画面：控制栏在「显示」与「收缩」之间切换。
  ///
  /// 与双击全屏不冲突：两者挂在同一个 GestureDetector 上，Flutter 的手势
  /// 仲裁会等双击判定窗口过去再决定是否派发 onTap —— 快速双击只会进入全屏，
  /// 不会顺带把控制栏切一下。
  void _toggleControls() {
    if (!mounted) return;
    if (_controls) {
      // 收缩：光标一起收，并取消待执行的自动收起倒计时，
      // 否则下次唤出后旧的计时器可能立刻把控制栏又收掉。
      _chromeAutoHide.cancel();
      setState(() {
        _controls = false;
        _cursorVisible = false;
      });
    } else {
      _showControls();
    }
  }

  String _formatRate(double value) => playerFormatRate(value);

  /// 长按画面：按设置临时加速（松开恢复原倍速）。
  ///
  /// 只升不降：普通倍速已经高于长按倍率时保持原速，不显示加速提示。
  Future<void> _startHoldRate() async {
    if (_holdingRate || _controller == null || _live) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final target = _app.playerSettings.holdToSpeedRate;
    if (target <= 0) return;
    final boost = _rate < target ? target : _rate;
    if (boost <= _rate + 0.001) return;
    final generation = ++_holdGeneration;
    _holdingRate = true;
    _rateBeforeHold = _rate;
    _holdAppliedRate = boost;
    if (mounted) setState(() => _rate = boost);
    try {
      await controller.setPlaybackSpeed(boost);
    } catch (_) {
      // 内核拒绝/对象已释放：回滚临时状态，不影响普通倍速。
      if (generation == _holdGeneration) {
        _holdingRate = false;
        _holdAppliedRate = null;
        final back = _rateBeforeHold ?? _app.playerSettings.speed;
        _rateBeforeHold = null;
        if (mounted) setState(() => _rate = back);
      }
      return;
    }
    if (generation != _holdGeneration || !_holdingRate) return;
    _showHoldRateChip();
  }

  /// 轻提示：只在实际加速成功后短亮 0.8 秒；控制栏显示倍率时改为高亮数字。
  void _showHoldRateChip() {
    _holdRateChipTimer?.cancel();
    if (_controls) {
      if (mounted) setState(() => _holdRateChipVisible = false);
      return;
    }
    if (mounted) setState(() => _holdRateChipVisible = true);
    _holdRateChipTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      setState(() => _holdRateChipVisible = false);
    });
  }

  Future<void> _endHoldRate() async {
    if (!_holdingRate) return;
    _holdGeneration++;
    _holdingRate = false;
    _holdRateChipTimer?.cancel();
    _holdRateChipTimer = null;
    _holdAppliedRate = null;
    final back = _rateBeforeHold ?? _app.playerSettings.speed;
    _rateBeforeHold = null;
    if (mounted) {
      setState(() {
        _rate = back;
        _holdRateChipVisible = false;
      });
    }
    await _controller?.setPlaybackSpeed(back);
  }

  /// 切集/换线/退出前终止长按：旧回调不得改变新视频速度。
  void _cancelHoldRate() {
    if (!_holdingRate) return;
    _holdGeneration++;
    _holdingRate = false;
    _holdRateChipTimer?.cancel();
    _holdRateChipTimer = null;
    _holdAppliedRate = null;
    _rateBeforeHold = null;
    if (mounted) setState(() => _holdRateChipVisible = false);
  }

  void _togglePlay() {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      controller.pause();
    } else {
      controller.play();
    }
    _showControls();
  }

  /// 老板键：暂停当前视频；返回是否真的从播放中暂停（原本暂停就不恢复）。
  bool _pauseForBossKey() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return false;
    if (!controller.value.isPlaying) return false;
    controller.pause();
    return true;
  }

  /// 老板键恢复：只有按下前正在播放时才继续播放。
  void _resumeFromBossKey() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (!controller.value.isPlaying) controller.play();
  }

  void _seekBy(Duration delta) {
    if (_live) return;
    final controller = _controller;
    if (controller == null) return;
    final total = controller.value.duration;
    var target = controller.value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (total > Duration.zero && target > total) target = total;
    _seekTo(target);
  }

  void _seekTo(Duration target) {
    if (_live) return;
    final controller = _controller;
    if (controller == null) return;
    final total = controller.value.duration;
    var safe = target;
    if (safe < Duration.zero) safe = Duration.zero;
    if (total > Duration.zero && safe > total) safe = total;
    _cancelBufferTimeout();
    if (safe == Duration.zero) _lastGoodPositionMs = 0;
    _performanceLog?.seek();
    controller.seekTo(safe);
  }

  /// 手机全屏横向滑动：按屏幕宽度映射成进度，松手才真正 seek。
  ///
  /// 手指在画面任意位置左右滑都能用，符合安卓播放器的操作习惯；
  /// 拖动过程中只更新预览 HUD，避免每一帧都向内核发 seek。
  void _onSeekDragStart(DragStartDetails details) {
    if (!_isMobile || _live) return;
    if (_duration <= Duration.zero) return;
    _seekScreens = 0;
    _seekDragBase = _position;
    setState(() => _seekDragTarget = _position);
  }

  void _onSeekDragUpdate(DragUpdateDetails details) {
    if (_seekDragTarget == null || _duration <= Duration.zero) return;
    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    _seekScreens += (details.primaryDelta ?? 0) / width;
    setState(() {
      _seekDragTarget = swipeSeekTarget(_seekDragBase, _duration, _seekScreens);
    });
  }

  void _onSeekDragEnd(DragEndDetails details) {
    final target = _seekDragTarget;
    if (target == null) return;
    setState(() => _seekDragTarget = null);
    _seekTo(target);
  }

  void _onSeekDragCancel() {
    if (_seekDragTarget == null) return;
    setState(() => _seekDragTarget = null);
  }

  /// 横向滑动进度的预览浮层：目标时间 + 相对起点的快进 / 快退量。
  Widget _seekDragHud() {
    final target = _seekDragTarget;
    if (target == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final diff = target - _seekDragBase;
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.74),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      diff.isNegative
                          ? Icons.fast_rewind_rounded
                          : Icons.fast_forward_rounded,
                      color: theme.colorScheme.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_fmt(target)} / ${_fmt(_duration)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${diff.isNegative ? '-' : '+'}${_fmt(diff.abs())}',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> _syncAndroidDeviceState() async {
    if (!_isAndroid) return;
    try {
      final brightness = await _androidDeviceChannel.invokeMethod<num>(
        'getScreenBrightness',
      );
      if (brightness != null && brightness >= 0) {
        _androidBrightness = brightness.toDouble().clamp(0.01, 1.0);
      }
    } catch (_) {}
  }

  /// 手动切方向（播放器里的方向按钮）：锁到横屏或竖屏，并隐藏系统栏。
  ///
  /// 只由用户点按钮触发；进播放器与视频加载都不调这里。
  Future<void> _applyAndroidOrientation({required bool portrait}) async {
    if (!_isAndroid) return;
    if (mounted) {
      setState(() {
        _portraitFullscreen = portrait;
      });
    } else {
      _portraitFullscreen = portrait;
    }
    _landscapeUiApplied = true;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await SystemChrome.setPreferredOrientations(
      portrait
          ? const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ],
    );
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (!_isAndroid) return;
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    // 有意避开系统栏手势区，避免与系统返回或下拉通知栏冲突。
    final topGuard = padding.top + 32 > 48 ? padding.top + 32 : 48.0;
    final bottomGuard = padding.bottom + 32 > 48 ? padding.bottom + 32 : 48.0;
    final dy = details.globalPosition.dy;
    if (dy < topGuard || dy > size.height - bottomGuard) {
      _verticalDragMode = null;
      return;
    }
    _verticalDragMode = details.globalPosition.dx < size.width / 2
        ? 'brightness'
        : 'volume';
    if (_verticalDragMode == 'brightness' && _androidBrightness == null) {
      unawaited(_syncAndroidDeviceState());
    }
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (!_isAndroid || _verticalDragMode == null) return;
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final usableHeight = size.height - padding.top - padding.bottom;
    if (usableHeight <= 0) return;
    final delta = -details.delta.dy / (usableHeight * 0.65);
    if (delta == 0) return;
    if (_verticalDragMode == 'brightness') {
      final cur = _androidBrightness;
      if (cur == null) return;
      final next = (cur + delta).clamp(0.01, 1.0).toDouble();
      _androidBrightness = next;
      _brightnessOverridden = true;
      unawaited(
        _androidDeviceChannel.invokeMethod<void>('setScreenBrightness', next),
      );
      _flashBrightnessHud();
    } else if (_verticalDragMode == 'volume') {
      unawaited(_setVolume(_volume + delta));
      _flashVolumeHud();
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) => _finishVerticalDrag();

  void _onVerticalDragCancel() => _finishVerticalDrag();

  void _finishVerticalDrag() {
    final mode = _verticalDragMode;
    _verticalDragMode = null;
    if (mode == 'volume' && mounted) {
      unawaited(_setVolume(_volume, persist: true));
    }
  }

  void _flashBrightnessHud() {
    _brightnessHudTimer?.cancel();
    if (mounted) {
      setState(() => _brightnessHudVisible = true);
    }
    _brightnessHudTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _brightnessHudVisible = false);
    });
  }

  Widget _androidBrightnessHud() {
    if (!_isAndroid) return const SizedBox.shrink();
    final value = (_androidBrightness ?? 0.5).clamp(0.0, 1.0);
    final icon = value < 0.35
        ? Icons.brightness_low_rounded
        : (value < 0.7
              ? Icons.brightness_medium_rounded
              : Icons.brightness_high_rounded);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 110,
      child: Center(
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: _brightnessHudVisible ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.62),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: Colors.white, size: 18),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 132,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: value,
                        minHeight: 4,
                        backgroundColor: Colors.white24,
                        valueColor: const AlwaysStoppedAnimation(Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${(value * 100).round()}%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  IconData get _volumeIcon {
    if (_volume <= 0.001) return Icons.volume_off_rounded;
    if (_volume < 0.5) return Icons.volume_down_rounded;
    return Icons.volume_up_rounded;
  }

  /// 调播放器自己的音量（0–1），`persist` 为 true 时写入播放设置。
  Future<void> _setVolume(double value, {bool persist = false}) async {
    final volume = value.clamp(0.0, 1.0).toDouble();
    if (_volume > 0.001) _lastVolume = _volume;
    if (mounted) setState(() => _volume = volume);
    await _controller?.setVolume(volume);
    if (!persist) return;
    final app = _app;
    await app.setPlayerSettings(app.playerSettings.copyWith(volume: volume));
  }

  /// 鼠标滚轮：向上加音量，向下减音量（每次一格 5%，与 ↑/↓ 一致）。
  void _onWheelVolume(double dy) {
    if (dy == 0) return;
    unawaited(_setVolume(_volume + (dy < 0 ? 0.05 : -0.05)));
    _flashVolumeHud();
    _showControls();
    _volumeWheelTimer?.cancel();
    _volumeWheelTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      unawaited(_setVolume(_volume, persist: true));
    });
  }

  /// 音量提示：每次调整重置计时，停手 1.2 秒后自动收起。
  void _flashVolumeHud() {
    if (!mounted) return;
    setState(() => _volumeHudVisible = true);
    _volumeHudTimer?.cancel();
    _volumeHudTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _volumeHudVisible = false);
    });
  }

  void _toggleMute() {
    if (_volume > 0.001) {
      unawaited(_setVolume(0, persist: true));
    } else {
      unawaited(
        _setVolume(_lastVolume <= 0.001 ? 1 : _lastVolume, persist: true),
      );
    }
  }

  Future<void> _showVolume() => showVolumeSheet(
    context: context,
    volume: _volume,
    onChanged: (v) => _setVolume(v),
    onCommit: (v) => _setVolume(v, persist: true),
    onToggleMute: _toggleMute,
    hint: '↑ / ↓ 以 5% 步进调节，M 静音；播放器音量与 Windows 系统音量互不影响。',
  );

  void _onNativeFullScreenChanged() {
    if (!mounted || _fsToggling) return;
    final next = windowFullScreen.value;
    if (_fullscreen == next) return;
    setState(() => _fullscreen = next);
  }

  Future<void> _toggleFullscreen() async {
    // 小窗也允许全屏：进入全屏后临时铺满屏幕，退出全屏时窗口恢复成原来的
    // 小窗尺寸，`_mini` 状态保持不变。
    if (_fsToggling) return;
    _fsToggling = true;
    final next = !_fullscreen;
    try {
      // Windows 瞬切：不重置动画，画面不会先黑一帧。其他平台保留压黑淡入，
      // 先把过渡动画归零，窗口切换后的第一帧从黑场开始。
      setState(() {
        _fullscreen = next;
        if (!_fsInstant) _fsAnim.value = 0;
      });
      if (_isMobile) {
        await SystemChrome.setEnabledSystemUIMode(
          next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        );
      } else {
        await setWindowFullscreen(next);
      }
    } catch (e, s) {
      AppLog.e('player', '切换全屏失败', e, s);
      if (mounted) _toast('全屏切换未完成，请重试');
    } finally {
      // 原生窗口调用失败也不能把淡入动画停在黑场；成功与失败都统一归位。
      if (mounted && !_fsInstant) {
        await WidgetsBinding.instance.endOfFrame;
        if (mounted) _fsAnim.forward();
      }
      _fsToggling = false;
    }
  }

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get _isDesktop => !kIsWeb && !_isMobile;

  /// Windows 全屏切换是**瞬时**的：窗口一次切到位，画面全程可见。
  ///
  /// 旧实现用「整屏压黑 + 260ms 淡入」去遮窗口尺寸跳变，但全屏窗口铺满屏幕时
  /// 那一帧纯黑就是「屏幕黑一下」，比尺寸跳变本身更突兀。主流播放器
  /// （PotPlayer / VLC / mpv）全屏都是瞬切、不压黑，这里对齐它们。
  bool get _fsInstant => defaultTargetPlatform == TargetPlatform.windows;

  Future<void> _toggleAlwaysOnTop() async {
    if (!_isDesktop) return;
    final next = !_alwaysOnTop;
    setState(() => _alwaysOnTop = next);
    await setAppWindowAlwaysOnTop(next);
    if (mounted) _toast(next ? '窗口已置顶（仅本次播放生效）' : '已取消窗口置顶');
  }

  Future<void> _toggleMini() => _setMini(!_mini);

  /// 展开 / 收起小窗；[announce] 只在用户手动切换时提示。
  Future<void> _setMini(bool next, {bool announce = true}) async {
    if (!_isDesktop || next == _mini) return;
    if (next && _fullscreen) await _toggleFullscreen();
    if (next) {
      _pinnedBeforeMini = _alwaysOnTop;
      await enterMiniPlayerWindow();
    } else {
      await exitMiniPlayerWindow();
    }
    if (!mounted) return;
    setState(() {
      _mini = next;
      if (next) {
        // 小窗本身始终置顶；顶栏图钉同步为「已置顶」，可在小窗里手动取消。
        _alwaysOnTop = true;
        _controls = false;
      } else {
        _alwaysOnTop = _pinnedBeforeMini;
      }
    });
    // exitMiniPlayerWindow 会把置顶关掉，这里恢复退出小窗后的选择。
    if (!next) await setAppWindowAlwaysOnTop(_alwaysOnTop);
    if (next && announce) _toast('小窗模式：窗口已置顶，点画面显示控制');
  }

  Future<void> _exitPage() async {
    _stopPerformanceLog();
    _diagClosePlayback();
    // 独立窗口关闭后主窗口会重新读盘，先把最后进度落下来。
    try {
      await _saveProgress();
    } catch (_) {}
    _reportClosedProgress();
    final exit = widget.onExit;
    if (exit != null) {
      await exit();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  /// 把最后一次进度交给 [PlayerSession.onClosedProgress]（只报一次）。
  ///
  /// 流转接收端靠它把进度回传给推送方；没真正起播（时长为 0）时不报，
  /// 否则会把推送方的历史拽回 0。
  void _reportClosedProgress() {
    final hook = widget.session.onClosedProgress;
    if (hook == null || _closedProgressReported) return;
    if (!_opened || _duration.inMilliseconds <= 0) return;
    _closedProgressReported = true;
    try {
      hook(_position.inMilliseconds, _duration.inMilliseconds);
    } catch (_) {
      // 回传失败不影响退出播放。
    }
  }

  void _requestExit() => unawaited(_exitPage());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _performanceLog?.lifecycle(state);
    _playbackVisible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    final controller = _controller;
    if (controller != null) _watchBuffer(controller);
    // 切后台、锁屏或窗口失焦：结束长按加速并恢复普通倍速，不留下临时状态。
    if (state != AppLifecycleState.resumed && _holdingRate) {
      unawaited(_endHoldRate());
    }
  }

  @override
  void dispose() {
    _exiting = true;
    WidgetsBinding.instance.removeObserver(this);
    _stopPerformanceLog();
    _timelineTick.dispose();
    _danmakuTick.dispose();
    _danmakuMatch.dispose();
    _detailsTick.dispose();
    _diagClosePlayback();
    _holdRateChipTimer?.cancel();
    _holdRateChipTimer = null;
    _clearIncognitoSubtitleFiles();
    _episodeSheetRevision.dispose();
    // 离开播放器：清掉「正在播放」标志，流转进来时就不会再弹打断确认。
    _app.isPlayingSomething = false;
    // 离开播放器即作废睡眠定时器：它的作用域就是这一集，不该在后台继续倒计时。
    _sleepTimer.dispose();
    _cancelBufferTimeout();
    _bufferingHintTimer?.cancel();
    _brightnessHudTimer?.cancel();
    if (_isAndroid && _brightnessOverridden) {
      unawaited(
        _androidDeviceChannel.invokeMethod<void>('setScreenBrightness', -1.0),
      );
    }
    BossKeyService.instance.unbindPlayer(this);
    if (_opened) _saveProgress();
    _reportClosedProgress();
    // 网盘取流地址指向常驻 JVM 自己的内存服务，离开播放器就回收该进程。
    // 但地址已交给外部播放器时不能回收：Yaozhi MPV / PotPlayer 还在读 /chunk。
    if (_opened && !_handedToExternalPlayer) {
      unawaited(_app.sourceService.jar.stopPlayback());
    }
    _hideTimer?.cancel();
    _initialHideTimer?.cancel();
    _chromeAutoHide.dispose();
    _saveTimer?.cancel();
    _detailsTimer?.cancel();
    _driveSlowTimer?.cancel();
    _driveSlowTimer = null;
    _cancelPendingSkipPick();
    final autoSearchDone = _autoSearchDone;
    if (autoSearchDone != null && !autoSearchDone.isCompleted) {
      autoSearchDone.complete();
    }
    final autoSearchSub = _autoSearchSub;
    if (autoSearchSub != null) unawaited(autoSearchSub.cancel());
    _autoSearchSub = null;
    _autoSearchTimer?.cancel();
    _autoSearchTimer = null;
    if (_sleepHeld) {
      _sleepHeld = false;
      SleepInhibitor.releaseAll();
    }
    if (_mini) unawaited(exitMiniPlayerWindow());
    // 置顶只在本次播放会话内有效：离开播放器时无论如何都复位。
    unawaited(setAppWindowAlwaysOnTop(false));
    _volumeWheelTimer?.cancel();
    _volumeHudTimer?.cancel();
    _fsAnim.dispose();
    _controller?.removeListener(_onPlayerValue);
    if (_isAndroid) {
      // 等 SurfaceView 拆除完成再释放控制器，系统栏/方向也在释放后
      // 恢复，避免解绑期间转屏（上游 830f0b1）。流光无沉浸模式，
      // keepLandscape 恒 false。
      unawaited(
        _androidDisplay.close(
          _controller,
          pending: _controllerDisposePending,
          keepLandscape: false,
          restoreBars: _landscapeUiApplied || _fullscreen,
          restoreOrientation: _opened,
        ),
      );
    } else {
      _controller?.dispose();
    }
    final isDesktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);
    // 离开播放器时恢复系统栏与方向：全屏过的桌面窗口退出全屏，
    // 移动端全屏 / 手动切方向隐藏的系统栏恢复为 edgeToEdge，
    // 锁定的方向解除，交还系统。
    if (_fullscreen && isDesktop) {
      setWindowFullscreen(false);
    } else if (!_isAndroid && _fullscreen && !isDesktop) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else if (!_isAndroid && _landscapeUiApplied && !isDesktop) {
      // 手动切方向隐藏了系统栏，离开播放器恢复（与全屏恢复一致）。
      // Android 走 _androidDisplay.close，释放后再恢复。
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    // 移动端：离开播放器时恢复方向（手动切过方向也解除锁定），交还系统。
    if (_opened && _isMobile && !_isAndroid) {
      unawaited(
        SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]),
      );
    }
    if (_isDesktop) {
      windowFullScreen.removeListener(_onNativeFullScreenChanged);
    }
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // 专用音量键交给系统，避免同时改变系统和播放器音量（上游 #114）。
    if (isSystemVolumeKey(key)) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.space) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(const Duration(seconds: -10));
      _showControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(const Duration(seconds: 10));
      _showControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      unawaited(_setVolume(_volume + 0.05, persist: true));
      _flashVolumeHud();
      _showControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      unawaited(_setVolume(_volume - 0.05, persist: true));
      _flashVolumeHud();
      _showControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
      _flashVolumeHud();
      _showControls();
      return KeyEventResult.handled;
    }
    // F / Enter 都切换全屏：Enter 是遥控器与客厅键盘上最顺手的那个键。
    if (key == LogicalKeyboardKey.keyF ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_fullscreen) {
        _toggleFullscreen();
      } else {
        _requestExit();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyH || key == LogicalKeyboardKey.f1) {
      unawaited(showPlayerKeyHelp(context, live: false));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 播放失败时按片名回主界面做一次全源搜索，方便直接换到其他源。
  void _switchSource() {
    final name = _detail.name.trim();
    if (name.isEmpty) {
      _toast('没有可搜索的片名');
      return;
    }
    final remote = widget.onSwitchSource;
    if (remote != null) {
      unawaited(remote(name));
      return;
    }
    AppScope.of(context).requestSearch(name);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// part 里的 extension 不能直接调用 @protected 的 setState，统一走这里。
  void _setState(VoidCallback fn) => setState(fn);

  void _toast(String message) {
    if (!mounted) return;
    // 播放器底栏是自绘的：默认 fixed SnackBar 会压在进度条和播放键上。
    // 改成悬浮提示，并抬高到底栏上方，效果接近 Android Toast。
    const bottomGap = 150.0;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final gap = (bottomGap + MediaQuery.paddingOf(context).bottom)
        .clamp(24.0, screenHeight * 0.5)
        .toDouble();
    final messenger = ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            height: 1.4,
          ),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.black.withValues(alpha: 0.86),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: EdgeInsets.fromLTRB(24, 0, 24, gap),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  String _fmt(Duration d) => playerFormatDuration(d);

  String _fmtOverlay(Duration d) => playerFormatDurationOverlay(d);

  void _toggleDetails() {
    setState(() => _detailsVisible = !_detailsVisible);
    _startDetailsTimer();
    if (_detailsVisible) _showControls();
    // 记忆开关状态：下次打开播放器沿用这次的选择。
    unawaited(
      _app.setPlayerSettings(
        _app.playerSettings.copyWith(overlayVisible: _detailsVisible),
      ),
    );
  }

  /// 时钟、码率、缓冲这些不是播放器回调驱动，靠每秒重绘。
  void _startDetailsTimer() {
    _detailsTimer?.cancel();
    _detailsTimer = null;
    if (!_detailsVisible) {
      _mediaStats = null;
      _netSmoother.reset();
      _live = false;
      return;
    }
    _updateDetailsStats();
    _detailsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateDetailsStats();
      if (mounted) _detailsTick.value++;
    });
  }

  /// 同步顶栏的分辨率文案。
  ///
  /// 优先用 `VideoPlayerValue.size`；fvp 偶尔不给尺寸，这时只在还没有值时读一次
  /// libmdk 的 MediaInfo 兜底（[_onPlayerValue] 回调很密，不能每次都读）。
  void _syncResolutionLabel(VideoPlayerValue value) {
    final w = value.size.width.round();
    final h = value.size.height.round();
    if (w > 0 && h > 0) {
      final next = '$w×$h';
      if (next != _resolutionLabel) _resolutionLabel = next;
      return;
    }
    if (_resolutionLabel.isNotEmpty) return;
    final stats = _readMediaStats();
    final sw = stats?.width ?? 0;
    final sh = stats?.height ?? 0;
    if (sw > 0 && sh > 0) _resolutionLabel = '$sw×$sh';
  }

  /// 每秒采样一次 fvp MediaInfo，并更新平滑后的网速展示值。
  void _updateDetailsStats() {
    final stats = _readMediaStats();
    _mediaStats = stats;
    _netSmoother.add(stats?.bitRate ?? 0);
  }

  /// 刷新播放（主流播放器行为）：按当前进度重新取链、重建播放器。
  Future<void> _refreshPlayback() async {
    if (_refreshing || _resolving) return;
    final posMs = _position.inMilliseconds;
    _refreshing = true;
    if (mounted) setState(() {});
    _toast('正在刷新播放地址…');
    try {
      await _openEpisode(index: _index, startMs: posMs > 2000 ? posMs : 0);
    } finally {
      _refreshing = false;
      if (mounted) setState(() {});
    }
  }

  PlayPlatform _diagPlatform() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
        return PlayPlatform.windows;
      case TargetPlatform.android:
        return PlayPlatform.android;
      case TargetPlatform.iOS:
        return PlayPlatform.ios;
      case TargetPlatform.macOS:
        return PlayPlatform.macos;
      case TargetPlatform.linux:
        return PlayPlatform.linux;
      case TargetPlatform.fuchsia:
        return kIsWeb ? PlayPlatform.web : PlayPlatform.unknown;
    }
  }

  PlayKernel _diagKernel() {
    if (_mdkEnabled && (!_isAndroid || _app.playerSettings.useFfmpeg)) {
      return PlayKernel.fvpLibmdk;
    }
    if (_useSurfaceView) return PlayKernel.exoPlayer;
    return PlayKernel.unknown;
  }

  void _diagBeginRequest() {
    final recorder = PlayDiagnosisRecorder.instance;
    final startKind = _diagHadRequest ? PlayStartKind.warm : PlayStartKind.cold;
    _diagHadRequest = true;
    _diagRequestId = recorder.beginRequest(
      kind: PlayKind.vod,
      platform: _diagPlatform(),
      kernel: _diagKernel(),
      startKind: startKind,
      ephemeral: _ephemeral,
      memberKey: 'default',
    );
    _diag = null;
    _diagInitialized = false;
    _diagBufferingActive = false;
    _diagLastPositionMs = 0;
    _lastDiagFailure = DiagnoseFailure.unknown;
  }

  _DiagHandle? _diagBeginAttempt(
    int? requestId, {
    required bool retry,
    required bool switched,
  }) {
    if (requestId == null) return null;
    final profile = _app.activeProfileId ?? '';
    // 稳定线路标识：订阅 + 来源 + 线路名，不含当前集下标/临时签名地址。
    final lineIdentity = 'vod|$profile|${_site.key}|$_flag';
    final sourceIdentity = '$profile|${_site.key}';
    final token = PlayDiagnosisRecorder.instance.beginAttempt(
      requestId,
      isRetry: retry,
      isSwitched: switched,
      lineIdentity: lineIdentity,
      sourceIdentity: sourceIdentity,
    );
    final handle = token == null ? null : _DiagHandle(requestId, token);
    _diag = handle;
    _diagInitialized = false;
    _diagBufferingActive = false;
    _diagLastPositionMs = 0;
    return handle;
  }

  /// 以下方法都绑定到调用时捕获的不可变 [diag]，旧异步回调不会读写当前新尝试。
  void _diagStageStart(_DiagHandle? diag, PlayStage stage) {
    diag?.stageStart(stage);
  }

  void _diagStageEnd(
    _DiagHandle? diag,
    PlayStage stage, {
    bool failed = false,
  }) {
    diag?.stageEnd(stage, failed: failed);
  }

  void _diagStageUnknown(_DiagHandle? diag, PlayStage stage) {
    diag?.stageUnknown(stage);
  }

  void _diagTrackBuffering(VideoPlayerValue value) {
    final diag = _diag;
    if (diag == null || !_diagInitialized) return;
    final recorder = PlayDiagnosisRecorder.instance;
    final pos = value.position.inMilliseconds;
    final jumped = (pos - _diagLastPositionMs).abs() > 1500;
    _diagLastPositionMs = pos;
    final active =
        value.isBuffering && _playing && !_resolving && _error.isEmpty;
    if (active && !_diagBufferingActive) {
      _diagBufferingActive = true;
      recorder.markBufferingStart(
        diag.requestId,
        userPaused: !value.isPlaying,
        seeking: jumped || _seekDragTarget != null,
        exiting: false,
        started: true,
      );
    } else if (!active && _diagBufferingActive) {
      _diagBufferingActive = false;
      recorder.markBufferingEnd(diag.requestId);
    }
  }

  void _diagFailAttempt(
    _DiagHandle? diag,
    AttemptOutcome outcome,
    DiagnoseFailure failure,
  ) {
    if (diag == null) return;
    if (identical(diag, _diag)) _lastDiagFailure = failure;
    diag.endAttempt(outcome, failure);
  }

  void _diagFreezeStartup(_DiagHandle? diag) {
    if (diag == null) return;
    diag.freezeStartup();
    if (identical(diag, _diag)) _diagInitialized = true;
  }

  void _diagNotePlaybackFailure() {
    final diag = _diag;
    if (diag == null || !_diagInitialized) return;
    PlayDiagnosisRecorder.instance.notePlaybackFailure(diag.requestId);
    _diagInitialized = false;
    _diagBufferingActive = false;
  }

  void _diagClosePlayback() {
    final diag = _diag;
    if (diag == null) return;
    PlayDiagnosisRecorder.instance.closePlayback(diag.requestId);
    _diagInitialized = false;
    _diagBufferingActive = false;
  }

  void _diagEndRequest(RequestOutcome outcome, DiagnoseFailure failure) {
    final diag = _diag;
    if (diag == null) return;
    PlayDiagnosisRecorder.instance.endRequest(
      diag.requestId,
      outcome: outcome,
      failure: failure,
    );
    _diagInitialized = false;
    _diagBufferingActive = false;
  }

  Future<void> _showPlayDiagnosis() async {
    _performanceLog?.flush(force: true);
    final diag = _diag;
    // 查看时刷新片源信息，避免在播放进度回调里查询原生媒体信息。
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows &&
        !_ephemeral &&
        diag != null &&
        _diagInitialized &&
        _controller?.value.isInitialized == true) {
      final fps = _readMediaStats()?.fps;
      PlayDiagnosisRecorder.instance.setPlaybackRates(
        diag.requestId,
        sourceFps: fps != null && fps > 0 ? fps : null,
        displayRefreshHz: View.of(context).display.refreshRate,
      );
    }
    await showPlayDiagnosisSheet(
      context,
      recorder: PlayDiagnosisRecorder.instance,
      memberKey: 'default',
    );
  }

  /// 长按「详情」：勾选要显示的指标、调整字号，保存到播放设置。
  Future<void> _showDetailsSettings() async {
    final app = _app;
    final result = await showPlayerOverlaySettings(
      context: context,
      title: '播放详情显示',
      metrics: kPlayerOverlayMetrics,
      defaultMetrics: kDefaultPlayerOverlayMetrics,
      selectedMetrics: app.playerSettings.overlayMetrics,
      fontSize: app.playerSettings.overlayFontSize,
    );
    if (result == null) return;
    await app.setPlayerSettings(
      app.playerSettings.copyWith(
        overlayMetrics: result.metrics,
        overlayFontSize: result.fontSize,
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _detailsOverlay(BuildContext context) {
    final settings = _app.playerSettings;
    final fontSize = settings.overlayFontSize.clamp(10.0, 28.0).toDouble();
    final enabled = settings.overlayMetrics.toSet();
    final media = _mediaStats;
    final topLeft = _cornerLines('tl', enabled, fontSize, media);
    final topRight = _cornerLines('tr', enabled, fontSize, media);
    final bottomLeft = _cornerLines('bl', enabled, fontSize, media);
    final bottomRight = _cornerLines('br', enabled, fontSize, media);
    if (topLeft.isEmpty &&
        topRight.isEmpty &&
        bottomLeft.isEmpty &&
        bottomRight.isEmpty) {
      return const SizedBox.shrink();
    }
    final padding = EdgeInsets.fromLTRB(
      18,
      MediaQuery.paddingOf(context).top + (_controls ? 62 : 16),
      18,
      MediaQuery.paddingOf(context).bottom + (_controls ? 108 : 16),
    );
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 220),
          padding: padding,
          child: Stack(
            children: [
              if (topLeft.isNotEmpty)
                Align(
                  alignment: Alignment.topLeft,
                  child: _overlayColumn(topLeft),
                ),
              if (topRight.isNotEmpty)
                Align(
                  alignment: Alignment.topRight,
                  child: _overlayColumn(topRight, end: true),
                ),
              if (bottomLeft.isNotEmpty)
                Align(
                  alignment: Alignment.bottomLeft,
                  child: _overlayColumn(bottomLeft),
                ),
              if (bottomRight.isNotEmpty)
                Align(
                  alignment: Alignment.bottomRight,
                  child: _overlayColumn(bottomRight, end: true),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overlayColumn(List<Widget> lines, {bool end = false}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: end
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: lines,
    );
  }

  List<Widget> _cornerLines(
    String corner,
    Set<String> enabled,
    double fontSize,
    _MediaStats? media,
  ) {
    final lines = <Widget>[];
    for (final metric in kPlayerOverlayMetrics) {
      if (metric.corner != corner || !enabled.contains(metric.id)) continue;
      final text = _metricText(metric.id, media);
      if (text == null || text.isEmpty) continue;
      final title = metric.id == 'title';
      lines.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text(
            text,
            style: TextStyle(
              color: Colors.white,
              fontSize: title ? fontSize + 4 : fontSize,
              fontWeight: title ? FontWeight.w700 : FontWeight.w500,
              height: 1.25,
              shadows: const [Shadow(color: Colors.black87, blurRadius: 4)],
            ),
          ),
        ),
      );
    }
    return lines;
  }

  String? _metricText(String id, _MediaStats? media) {
    final value = _controller?.value;
    switch (id) {
      case 'title':
        return _detail.name;
      case 'episode':
        if (_live) return '直播';
        return _episodeName.isEmpty ? '${_index + 1}集' : _episodeName;
      case 'resolution':
        final w = media?.width ?? value?.size.width.round() ?? 0;
        final h = media?.height ?? value?.size.height.round() ?? 0;
        return w > 0 && h > 0 ? '$w×$h' : null;
      case 'fps':
        final fps = media?.fps ?? 0;
        return fps > 0
            ? '${fps.toStringAsFixed(fps % 1 == 0 ? 0 : 2)} fps'
            : null;
      case 'codec':
        final codec = media?.videoCodec ?? '';
        return codec.isEmpty ? null : codec;
      case 'format':
        final format = media?.format ?? '';
        return format.isEmpty ? null : format;
      case 'source':
        return _site.displayName;
      case 'line':
        return _flag;
      case 'clock':
        final now = DateTime.now();
        final h = now.hour.toString().padLeft(2, '0');
        final m = now.minute.toString().padLeft(2, '0');
        final s = now.second.toString().padLeft(2, '0');
        return '$h:$m:$s';
      case 'progress':
        if (_live) return null;
        return _duration.inMilliseconds > 0
            ? '${_fmtOverlay(_position)}/${_fmtOverlay(_duration)}'
            : null;
      case 'remaining':
        if (_live || _duration.inMilliseconds <= 0) return null;
        final left = _duration - _position;
        return left.isNegative ? null : '-${_fmtOverlay(left)}';
      case 'net':
        // ★ 数据源改成中继的真实转发字节，**显示格式保持原版不变**。
        //
        //   原版读的是 fvp 的 `MediaInfo.bitRate`，那是容器里写的标称码率：
        //   奥德赛 82.2G 那条 Remux 读出来是 0，右下角就一直空着。中继 `/play`
        //   是播放数据的必经之路，在那里数字节才是真正的下行速率。
        //   格式与原版逐字一致（`12.3 Mb/s` / `860 kb/s`），只换数据源；
        //   只有没走中继的线路（fvp 直连）才退回标称码率。
        final relayBytes = PlaySpeedMeter.instance.bytesPerSecond;
        final bits = relayBytes > 0
            ? relayBytes * 8.0
            : _netSmoother.value.toDouble();
        if (bits <= 0) return null;
        return bits >= 1000000
            ? '${(bits / 1000000).toStringAsFixed(1)} Mb/s'
            : '${(bits / 1000).round()} kb/s';
      case 'buffer':
        if (_live) return null;
        final ahead = _bufferedAhead(value);
        return ahead == null ? null : '缓冲 ${ahead.toStringAsFixed(1)}s';
      case 'audio':
        final codec = media?.audioCodec ?? '';
        if (codec.isEmpty) return null;
        final channels = media?.audioChannels ?? 0;
        return channels > 0 ? '$codec ${channels}ch' : codec;
      case 'volume':
        return value == null ? null : '音量 ${(value.volume * 100).round()}%';
      case 'rate':
        return '${_rate.toStringAsFixed(_rate % 1 == 0 ? 0 : 2)}x';
    }
    return null;
  }

  double? _bufferedAhead(VideoPlayerValue? value) => value == null
      ? null
      : playerBufferedAheadSeconds(value.buffered, value.position);

  double _bufferedEndMs() =>
      playerBufferedEndMs(_controller?.value.buffered ?? const []);

  /// 把设置里的「起播预缓冲 / 最大缓冲」写进 fvp（libmdk）内核。
  ///
  /// video_player 没有等价参数，非 fvp 内核时直接跳过。换集时调用一次；
  /// 设置变更由 didChangeDependencies 触发重新下发，当前集立即生效。
  void _applyBufferRange(VideoPlayerController controller) {
    if (!_mdkEnabled) return;
    final settings = _app.playerSettings;
    final minMs = (settings.bufferMinSec * 1000)
        .round()
        .clamp(200, 30000)
        .toInt();
    final maxMs = (settings.bufferMaxSec * 1000)
        .round()
        .clamp(minMs + 500, 120000)
        .toInt();
    try {
      controller.setBufferRange(min: minMs, max: maxMs);
    } catch (_) {
      // 内核未接管时扩展会抛 StateError，退化为内核默认缓冲
    }
  }

  /// 读 fvp 的 MediaInfo：分辨率、帧率、编码、容器与实时码率（当作网速）。
  ///
  /// fvp 未接管时扩展会抛 StateError，读不到就退化为 VideoPlayerValue。
  _MediaStats? _readMediaStats() {
    if (!_mdkEnabled) return null;
    final controller = _controller;
    if (controller == null) return null;
    try {
      final info = controller.getMediaInfo();
      if (info == null) return null;
      final video = (info.video?.isNotEmpty ?? false)
          ? info.video!.first
          : null;
      final audio = (info.audio?.isNotEmpty ?? false)
          ? info.audio!.first
          : null;
      final result = _MediaStats(
        width: video?.codec.width ?? 0,
        height: video?.codec.height ?? 0,
        fps: video?.codec.frameRate ?? 0,
        bitRate: info.bitRate,
        videoCodec: video?.codec.codec ?? '',
        audioCodec: audio?.codec.codec ?? '',
        audioChannels: audio?.codec.channels ?? 0,
        format: info.format ?? '',
      );
      final diag = _diag;
      if (diag != null) {
        PlayDiagnosisRecorder.instance.setMediaBitrate(
          diag.requestId,
          result.bitRate > 0 ? result.bitRate : null,
        );
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  Future<void> _openWithMpv() async {
    if (_openingMpv) return;
    final seq = _openSeq;
    bool current() => mounted && !_exiting && seq == _openSeq;
    _openingMpv = true;
    try {
      final cached = _cachedCurrentPlay;
      final play = cached ?? await _resolve(_index);
      if (play == null || !play.playable) {
        _toast(
          play?.message.isNotEmpty == true ? play!.message : '当前地址无法交给 MPV 播放',
        );
        return;
      }
      if (!await _warmUpExternalPlay(play)) return;
      await _saveProgress();
      final source = _app.preparePlay(play, forceRelay: true, forYaozhi: true);
      AppLog.i(
        'player',
        '交给 Yaozhi MPV 前${cached != null ? '复用当前播放地址' : '重新取链'} '
            'index=$_index 原地址=${redactUrl(play.url)} '
            'MPV地址=${redactUrl(source.url)} len=${source.url.length}',
      );
      if (_detail.sourceKey.startsWith('media:') && source.headers.isNotEmpty) {
        _toast('本机中继未就绪，请继续使用内置播放器');
        return;
      }
      final playlist = source.headers.isEmpty
          ? await _externalPlaylistPath(currentUrl: source.url, forYaozhi: true)
          : null;
      if (!current()) return;
      LocalRelay.instance.revivePlayTarget(play.url);
      _toast('正在等待 Yaozhi MPV 播放窗口…');
      await MpvExtension.instance.open(
        playlist ?? source.url,
        playlist: playlist != null,
        headers: playlist == null ? source.headers : const {},
        startSeconds: playlist == null ? _position.inSeconds : 0,
        isCurrent: current,
      );
      // MPV 已在读本机 /chunk：页面 dispose 时保留取流 JVM，否则外部播放器 404。
      _handedToExternalPlayer = true;
      _app.sourceService.jar.holdPlaybackForExternal();
      if (!mounted) return;
      _toast(
        playlist == null
            ? '已在 Yaozhi MPV 中打开'
            : '已在 Yaozhi MPV 中打开（共 ${_episodes.length} 集选集）',
      );
      // 已经交给外部播放器：退掉内置播放器页，控制器、置顶/小窗状态都随
      // dispose 释放；取流 JVM 由上面的 holdPlaybackForExternal 保活。
      unawaited(_exitPage());
    } catch (e, s) {
      AppLog.e('player', 'Yaozhi MPV 启动失败', e, s);
      if (current()) _toast('$e');
    } finally {
      _openingMpv = false;
    }
  }

  /// 识别直播流：fvp 的 isLive() 优先；拿不到时用时长上限哨兵兜底。
  bool _detectLive(VideoPlayerController controller) {
    if (_mdkEnabled) {
      try {
        if (controller.isLive()) return true;
      } catch (_) {
        // 非 fvp 内核没有 isLive
      }
    }
    return playerLooksLiveByDuration(controller.value.duration);
  }

  Widget _videoView() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.expand();
    }
    final value = controller.value;
    final video = VideoPlayer(
      controller,
      key: _isAndroid ? ObjectKey(controller) : null,
    );
    final aspect = value.aspectRatio <= 0 ? 16 / 9 : value.aspectRatio;
    final width = value.size.width <= 0 ? 1280.0 : value.size.width;
    final height = value.size.height <= 0 ? 720.0 : value.size.height;
    return switch (_fit) {
      PlayerFit.contain => Center(
        child: AspectRatio(aspectRatio: aspect, child: video),
      ),
      PlayerFit.fill => SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(width: width, height: height, child: video),
        ),
      ),
      PlayerFit.cover => ClipRect(
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(width: width, height: height, child: video),
          ),
        ),
      ),
      PlayerFit.ratio169 => Center(
        child: AspectRatio(aspectRatio: 16 / 9, child: video),
      ),
      PlayerFit.ratio43 => Center(
        child: AspectRatio(aspectRatio: 4 / 3, child: video),
      ),
      PlayerFit.original => ClipRect(
        child: Center(
          child: SizedBox(width: width, height: height, child: video),
        ),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final page = _buildPage(context);
    if (!_isAndroid) return page;
    return PopScope<Object?>(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        // 包括系统手势返回。趁 Surface 还在，停止送帧，并作废正在初始化的旧请求。
        _exiting = true;
        _openSeq++;
        final controller = _controller;
        if (controller != null && controller.value.isInitialized) {
          unawaited(controller.pause().catchError((_) {}));
        }
      },
      child: page,
    );
  }

  Widget _buildPage(BuildContext context) {
    // 加载提示独立于控制栏淡入淡出，不能与中央按键或错误面板叠放。
    final showError = _error.isNotEmpty && !_buffering;
    final showLoading = !showError && (_bufferingHint || _resolving);
    return Scaffold(
      backgroundColor: Colors.black,
      body: AnimatedBuilder(
        animation: _fsAnim,
        builder: (context, child) {
          // 只做合成层过渡，不对整页做 Opacity/saveLayer，
          // 4K 视频全屏时也不会掉帧。
          final t = Curves.easeOutCubic.transform(_fsAnim.value);
          // Windows：瞬切，不压黑也不缩放 —— 画面全程可见，与 PotPlayer / VLC
          // 等主流播放器一致。全屏窗口铺满屏幕时，一帧纯黑就是「屏幕黑一下」，
          // 比窗口尺寸跳变本身更突兀，所以这里不再盖黑场。
          final dim = _fsInstant ? 0.0 : 1 - t;
          // 过渡动画静止时 scale 恒为 1.0，不必再包一层 Transform：省掉视频上
          // 的变换层（安卓 SurfaceView 平台视图被套变换会多一层 mutator）。
          final animating = _fsAnim.value < 1;
          final content = _fsInstant || !animating
              ? (child ?? const SizedBox.expand())
              : Transform.scale(
                  scale: _fullscreen ? 1.045 - 0.045 * t : 0.955 + 0.045 * t,
                  alignment: Alignment.center,
                  child: child,
                );
          return Stack(
            fit: StackFit.expand,
            children: [
              content,
              if (dim > 0)
                IgnorePointer(
                  child: ColoredBox(color: Colors.black.withValues(alpha: dim)),
                ),
            ],
          );
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: _onKey,
          child: Listener(
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent) return;
              _onWheelVolume(event.scrollDelta.dy);
            },
            child: MouseRegion(
              cursor: _cursorVisible
                  ? MouseCursor.defer
                  : SystemMouseCursors.none,
              onEnter: (_) => _chromeAutoHide.setPointerOutside(false),
              onExit: (_) => _chromeAutoHide.setPointerOutside(true),
              // 鼠标移动只维持光标可见，不唤出控制栏（单击才唤出）。
              onHover: (_) => _onPointerMove(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    // 单击切换控制栏；双击执行设定动作（暂停/继续或全屏）。二者由 Flutter 手势仲裁区分：
                    // 双击判定窗口内的第二次点击会取消 onTap，因此快速双击不会
                    // 顺带把控制栏切一下。
                    // opaque：加载中/无控制栏时子级（进度圈、弹幕层）不吸收点击，
                    // 默认的 deferToChild 会导致单击落空、无法唤出控制栏返回。
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleControls,
                    onDoubleTap: !_live && _app.playerSettings.doubleTapPlayback
                        ? _togglePlay
                        : () => unawaited(_toggleFullscreen()),
                    // 手机：画面任意位置左右滑动 = 拖动进度（松手后 seek）。
                    onHorizontalDragStart: _isMobile ? _onSeekDragStart : null,
                    onHorizontalDragUpdate: _isMobile
                        ? _onSeekDragUpdate
                        : null,
                    onHorizontalDragEnd: _isMobile ? _onSeekDragEnd : null,
                    onHorizontalDragCancel: _isMobile
                        ? _onSeekDragCancel
                        : null,
                    onVerticalDragStart: _isAndroid
                        ? _onVerticalDragStart
                        : null,
                    onVerticalDragUpdate: _isAndroid
                        ? _onVerticalDragUpdate
                        : null,
                    onVerticalDragEnd: _isAndroid ? _onVerticalDragEnd : null,
                    onVerticalDragCancel: _isAndroid
                        ? _onVerticalDragCancel
                        : null,
                    onLongPressStart: (_) => _startHoldRate(),
                    onLongPressEnd: (_) => _endHoldRate(),
                    onLongPressCancel: _endHoldRate,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _videoView(),
                        ListenableBuilder(
                          listenable: _danmakuTick,
                          builder: (context, _) => DanmakuOverlay(
                            items: _danmaku,
                            position:
                                _position +
                                Duration(
                                  milliseconds:
                                      (_app.danmakuSettings.offset * 1000)
                                          .round(),
                                ),
                            enabled: _danmakuEnabled && !_live && !_mini,
                            playing: _playing && !_buffering && !_resolving,
                            rate: _rate,
                            fontSize: _app.danmakuSettings.fontSize,
                            opacity: _app.danmakuSettings.opacity,
                            speed: _app.danmakuSettings.speed,
                            density: _app.danmakuSettings.density,
                            regionRatio: _app.danmakuSettings.regionRatio,
                          ),
                        ),
                        if (showLoading)
                          const IgnorePointer(
                            child: Center(
                              child: DecoratedBox(
                                key: ValueKey('player-loading'),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.all(14),
                                  child: SizedBox.square(
                                    dimension: 32,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 3,
                                      strokeCap: StrokeCap.round,
                                      semanticsLabel: '正在加载视频',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (showError)
                          Center(
                            child: Container(
                              margin: const EdgeInsets.all(28),
                              padding: const EdgeInsets.all(22),
                              constraints: const BoxConstraints(maxWidth: 520),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: Colors.white70,
                                    size: 36,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _error,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      height: 1.5,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 10,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      FilledButton.tonalIcon(
                                        onPressed: () => _openEpisode(
                                          index: _index,
                                          startMs: _position.inMilliseconds,
                                        ),
                                        icon: const Icon(Icons.refresh_rounded),
                                        label: const Text('重试'),
                                      ),
                                      if (!_ephemeral)
                                        FilledButton.tonalIcon(
                                          onPressed: _switchSource,
                                          icon: const Icon(
                                            Icons.swap_horiz_rounded,
                                          ),
                                          label: const Text('换源'),
                                        ),
                                      FilledButton.tonalIcon(
                                        key: const Key(
                                          'player-error-diagnosis',
                                        ),
                                        onPressed: _showPlayDiagnosis,
                                        icon: const Icon(
                                          Icons.monitor_heart_outlined,
                                        ),
                                        label: const Text('本次播放诊断'),
                                      ),
                                      if (_mpvReady)
                                        FilledButton.tonalIcon(
                                          onPressed: _openWithMpv,
                                          icon: const Icon(
                                            Icons.open_in_new_rounded,
                                          ),
                                          label: const Text('用 MPV 播放'),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 110,
                          child: Center(
                            child: VolumeHud(
                              volume: _volume,
                              visible: _volumeHudVisible,
                            ),
                          ),
                        ),
                        if (_holdRateChipVisible &&
                            !_controls &&
                            _holdAppliedRate != null)
                          Positioned(
                            top: MediaQuery.paddingOf(context).top + 10,
                            right: 12,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                key: const ValueKey('hold-rate-chip'),
                                decoration: const BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(12),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  // 用字体图标而不是 emoji：电视/Android 上 emoji
                                  // 字形差异大，避免出现方框或缺字。
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.fast_forward_rounded,
                                        color: Colors.white,
                                        size: 14,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        _formatRate(_holdAppliedRate!),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        _seekDragHud(),
                        _androidBrightnessHud(),
                        if (_detailsVisible && !_mini)
                          ListenableBuilder(
                            listenable: _detailsTick,
                            builder: (context, _) => _detailsOverlay(context),
                          ),
                      ],
                    ),
                  ),
                  // 控制层（顶栏 / 中央播放 / 底栏）与画面手势层平级，不再包在
                  // 全屏 GestureDetector 里：按钮点按直接落到按钮上，不再与页面
                  // 的单击/双击/拖动/长按进同一个手势仲裁池。390 宽屏上底栏方向
                  // 按钮点不到，就是仲裁把点按吞了（测试里播放器打不开、处在报
                  // 错态时尤其明显）。视觉层叠不变（控制层仍在最上层）；空处点
                  // 按会穿过控制层（Stack 空处不占点击）落到下面的手势层，单击
                  // 唤出/收起不变；控制栏收起时 IgnorePointer 让点按全部穿过。
                  Positioned.fill(
                    child: PlayerChromeVisibility(
                      visible: _controls,
                      child: Stack(
                        children: [
                          _topBar(context),
                          if (!_mini && !showLoading && !showError)
                            Center(
                              child: Row(
                                key: const ValueKey('player-center-controls'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!_live)
                                    _roundButton(
                                      icon: _isMobile
                                          ? Icons.skip_previous_rounded
                                          : Icons.replay_10_rounded,
                                      onTap: _isMobile
                                          ? (_index > 0
                                                ? () => _switchTo(_index - 1)
                                                : null)
                                          : () => _seekBy(
                                              const Duration(seconds: -10),
                                            ),
                                    ),
                                  if (!_live) const SizedBox(width: 22),
                                  _roundButton(
                                    icon: _playing
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 64,
                                    onTap: _togglePlay,
                                  ),
                                  if (!_live) const SizedBox(width: 22),
                                  if (!_live)
                                    _roundButton(
                                      icon: _isMobile
                                          ? Icons.skip_next_rounded
                                          : Icons.forward_10_rounded,
                                      onTap: _isMobile
                                          ? (_index + 1 < _episodes.length
                                                ? () => _switchTo(_index + 1)
                                                : null)
                                          : () => _seekBy(
                                              const Duration(seconds: 10),
                                            ),
                                    ),
                                ],
                              ),
                            ),
                          ListenableBuilder(
                            listenable: _timelineTick,
                            builder: (context, _) => _bottomBar(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final mini = _mini;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      // 鼠标停在这条栏上时保持显示，移开后再倒计时收起（见 _onChromeHover）。
      child: MouseRegion(
        onEnter: (_) => _onChromeHover(true),
        onExit: (_) => _onChromeHover(false),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            8,
            MediaQuery.paddingOf(context).top + 8,
            12,
            24,
          ),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xCC000000), Colors.transparent],
            ),
          ),
          // 播放器页没有自绘标题栏，顶栏这一行同时作为窗口拖拽区。
          // 沉浸观影与全屏都是独占屏幕，拖动没有意义（会把全屏窗口拽成普通窗口）。
          child: windowDragArea(
            Row(
              children: [
                if (!mini)
                  IconButton(
                    onPressed: _requestExit,
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      HoverMarqueeText(
                        _detail.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      HoverMarqueeText(
                        '${_live ? '直播' : (_episodeName.isEmpty ? '正片' : _episodeName)} · ${_site.displayName} · $_flag'
                        '${_resolutionLabel.isEmpty ? '' : ' · $_resolutionLabel'}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_isDesktop)
                  IconButton(
                    tooltip: _alwaysOnTop ? '取消窗口置顶' : '窗口置顶（仅本次播放）',
                    onPressed: _toggleAlwaysOnTop,
                    icon: _alwaysOnTop
                        ? const Icon(
                            Icons.push_pin_rounded,
                            color: Colors.white,
                          )
                        : const Icon(
                            Icons.push_pin_outlined,
                            color: Colors.white,
                          ),
                  ),
                if (_isDesktop)
                  IconButton(
                    tooltip: _mini ? '回归正常窗口' : '小窗播放（始终置顶）',
                    onPressed: _toggleMini,
                    icon: _mini
                        ? const Icon(
                            Icons.open_in_full_rounded,
                            color: Colors.white,
                          )
                        : const Icon(
                            Icons.picture_in_picture_alt_outlined,
                            color: Colors.white,
                          ),
                  ),
                if (!mini && defaultTargetPlatform == TargetPlatform.android)
                  IconButton(
                    tooltip: _sleepTimer.active
                        ? '睡眠定时：${sleepTimerBadge(_sleepTimer.state, DateTime.now().millisecondsSinceEpoch)}'
                        : '睡眠定时',
                    onPressed: _openSleepTimer,
                    icon: Icon(
                      _sleepTimer.active
                          ? Icons.bedtime_rounded
                          : Icons.bedtime_outlined,
                      color: _sleepTimer.active
                          ? Theme.of(context).colorScheme.primary
                          : Colors.white,
                    ),
                  ),
                if (!mini)
                  IconButton(
                    tooltip: '播放列表',
                    onPressed: _showEpisodes,
                    icon: const Icon(
                      Icons.format_list_bulleted_rounded,
                      color: Colors.white,
                    ),
                  ),
                // 最小化到任务栏：只在桌面窗口有意义（移动端没有窗口，
                // 全屏时缩下去会让人以为播放器崩了）。
                if (!mini && hasCustomWindowChrome && !_fullscreen)
                  IconButton(
                    tooltip: '最小化',
                    onPressed: () => unawaited(minimizeAppWindow()),
                    icon: const Icon(Icons.remove_rounded, color: Colors.white),
                  ),
                if (!mini && hasCustomWindowChrome)
                  IconButton(
                    tooltip: '退出软件',
                    onPressed: closeAppWindow,
                    icon: const Icon(
                      Icons.power_settings_new_rounded,
                      color: Colors.white,
                    ),
                  ),
              ],
            ),
            enabled: !_fullscreen,
          ),
        ),
      ),
    );
  }

  /// 直播时替代进度条的一行：红点 + 直播 + 实时。
  Widget _liveHeadline() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: Colors.redAccent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            '直播',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Text(
            '实时',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.38),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }

  /// 小窗底栏只保留暂停和下一集，避免 480×292 里塞满按钮。
  Widget _miniBottomBar(BuildContext context) {
    final canNext = !_live && _index + 1 < _episodes.length;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          14,
          24,
          14,
          MediaQuery.paddingOf(context).bottom + 10,
        ),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xDD000000), Colors.transparent],
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: _playing ? '暂停' : '播放',
              onPressed: _togglePlay,
              iconSize: 34,
              icon: Icon(
                _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 36),
            IconButton(
              tooltip: '下一集',
              onPressed: canNext ? () => _switchTo(_index + 1) : null,
              iconSize: 34,
              icon: Icon(
                Icons.skip_next_rounded,
                color: canNext ? Colors.white : Colors.white24,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context) {
    if (_mini) return _miniBottomBar(context);
    final total = _duration.inMilliseconds <= 0 ? 1 : _duration.inMilliseconds;
    final value = _position.inMilliseconds.clamp(0, total).toDouble();
    // 平板 / 横屏大宽：文字按钮加大点击目标（图标与字号同步放大）。
    final tablet = Responsive.isTabletContext(context);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      // 与顶栏一致：鼠标停在这条栏上时不自动收起。
      child: MouseRegion(
        onEnter: (_) => _onChromeHover(true),
        onExit: (_) => _onChromeHover(false),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            14,
            30,
            14,
            MediaQuery.paddingOf(context).bottom + 10,
          ),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xDD000000), Colors.transparent],
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_live)
                _liveHeadline()
              else
                Row(
                  children: [
                    Text(
                      _fmt(_position),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                    Expanded(
                      // 进度条右键一次点选即生效：开头 5 分钟内取片头、结尾 5 分钟内取片尾；
                      // 右键双击则清除本资源的记录。
                      child: LayoutBuilder(
                        builder: (_, constraints) => Listener(
                          onPointerDown: (event) {
                            if (event.kind != PointerDeviceKind.mouse) return;
                            if ((event.buttons & kSecondaryMouseButton) != 0) {
                              _onProgressSecondaryDown(
                                width: constraints.maxWidth,
                                dx: event.localPosition.dx,
                              );
                              return;
                            }
                            // 左键按下（拖动 / 跳转）就放弃还没执行的右键取点。
                            _cancelPendingSkipPick();
                          },
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              // 已缓冲区间：画在轨道下方，位置与 Slider 可见轨道对齐
                              // （两端各内缩 overlay 半径 12）。
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _BufferedBarPainter(
                                      played: total <= 0
                                          ? 0
                                          : (value / total).clamp(0.0, 1.0),
                                      buffered: total <= 0
                                          ? 0
                                          : (_bufferedEndMs() / total).clamp(
                                              0.0,
                                              1.0,
                                            ),
                                      inset: 12,
                                    ),
                                  ),
                                ),
                              ),
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 12,
                                  ),
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white24,
                                  thumbColor: Colors.white,
                                ),
                                child: Slider(
                                  value: value,
                                  max: total.toDouble(),
                                  onChanged: (v) => setState(
                                    () => _position = Duration(
                                      milliseconds: v.round(),
                                    ),
                                  ),
                                  onChangeEnd: (v) => _seekTo(
                                    Duration(milliseconds: v.round()),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Text(
                      _fmt(_duration),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              // 控制条按可用宽度自适应：
              //   · 宽屏原样铺开：左侧播放控制贴左，右侧功能组贴右；
              //   · 窄屏（分屏 / 小窗口）自动收起文字标签，只留图标；
              //   · 仍然放不下时只让右侧功能组在自己的可用宽度内横向滚动。
              //
              // ★ 不能把整条 Row 包进横向 SingleChildScrollView：滚动视图给
              //   Row 的是无界宽度，Row 会退化成 shrink-wrap 并被父级 Column
              //   居中，表现为「左边不靠左、右边不靠右、全屏时全挤在中间」；
              //   Row 里的 Expanded 在无界宽度下也会失效，图标互相压住。
              //   必须让 Row 拿到有界宽度，只把需要滚动的子组放进滚动视图。
              //
              // 修的是「窗口最小宽度被这排固定宽度按钮顶到 920px、
              // 导致 Windows 分屏分不了」——以前靠窗口不能缩小来掩盖溢出，
              // 现在把伸缩交给布局本身。
              LayoutBuilder(
                builder: (context, barConstraints) {
                  // 每个 IconButton 约 48，文字按钮约 90~110，7 个 _barAction
                  // 各约 70。实测全展开约 900+，低于 1000 就先收文字。
                  final compact = barConstraints.maxWidth < 1000;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (!_isMobile && !_live)
                        IconButton(
                          tooltip: '上一集',
                          onPressed: _index > 0
                              ? () => _switchTo(_index - 1)
                              : null,
                          icon: Icon(
                            Icons.skip_previous_rounded,
                            color: _index > 0 ? Colors.white : Colors.white24,
                          ),
                        ),
                      if (!_isMobile)
                        IconButton(
                          tooltip: _playing ? '暂停' : '播放',
                          onPressed: _togglePlay,
                          icon: Icon(
                            _playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.white,
                          ),
                        ),
                      if (!_isMobile && !_live)
                        IconButton(
                          tooltip: '下一集',
                          onPressed: _index + 1 < _episodes.length
                              ? () => _switchTo(_index + 1)
                              : null,
                          icon: Icon(
                            Icons.skip_next_rounded,
                            color: _index + 1 < _episodes.length
                                ? Colors.white
                                : Colors.white24,
                          ),
                        ),
                      IconButton(
                        tooltip: '刷新（重新取流）',
                        onPressed: (_refreshing || _resolving)
                            ? null
                            : _refreshPlayback,
                        icon: _refreshing
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    Colors.white,
                                  ),
                                ),
                              )
                            : Icon(
                                Icons.refresh_rounded,
                                color: (_resolving || _index < 0)
                                    ? Colors.white24
                                    : Colors.white,
                              ),
                      ),
                      IconButton(
                        tooltip: '音量 ${(_volume * 100).round()}%（↑/↓ 调节）',
                        onPressed: _showVolume,
                        icon: Icon(_volumeIcon, color: Colors.white),
                      ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                if (_qualityOptions.length > 1)
                                  Tooltip(
                                    message: '清晰度 · $_qualitySummary',
                                    child: _barAction(
                                      icon: Icons.high_quality_outlined,
                                      label: _qualitySummary == '默认'
                                          ? '清晰度'
                                          : _qualitySummary,
                                      active: true,
                                      onTap: _showQuality,
                                      compact: compact,
                                      largeTargets: tablet,
                                    ),
                                  ),
                                if (!_live)
                                  Tooltip(
                                    message: '弹幕：点击开关，长按调节速度 / 屏占 / 屏蔽词',
                                    child: _barAction(
                                      icon: Icons.chat_bubble_outline_rounded,
                                      label: '弹幕',
                                      active: _danmakuEnabled,
                                      onTap: _toggleDanmaku,
                                      compact: compact,
                                      largeTargets: tablet,
                                      onLongPress: _showDanmakuPanel,
                                    ),
                                  ),
                                if (_mdkEnabled && !_live)
                                  _barAction(
                                    icon: Icons.subtitles_outlined,
                                    label: '字幕',
                                    active: _subtitleStatus.isNotEmpty,
                                    onTap: _showSubtitlePanel,
                                    compact: compact,
                                    largeTargets: tablet,
                                  ),
                                // 多音轨的视频直接给入口，不用再进「播放设置」里翻。
                                if (_mdkEnabled &&
                                    !_live &&
                                    _audioOptions.length > 1)
                                  _barAction(
                                    icon: Icons.graphic_eq_rounded,
                                    label: '音轨',
                                    onTap: _showAudioTracks,
                                    compact: compact,
                                    largeTargets: tablet,
                                  ),
                                if (!_live && _isMobile) ...[
                                  Tooltip(
                                    message: _skipIntro > 0
                                        ? '点按以当前进度覆盖片头，长按精确调整/清除${_skipInheritedFrom.isEmpty ? '' : '（来自$_skipInheritedFrom）'}'
                                        : '点按以当前进度设为片头，长按精确设置',
                                    child: _barAction(
                                      icon: Icons.first_page_rounded,
                                      label: _skipIntro > 0
                                          ? '片头 ${_fmt(Duration(seconds: _skipIntro))}'
                                          : '片头',
                                      active: _skipIntro > 0,
                                      onTap: _markSkipIntroFromCurrent,
                                      compact: compact,
                                      largeTargets: tablet,
                                      onLongPress: _showSkipSettings,
                                    ),
                                  ),
                                  Tooltip(
                                    message: _skipOutro > 0
                                        ? '点按以当前剩余时长覆盖片尾，长按精确调整/清除${_skipInheritedFrom.isEmpty ? '' : '（来自$_skipInheritedFrom）'}'
                                        : '点按以当前剩余时长设为片尾，长按精确设置',
                                    child: _barAction(
                                      icon: Icons.last_page_rounded,
                                      label: _skipOutro > 0
                                          ? '片尾 ${_fmt(Duration(seconds: _skipOutro))}'
                                          : '片尾',
                                      active: _skipOutro > 0,
                                      onTap: _markSkipOutroFromCurrent,
                                      compact: compact,
                                      largeTargets: tablet,
                                      onLongPress: _showSkipSettings,
                                    ),
                                  ),
                                ] else if (!_live)
                                  Tooltip(
                                    message: '跳过片头 / 片尾：${_skipSummary()}',
                                    child: _barAction(
                                      icon: Icons.content_cut_rounded,
                                      label: '跳过',
                                      active: _skipIntro > 0 || _skipOutro > 0,
                                      onTap: _showSkipSettings,
                                      compact: compact,
                                      largeTargets: tablet,
                                    ),
                                  ),
                                _barAction(
                                  icon: Icons.analytics_outlined,
                                  label: '详情',
                                  active: _detailsVisible,
                                  onTap: _toggleDetails,
                                  compact: compact,
                                  largeTargets: tablet,
                                  onLongPress: _showDetailsSettings,
                                ),
                                IconButton(
                                  tooltip: '播放设置（画面比例 / 音轨 / 外部播放器）',
                                  onPressed: _showPlaybackSettings,
                                  icon: const Icon(
                                    Icons.tune_rounded,
                                    color: Colors.white,
                                  ),
                                ),
                                if (_mpvReady)
                                  TextButton.icon(
                                    onPressed: _openWithMpv,
                                    icon: const Icon(
                                      Icons.open_in_new_rounded,
                                      color: Colors.white70,
                                      size: 18,
                                    ),
                                    label: compact
                                        ? const SizedBox.shrink()
                                        : const Text(
                                            'MPV',
                                            style: TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11,
                                            ),
                                          ),
                                  ),
                                TextButton.icon(
                                  onPressed: _showSpeed,
                                  // 长按加速期间高亮倍速数字（控制栏可见时
                                  // 不弹右上角小标，靠这里反馈）。
                                  style: TextButton.styleFrom(
                                    backgroundColor: _holdingRate
                                        ? Theme.of(context).colorScheme.primary
                                              .withValues(alpha: 0.28)
                                        : Colors.transparent,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  icon: Icon(
                                    Icons.speed_rounded,
                                    color: _holdingRate
                                        ? Colors.white
                                        : Colors.white70,
                                    size: 18,
                                  ),
                                  label: compact
                                      ? const SizedBox.shrink()
                                      : Text(
                                          '${_rate.toStringAsFixed(_rate % 1 == 0 ? 0 : 2)}x',
                                          style: TextStyle(
                                            color: _holdingRate
                                                ? Colors.white
                                                : Colors.white70,
                                            fontSize: 11,
                                          ),
                                        ),
                                ),
                                // 设备流转：把这一集推给局域网内另一台 流光。
                                if (!_live)
                                  TextButton.icon(
                                    onPressed: _flowToDevice,
                                    icon: const Icon(
                                      Icons.devices_rounded,
                                      color: Colors.white70,
                                      size: 18,
                                    ),
                                    label: compact
                                        ? const SizedBox.shrink()
                                        : const Text(
                                            '流转',
                                            style: TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11,
                                            ),
                                          ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_isAndroid)
                        IconButton(
                          tooltip: _portraitFullscreen ? '横屏全屏' : '竖屏全屏',
                          onPressed: () {
                            unawaited(
                              _applyAndroidOrientation(
                                portrait: !_portraitFullscreen,
                              ),
                            );
                          },
                          icon: Icon(
                            _portraitFullscreen
                                ? Icons.stay_current_landscape_rounded
                                : Icons.stay_current_portrait_rounded,
                            color: Colors.white70,
                            size: 20,
                          ),
                        ),
                      IconButton(
                        tooltip: '全屏（F / Enter）',
                        onPressed: _toggleFullscreen,
                        icon: Icon(
                          _fullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _roundButton({
    required IconData icon,
    VoidCallback? onTap,
    double size = 52,
  }) {
    // 背景与水波纹共用一道圆形抗锯齿边界，避免分别绘制圆边产生毛刺。
    return ClipOval(
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.black.withValues(alpha: 0.42),
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              color: onTap == null ? Colors.white24 : Colors.white,
              size: size * 0.5,
            ),
          ),
        ),
      ),
    );
  }

  /// 底栏的文字按钮（支持长按，「详情」靠长按打开自定义面板）。
  /// 底栏的一个「图标 + 文字」动作。
  ///
  /// [compact] 为真时只画图标：窄窗口 / 分屏下把横向空间让出来，
  /// 否则这一排固定宽度按钮会把窗口最小宽度顶到 900+，用户就没法分屏。
  /// 悬停仍有 tooltip（多数由调用方的 Tooltip 包裹），功能不丢。
  Widget _barAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    bool active = false,
    bool compact = false,
    // 平板 / 横屏大宽：加大点击目标（图标与字号同步放大）。
    bool largeTargets = false,
  }) {
    final color = active ? Colors.white : Colors.white70;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 8,
          vertical: largeTargets ? 12 : 8,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: largeTargets ? 20 : 18),
            if (!compact) ...[
              const SizedBox(width: 4),
              // 「片头 12:34」这类动态文案会变长：不截断会在窄屏把整排按钮
              // 顶出边界（底栏右侧已是横向滚动区，省略号比溢出安全）。
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: largeTargets ? 12 : 11,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showEpisodes() async {
    String? selectedFlag;
    final lineScroll = ScrollController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return ListenableBuilder(
          listenable: _episodeSheetRevision,
          builder: (ctx, _) {
            final theme = Theme.of(ctx);
            final flags = <String>[..._detail.flags];
            if (flags.isEmpty) flags.add(_flag);
            final sheetFlag = flags.contains(selectedFlag)
                ? selectedFlag!
                : _flag;
            final episodes = _detail.episodeList(sheetFlag);
            // 当前线路高亮正在播放的集；切到别的线路后按显式同集身份
            // 定位（上游 C2），无法唯一确认时返回 -1 不乱猜高亮。
            final activeIndex = sheetFlag == _flag
                ? _index
                : (locateSameSiteEpisodeIndex(
                        detail: _detail,
                        sourceFlag: _flag,
                        sourceIndex: _index,
                        targetFlag: sheetFlag,
                        targetEpisodes: episodes,
                        profileId: _matchProfileId,
                        siteKey: _site.key,
                      ) ??
                      -1);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('选集', style: theme.textTheme.titleLarge),
                    if (flags.length > 1) ...[
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text('线路', style: theme.textTheme.bodySmall),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ScrollConfiguration(
                              behavior: const MouseDragScrollBehavior(),
                              child: Scrollbar(
                                controller: lineScroll,
                                thumbVisibility: true,
                                interactive: true,
                                scrollbarOrientation:
                                    ScrollbarOrientation.bottom,
                                child: SingleChildScrollView(
                                  controller: lineScroll,
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      for (final flag in flags)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            right: 8,
                                          ),
                                          child: _lineChip(
                                            ctx,
                                            label: flag.isEmpty ? '默认线路' : flag,
                                            selected: flag == sheetFlag,
                                            onTap: () {
                                              if (flag == sheetFlag) return;
                                              selectedFlag = flag;
                                              _episodeSheetRevision.value++;
                                            },
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      '${sheetFlag.isEmpty ? '默认线路' : sheetFlag} · '
                      '共 ${episodes.length} 集',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    Flexible(
                      child: GridView.builder(
                        shrinkWrap: true,
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 120,
                              mainAxisExtent: 44,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                            ),
                        itemCount: episodes.length,
                        itemBuilder: (_, index) {
                          final active = index == activeIndex;
                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              if (sheetFlag == _flag) {
                                if (index != _index) _switchTo(index);
                              } else {
                                _switchLine(sheetFlag, index);
                              }
                            },
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: active
                                    ? theme.colorScheme.primary.withValues(
                                        alpha: 0.2,
                                      )
                                    : theme.colorScheme.surfaceContainerHighest
                                          .withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: active
                                      ? theme.colorScheme.primary
                                      : Colors.transparent,
                                ),
                              ),
                              child: HoverMarqueeText(
                                episodes[index].name,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: active
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    lineScroll.dispose();
  }

  /// 选集面板上方的线路按钮。
  Widget _lineChip(
    BuildContext ctx, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(ctx);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.18)
              : theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.45,
                ),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? theme.colorScheme.primary : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

typedef _CrossSourceChoice = PlayerCrossSourceChoice;

typedef _ContinuationOrigin = PlayerContinuationOrigin;

typedef _PlayerStateSnapshot = PlayerStateSnapshot;

typedef _DiagHandle = PlayerDiagHandle;

typedef _AudioOption = PlayerAudioOption;

typedef _MediaStats = PlayerMediaStats;

typedef _BufferedBarPainter = PlayerBufferedBarPainter;
