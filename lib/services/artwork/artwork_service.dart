import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart' show visibleForTesting;

import '../../core/logging/app_log.dart';
import '../../core/net/app_http.dart';
import '../../core/net/proxy_runtime.dart';
import '../../models/user_data.dart';
import '../discover/discover_models.dart';
import '../discover/discover_service.dart';
import '../local_store.dart';
import 'tmdb_auth.dart';
import 'tmdb_network.dart';

part 'artwork_douban_part.dart';
part 'artwork_bili_part.dart';
part 'artwork_tmdb_part.dart';
part 'artwork_imdb_part.dart';
part 'artwork_so360_part.dart';
part 'artwork_models_part.dart';

/// 沉浸观影的横图封面来源：豆瓣 / TMDB / IMDb。
///
/// 统一返回可直接显示的网络地址：
///   · 豆瓣：走本地 `/img` 中继（图床校验 Referer）；
///   · TMDB / IMDb / TVmaze：同样走中继，由中继做跨启动的磁盘缓存。
class ArtworkService {
  ArtworkService(this.http, this.config, {this.store}) {
    _restoreCache();
  }

  final AppHttp http;

  /// 读取当前封面设置（优先级 / TMDB Key）。
  final PlayerSettings Function() config;

  /// 解析结果的持久化缓存（可为空，测试 / 无存储场景直接跳过）。
  final LocalStore? store;

  late final DiscoverService _douban = DiscoverService(http);

  final Map<String, _CachedBackdrop> _cache = {};
  final Map<String, Future<String?>> _inflight = {};
  final Map<String, List<String?>> _stillCache = {};
  final Map<String, Future<List<String?>>> _stillInflight = {};
  String? _biliCookie;
  DateTime? _biliCookieAt;
  String? _wbiMixinKey;
  DateTime? _wbiKeyAt;
  final List<Completer<void>> _waiters = [];
  int _active = 0;

  static const int _maxConcurrent = 4;
  static const Duration _spacing = Duration(milliseconds: 50);
  static const Duration _successTtl = Duration(days: 7);

  /// 没找到图时只负缓存 1 分钟：源站补图 / 新源上线后能很快重试。
  static const Duration _failureTtl = Duration(minutes: 1);
  static const Duration _sourceTimeout = Duration(seconds: 4);

  /// 首选源没有合格横图时，最多再等其它来源这么久。
  ///
  /// 以前要等所有来源都返回或超时（最长 7 秒）才仲裁；弱网下一张封面
  /// 卡住会连带整屏卡片排队。1.8 秒内出现「够用」的图就先上屏。
  static const Duration _fallbackWait = Duration(milliseconds: 1800);

  /// 封面缓存版本：解析逻辑变化（新增来源 / 收紧比例）时递增，
  /// 旧的错误匹配与低清地址会在下一次启动时自动失效。
  static const String _cacheVersion = 'v9';
  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  /// 按片名解析一张横图封面；没有则返回 null（调用方回落到竖版海报）。
  ///
  /// 固定优先 TMDB（配置了凭据时），未命中再并发回落豆瓣 / B站 / IMDb / 360。
  /// [altTitle] 是豆瓣等元数据提供的**英文/日文原名**：资源站常写中文译名，
  /// 而 TMDB 条目只有英文原名时，单靠中文片名会漏匹配。
  Future<String?> backdrop(
    String name, {
    String year = '',
    String altTitle = '',
  }) {
    final rawTitle = name.trim();
    if (rawTitle.isEmpty) return Future.value(null);
    final title = _ArtworkTmdb.dramaTitle(rawTitle);
    final artworkTitle = title.isEmpty ? rawTitle : title;
    final alias = altTitle.trim();
    final settings = config();
    final effectiveYear = year.trim().isEmpty
        ? _ArtworkTmdb.metadataYear(rawTitle)
        : year.trim();
    final key =
        '$_cacheVersion|${settings.tmdbReadToken}|${settings.tmdbApiKey}|'
        '$artworkTitle|${alias.isEmpty ? '' : '|$alias'}|$effectiveYear';
    final cached = _cache[key];
    if (cached != null) {
      final ttl = cached.found ? _successTtl : _failureTtl;
      if (DateTime.now().difference(cached.at) < ttl) {
        return Future.value(cached.value.isEmpty ? null : cached.value);
      }
    }
    final pending = _inflight[key];
    if (pending != null) return pending;
    final future = _run(key, artworkTitle, effectiveYear, altTitle: alias);
    _inflight[key] = future;
    return future.whenComplete(() => _inflight.remove(key));
  }

  /// 设置页「测试封面源」：逐个来源探测，返回每个来源的结果或错误。
  Future<List<ArtworkProbeResult>> probe(
    String name, {
    String year = '',
  }) async {
    final rawTitle = name.trim();
    final title = _ArtworkTmdb.dramaTitle(rawTitle);
    final artworkTitle = title.isEmpty ? rawTitle : title;
    final results = <ArtworkProbeResult>[];
    final effectiveYear = year.trim().isEmpty
        ? _ArtworkTmdb.metadataYear(rawTitle)
        : year.trim();
    for (final source in const ['douban', 'tmdb', 'imdb']) {
      try {
        final artwork = await _trySource(source, artworkTitle, effectiveYear);
        final url = (artwork?.url ?? '').trim();
        results.add(
          ArtworkProbeResult(
            source: source,
            url: url,
            error: url.isEmpty ? '没有找到横图' : '',
          ),
        );
      } catch (e) {
        results.add(ArtworkProbeResult(source: source, url: '', error: '$e'));
      }
    }
    return results;
  }

  /// TMDB 分集封面：按剧名/年份找到剧集，再按季/集号取 `still_path`。
  ///
  /// 先试 B 站番剧（无需 Key、国内可直连），没有结果且配置了 TMDB Key 时再走
  /// TMDB。返回值长度固定为 [episodeCount]，没有封面的集用 null 占位。
  Future<List<String?>> episodeStills(
    String name, {
    String year = '',
    int episodeCount = 0,
    int? seasonHint,
    List<int> episodeNumbers = const [],
  }) {
    final rawTitle = name.trim();
    if (rawTitle.isEmpty || episodeCount <= 0) {
      return Future.value(const <String?>[]);
    }
    final title = _ArtworkTmdb.dramaTitle(rawTitle);
    final artworkTitle = title.isEmpty ? rawTitle : title;
    final settings = config();
    final effectiveYear = year.trim().isEmpty
        ? _ArtworkTmdb.metadataYear(rawTitle)
        : year.trim();
    final hint =
        seasonHint ?? _ArtworkTmdb.seasonHintOf(rawTitle, trailingSequel: true);
    final numbers =
        episodeNumbers.length == episodeCount &&
            episodeNumbers.every((number) => number > 0)
        ? episodeNumbers
        : const <int>[];
    final key =
        'still|${settings.tmdbReadToken}|${settings.tmdbApiKey}|$artworkTitle|$effectiveYear|'
        '$episodeCount|${hint ?? 0}|${numbers.join(',')}';
    final cached = _stillCache[key];
    if (cached != null) return Future.value(cached);
    final pending = _stillInflight[key];
    if (pending != null) return pending;
    final future = _runEpisodeStills(
      artworkTitle,
      effectiveYear,
      episodeCount,
      hint,
      numbers,
    );
    _stillInflight[key] = future;
    return future
        .then((value) {
          // 全空通常是风控 / 网络抖动：不要负缓存，否则本次运行不再重试。
          if (value.any((still) => still != null && still.isNotEmpty)) {
            _rememberStills(key, value);
          }
          return value;
        })
        .whenComplete(() => _stillInflight.remove(key));
  }

  void _rememberStills(String key, List<String?> value) {
    if (_stillCache.length >= 500) _stillCache.remove(_stillCache.keys.first);
    _stillCache[key] = value;
  }

  Future<String?> _run(
    String key,
    String name,
    String year, {
    String altTitle = '',
  }) async {
    await _acquire();
    try {
      if (_spacing > Duration.zero) await Future<void>.delayed(_spacing);
      // 固定来源顺序：TMDB（已配置时）→ 豆瓣 → IMDb；其它兜底源并发补位。
      // 未配置 TMDB 时直接从豆瓣开始，不会空等一个不可用的来源。
      final lead = _tmdbConfigured ? 'tmdb' : 'douban';
      final order = <String>[
        lead,
        ...const ['douban', 'tmdb', 'imdb'].where((s) => s != lead),
      ];
      final sources = <String>[
        for (final source in order)
          if (source != 'tmdb' || _tmdbConfigured) source,
      ];
      // 所有来源并发取：串行时要等前一个来源超时才轮到下一个，
      // 「豆瓣没有横图 → IMDb」会白白多等一倍时间。
      // 记录每个来源的完成结果，后面对未完成的来源只做限时等待。
      final settled = <String, _Artwork?>{};
      final futures = <String, Future<_Artwork?>>{
        for (final source in sources)
          source:
              _trySourceSafe(
                source,
                name,
                year,
                altTitle: source == 'tmdb' ? altTitle : '',
              ).then((artwork) {
                settled[source] = artwork;
                return artwork;
              }),
      };
      final first = await futures[lead]!;
      // 首选源拿到「够用」的封面才直接返回；如果只是剧照，继续等兜底
      // 来源，看看有没有横版封面可用。
      if (first != null && first.good && !first.isStill) {
        AppLog.i(
          'artwork',
          '$name（$year）封面来源：${first.source.isEmpty ? lead : first.source} '
              '${first.width}x${first.height}'
              '${lead == 'tmdb' ? '（TMDB 优先）' : ''}',
        );
        _remember(key, first.url);
        return first.url;
      }
      // 首选源没有合格横图时补一条 B 站官方横图：番剧 / 国产剧的条目背景图
      // 或第一集封面，hdslb CDN 国内很快。
      if (!futures.containsKey('bilibili')) {
        futures['bilibili'] = _trySourceSafe('bilibili', name, year).then((
          artwork,
        ) {
          settled['bilibili'] = artwork;
          return artwork;
        });
      }
      // 豆瓣搜索接口（suggest / HTML / rexxar）2026-11 起要求登录，
      // 直接用必应站内搜索找豆瓣条目 ID，再按 ID 取免登录的剧照。
      if (!futures.containsKey('douban-bing')) {
        futures['douban-bing'] = _trySourceSafe('douban-bing', name, year).then(
          (artwork) {
            settled['douban-bing'] = artwork;
            return artwork;
          },
        );
      }
      // 360 图片搜索兜底（Win-box 同款）：豆瓣 / B 站都没有条目时，
      // 中文横图搜索往往还能找到官方剧照或壁纸。
      if (!futures.containsKey('360')) {
        futures['360'] = _trySourceSafe('360', name, year).then((artwork) {
          settled['360'] = artwork;
          return artwork;
        });
      }
      final rest = <Future<_Artwork?>>[
        for (final entry in futures.entries)
          if (entry.key != lead) entry.value,
      ];
      // 任何来源先拿到「够用」的横图就立刻采用，不再等最慢的那个。
      final goodSignal = Completer<_Artwork?>();
      for (final future in rest) {
        unawaited(
          future.then((artwork) {
            if (artwork != null &&
                artwork.good &&
                !artwork.isStill &&
                !goodSignal.isCompleted) {
              goodSignal.complete(artwork);
            }
          }),
        );
      }
      final early = await goodSignal.future.timeout(
        _fallbackWait,
        onTimeout: () => null,
      );
      if (early != null) {
        AppLog.i(
          'artwork',
          '$name（$year）封面来源：${early.source} '
              '${early.width}x${early.height}（快速命中）',
        );
        _remember(key, early.url);
        return early.url;
      }
      // 到这里说明 1.8 秒内没有来源给出「够用」的横图。再给剩余来源
      // 1.8 秒，手头已完成的结果都拿出来仲裁。
      await Future.any<void>([
        Future.wait<_Artwork?>(rest),
        Future<void>.delayed(_fallbackWait),
      ]);
      var found = _usableArtworks(settled);
      if (found.isEmpty) {
        // 一张都还没有时不能放弃：宁可多等几秒也不要「明明有图却显示无封面」，
        // 而且负缓存会挂 10 分钟。
        await Future.wait<_Artwork?>(rest);
        found = _usableArtworks(settled);
      }
      if (found.isEmpty) {
        AppLog.i('artwork', '$name（$year）没有找到可用横图');
        _remember(key, '');
        return null;
      }
      // 多来源都有图时先分「封面 / 剧照」两池：只要存在封面，剧照就
      // 不参与最终选择；两边都没有时才是无图。
      final covers = found.where((artwork) => !artwork.isStill).toList();
      final pool = covers.isNotEmpty ? covers : found;
      _Artwork best = pool.first;
      for (final artwork in pool.skip(1)) {
        if (artwork.score > best.score) best = artwork;
      }
      AppLog.i(
        'artwork',
        '$name（$year）封面来源：${best.source} '
            '${best.width}x${best.height}'
            '${covers.isEmpty ? '（剧照兜底）' : ''}'
            '（候选 ${found.length}）',
      );
      _remember(key, best.url);
      return best.url;
    } finally {
      _release();
    }
  }

  /// 只保留能直接铺 16:9 的图：2.35:1 之类超宽图裁到卡片里会「异形」。
  static List<_Artwork> _usableArtworks(Map<String, _Artwork?> settled) => [
    for (final artwork in settled.values)
      if (artwork != null && artwork.url.trim().isNotEmpty && artwork.usable)
        artwork,
  ];

  Future<_Artwork?> _trySourceSafe(
    String source,
    String name,
    String year, {
    String altTitle = '',
  }) async {
    try {
      // 搜索类来源要多打一两次接口，4 秒容易在中途被截断，单独放宽；
      // 其它来源保持原时限。
      final timeout = switch (source) {
        'douban-bing' => const Duration(seconds: 8),
        '360' => const Duration(seconds: 7),
        _ => _sourceTimeout,
      };
      return await _trySource(
        source,
        name,
        year,
        altTitle: altTitle,
      ).timeout(timeout, onTimeout: () => null);
    } catch (e) {
      AppLog.w('artwork', '$name 的 $source 封面获取失败：$e');
      return null;
    }
  }

  void _remember(String key, String value) {
    if (_cache.length >= 800) _cache.remove(_cache.keys.first);
    _cache[key] = _CachedBackdrop(
      value,
      DateTime.now(),
      found: value.trim().isNotEmpty,
    );
    if (value.trim().isNotEmpty) _schedulePersist();
  }

  Timer? _persistTimer;

  /// 成功结果落盘（防抖）：下次启动直接复用地址，不再重新搜索。
  void _schedulePersist() {
    if (store == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 900), _persistCache);
  }

  void _persistCache() {
    final target = store;
    if (target == null) return;
    final now = DateTime.now();
    final rows = <MapEntry<String, _CachedBackdrop>>[
      for (final entry in _cache.entries)
        if (entry.value.found &&
            now.difference(entry.value.at) < _successTtl &&
            entry.value.value.trim().isNotEmpty)
          entry,
    ]..sort((a, b) => b.value.at.compareTo(a.value.at));
    final data = <String, Object?>{
      for (final entry in rows.take(600))
        entry.key: {
          'u': entry.value.value,
          't': entry.value.at.millisecondsSinceEpoch,
        },
    };
    target.saveArtworkCacheJson(jsonEncode(data)).catchError((Object _) {});
  }

  void _restoreCache() {
    final raw = store?.artworkCacheJson ?? '';
    if (raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final now = DateTime.now();
      for (final entry in decoded.entries) {
        // 旧版本的键不带版本前缀：那时可能缓存了错误的 IMDb 匹配或
        // 低清剧照，不能继续沿用。
        final cacheKey = entry.key.toString();
        if (!cacheKey.startsWith('$_cacheVersion|')) continue;
        final value = entry.value;
        if (value is! Map) continue;
        final url = (value['u'] ?? '').toString().trim();
        final atMs = (value['t'] as num?)?.toInt() ?? 0;
        if (url.isEmpty || atMs <= 0) continue;
        final at = DateTime.fromMillisecondsSinceEpoch(atMs);
        if (now.difference(at) >= _successTtl) continue;
        _cache[cacheKey] = _CachedBackdrop(url, at, found: true);
      }
    } catch (_) {
      // 坏缓存不能挡住启动，直接忽略
    }
  }

  Future<_Artwork?> _trySource(
    String source,
    String name,
    String year, {
    String altTitle = '',
  }) {
    return switch (source) {
      'tmdb' => _tmdbBackdrop(name, year, altTitle: altTitle),
      'imdb' => _imdbBackdrop(name, year),
      'bilibili' => _biliBackdrop(name, year),
      'douban-bing' => _doubanBackdropViaBing(name, year),
      '360' => _so360Backdrop(name, year),
      _ => _doubanBackdrop(name, year),
    };
  }

  Future<void> _acquire() {
    if (_active < _maxConcurrent) {
      _active++;
      return Future.value();
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    return waiter.future;
  }

  void _release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    } else {
      _active--;
    }
  }

  // ---- B3 拆分：provider 公开静态方法的薄转发（实现见各 part 的 extension）----
  static List<int> pickSeasons(
    Object? seasons,
    int episodeCount,
    int? seasonHint, {
    String year = '',
  }) => _ArtworkTmdb.pickSeasons(seasons, episodeCount, seasonHint, year: year);
  static int? seasonHintOf(String text, {bool trailingSequel = false}) =>
      _ArtworkTmdb.seasonHintOf(text, trailingSequel: trailingSequel);
  static int episodeNumber(String raw) => _ArtworkTmdb.episodeNumber(raw);
  static String dramaTitle(String raw) => _ArtworkTmdb.dramaTitle(raw);
  static String cleanMetadataTitle(String raw) =>
      _ArtworkTmdb.cleanMetadataTitle(raw);
  static String stripSeasonSuffix(
    String value, {
    bool trailingSequel = false,
  }) => _ArtworkTmdb.stripSeasonSuffix(value, trailingSequel: trailingSequel);
  static String titleMatchKey(String raw) => _ArtworkTmdb.titleMatchKey(raw);
  static List<String> titleCandidates(String raw) =>
      _ArtworkTmdb.titleCandidates(raw);
  static List<String> episodeTitleCandidates(String raw) =>
      _ArtworkTmdb.episodeTitleCandidates(raw);
  static String metadataYear(String raw) => _ArtworkTmdb.metadataYear(raw);
  static List<So360Image> parseSo360(Object? json) =>
      _ArtworkSo360.parseSo360(json);
  static int so360SeasonNo(String raw) => _ArtworkSo360.so360SeasonNo(raw);
  static bool so360RelevantHit(String query, String title) =>
      _ArtworkSo360.so360RelevantHit(query, title);
  static So360Image? pickSo360Backdrop(
    List<So360Image> candidates,
    String name, {
    String year = '',
  }) => _ArtworkSo360.pickSo360Backdrop(candidates, name, year: year);
}
