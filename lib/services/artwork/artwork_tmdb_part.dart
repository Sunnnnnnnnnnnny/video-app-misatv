part of 'artwork_service.dart';

// B3 拆分：tmdb provider 实现（extension 同库，行为与拆分前一致）。
extension _ArtworkTmdb on ArtworkService {
  // ------------------------------------------------------------------ TMDB

  Future<Map<String, dynamic>?> _tmdbFind(
    String name,
    String year, {
    bool preferTv = false,
    bool trailingSequel = false,
    String altTitle = '',
  }) async {
    final credential = _tmdbCredential();
    if (!credential.isConfigured) return null;
    // 资源站常写中文译名，TMDB 条目却只有英文原名；把两者都当「自己」，
    // 搜索时也都试一遍（参数 `altTitle` 可由豆瓣原名提供）。
    final aliases = <String>[
      for (final raw in [name, altTitle])
        if (raw.trim().isNotEmpty) raw.trim(),
    ];
    final aliasKeys = <String>{};
    for (final alias in aliases) {
      final key = _titleInfo(alias, trailingSequel: trailingSequel).key;
      if (key.isNotEmpty) aliasKeys.add(key);
    }
    if (aliasKeys.isEmpty) return null;
    final queries = <String>{...aliases}.toList();

    Map<String, dynamic>? best;
    var bestScore = -1.0;
    var bestPopularity = -1.0;
    // 没能在片名上直接命中时，用别名 / 译名兜底：
    // TMDB 的 zh-CN 标题与资源站的中文译名经常不一致（尤其韩剧 / 冷门片），
    // 只认 title/original_title 会直接判「无结果」。
    final plausible = <({Map<String, dynamic> item, bool yearMatch})>[];
    final plausibleIds = <String>{};
    for (final queryText in queries) {
      // 中文查询先按 zh-CN 找；没有完全命中的再按 en-US 兜底一次。
      // 一旦拿到 120 分（片名完全相等）就停止，避免重复请求。
      for (final language in const ['zh-CN', 'en-US']) {
        final params = <String, String>{
          'language': language,
          'query': queryText,
          'include_adult': 'false',
          ...credential.queryParams,
        };
        final res = await _tmdbGet(
          'search/multi',
          query: params,
          headers: credential.headers,
        );
        final decoded = jsonDecode(res.body);
        final results = decoded is Map ? decoded['results'] : null;
        if (results is! List) continue;
        for (final item in results) {
          if (item is! Map) continue;
          final mediaType = (item['media_type'] ?? '').toString();
          if (mediaType != 'movie' && mediaType != 'tv') continue;
          // 分集剧照只接受剧集条目，同名电影不能拿来配电视剧的某一集。
          if (preferTv && mediaType != 'tv') continue;
          final title = (item['title'] ?? item['name'] ?? '').toString();
          final original =
              (item['original_title'] ?? item['original_name'] ?? '')
                  .toString();
          final titleKey = _titleInfo(
            title,
            trailingSequel: trailingSequel,
          ).key;
          final originalKey = _titleInfo(
            original,
            trailingSequel: trailingSequel,
          ).key;
          // 完全相等优先；续作 / 副标题差异允许「包含」但降权，
          // 否则《流浪地球2》这类片名会把第一部的封面刮过来。
          var matchScore = 0.0;
          if (aliasKeys.contains(titleKey) || aliasKeys.contains(originalKey)) {
            matchScore = 120;
          } else {
            for (final key in [titleKey, originalKey]) {
              if (key.isEmpty) continue;
              for (final alias in aliasKeys) {
                if (key.contains(alias) || alias.contains(key)) {
                  final shorter = key.length < alias.length
                      ? key.length
                      : alias.length;
                  final longer = key.length < alias.length
                      ? alias.length
                      : key.length;
                  final ratio = longer == 0 ? 0.0 : shorter / longer;
                  if (ratio >= 0.62) matchScore = 55;
                }
              }
            }
          }
          final date = (item['release_date'] ?? item['first_air_date'] ?? '')
              .toString();
          final yearMatch = year.isNotEmpty && date.startsWith(year);
          final popularity = (item['popularity'] as num?)?.toDouble() ?? 0;
          // 片名对不上也要留下年份对得上的候选：译名差异很大的条目
          // 只能靠「唯一 + 年份」或别名库确认。同一 id 在多语言查询里
          // 会重复返回，先去重，否则「年份唯一」永远不成立。
          final idKey = '$mediaType:${item['id']}';
          if (plausibleIds.add(idKey)) {
            plausible.add((
              item: Map<String, dynamic>.from(item),
              yearMatch: yearMatch,
            ));
          }
          if (matchScore <= 0) continue;
          var score = matchScore;
          if (yearMatch) score += 35;
          if (preferTv) score += mediaType == 'tv' ? 10 : 0;
          if (score > bestScore ||
              (score == bestScore && popularity > bestPopularity)) {
            bestScore = score;
            bestPopularity = popularity;
            best = Map<String, dynamic>.from(item);
          }
        }
        if (bestScore >= 120) break;
      }
      if (bestScore >= 120) break;
    }
    // 年份对得上的候选优先，其次按人气；别名库只查最靠前的几个。
    plausible.sort((a, b) {
      if (a.yearMatch != b.yearMatch) return a.yearMatch ? -1 : 1;
      final ap = (a.item['popularity'] as num?)?.toDouble() ?? 0;
      final bp = (b.item['popularity'] as num?)?.toDouble() ?? 0;
      return bp.compareTo(ap);
    });
    // 年份唯一对得上时直接接受：译名完全不同的情况（如中文名 vs 英文原名）
    // 也能拿到图，不必再打两轮别名接口。
    if (best == null) {
      final byYear = plausible.where((row) => row.yearMatch).toList();
      if (byYear.length == 1) {
        best = byYear.first.item;
        bestScore = 120;
      }
    }
    // 仍有多个候选时，查 TMDB 别名库 / 各语言译名确认。
    if (bestScore < 120) {
      for (final row in plausible.take(3)) {
        final mediaType = (row.item['media_type'] ?? '').toString();
        final id = (row.item['id'] ?? '').toString();
        if (mediaType.isEmpty || id.isEmpty) continue;
        final aliases = await _tmdbAliasKeys(mediaType, id);
        if (aliases.isEmpty) continue;
        if (aliases.any(aliasKeys.contains)) {
          best = row.item;
          bestScore = 120;
          break;
        }
      }
    }
    // 没有年份时只在搜索结果唯一时接受，避免把同名不同片凑上来。
    if (best == null && year.isEmpty && plausible.length == 1) {
      best = plausible.first.item;
    }
    AppLog.i(
      'artwork',
      'TMDB 匹配 $name${altTitle.trim().isEmpty ? '' : ' / $altTitle'} '
          '→ 别名=${aliasKeys.join(',')} '
          '${best == null ? '无结果' : '选中 ${best['name'] ?? best['title']} '
                    '(${best['media_type']}) id=${best['id']}'}',
    );
    return best;
  }

  /// TMDB 别名 / 各语言译名里的片名集合（已归一成匹配键）。
  ///
  /// 中文资源站的译名经常和 TMDB 的 zh-CN 标题不同；只要别名库里出现
  /// 同一个片名，就仍能确认是同一条目，而不是直接判「匹配不到」。
  Future<Set<String>> _tmdbAliasKeys(String mediaType, String id) async {
    Future<Map<String, dynamic>?> safe(String path) async {
      try {
        return await _tmdbJson(path, const {});
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait([
      safe('$mediaType/$id/alternative_titles'),
      safe('$mediaType/$id/translations'),
    ]);
    final keys = <String>{};
    void add(Object? raw) {
      final title = (raw ?? '').toString().trim();
      if (title.isEmpty) return;
      final key = _titleInfo(title).key;
      if (key.isNotEmpty) keys.add(key);
    }

    for (final json in results) {
      if (json == null) continue;
      final titles = json['titles'];
      if (titles is List) {
        for (final raw in titles) {
          if (raw is! Map) continue;
          add(raw['title']);
        }
      }
      final translations = json['translations'];
      if (translations is List) {
        for (final raw in translations) {
          if (raw is! Map) continue;
          final data = raw['data'];
          if (data is! Map) continue;
          add(data['title']);
          add(data['name']);
        }
      }
    }
    return keys;
  }

  Future<Map<String, dynamic>?> _tmdbJson(
    String path,
    Map<String, String> query,
  ) async {
    final credential = _tmdbCredential();
    if (!credential.isConfigured) return null;
    final res = await _tmdbGet(
      path,
      query: {...query, ...credential.queryParams},
      headers: credential.headers,
    );
    final decoded = jsonDecode(res.body);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  Future<_Artwork?> _tmdbBackdrop(
    String name,
    String year, {
    String altTitle = '',
  }) async {
    for (final candidate in titleCandidates(name)) {
      // 「… 2」可能是第二季，也可能是《玩具总动员2》这种片名的一部分：
      // 先按完整片名找，找不到再把结尾数字当季号剥掉重试。
      final trailingSequel =
          seasonHintOf(candidate, trailingSequel: true) != null &&
          seasonHintOf(candidate) == null;
      for (final stripSequel in [false, if (trailingSequel) true]) {
        final best = await _tmdbFind(
          candidate,
          year,
          trailingSequel: stripSequel,
          altTitle: altTitle,
        );
        if (best == null) continue;
        final mediaType = (best['media_type'] ?? '').toString();
        final id = (best['id'] ?? '').toString();
        // 先取条目主 backdrop：这是 TMDB 自己选定的主视觉 / 封面。
        final backdrop = (best['backdrop_path'] ?? '').toString().trim();
        if (backdrop.isNotEmpty) {
          return _Artwork(
            relayImageUrl(
              _tmdbImage(backdrop),
              referer: 'https://www.themoviedb.org/',
            ),
            // backdrop_path 固定是 16:9 原图，给一个保守尺寸参与仲裁。
            width: 1600,
            height: 900,
            source: 'tmdb',
          );
        }
        if (id.isNotEmpty) {
          // 主 backdrop 缺失时再从图库挑：带语言的封面优先，无文字剧照兜底。
          // 不带语言过滤：韩剧 / 日影的横图常被标成 `ko` / `ja` / `xx`。
          final imagesJson = await _tmdbJson('$mediaType/$id/images', const {});
          final artwork = _pickTmdbBackdrop(imagesJson?['backdrops']);
          if (artwork != null) return artwork;
        }
        // 没有任何横图时，用剧集的分集剧照兜底（TMDB 电影没有独立剧照接口）。
        if (mediaType == 'tv' && id.isNotEmpty) {
          final still = await _tmdbEpisodeStillBackdrop(id, year);
          if (still != null) return still;
        }
      }
    }
    return null;
  }

  /// TMDB 剧照兜底：取剧集第一张有效的分集 `still_path`（16:9 原图）。
  ///
  /// 只在 `images.backdrops` 与搜索结果都没有横图时调用。季选择优先
  /// 「年份对得上的季」，其次按季号升序，跳过特典季（season_number 0）。
  Future<_Artwork?> _tmdbEpisodeStillBackdrop(String id, String year) async {
    final detail = await _tmdbJson('tv/$id', {'language': 'zh-CN'});
    final seasons = detail?['seasons'];
    if (seasons is! List) return null;
    final rows = <({int number, bool yearMatch})>[];
    for (final raw in seasons) {
      if (raw is! Map) continue;
      final number = (raw['season_number'] as num?)?.toInt() ?? 0;
      final count = (raw['episode_count'] as num?)?.toInt() ?? 0;
      if (number <= 0 || count <= 0) continue;
      final airDate = (raw['air_date'] ?? '').toString().trim();
      final airYear =
          RegExp(r'^(19|20)\d{2}').firstMatch(airDate)?.group(0) ?? '';
      rows.add((number: number, yearMatch: year.isNotEmpty && airYear == year));
    }
    rows.sort((a, b) {
      if (a.yearMatch != b.yearMatch) return a.yearMatch ? -1 : 1;
      return a.number.compareTo(b.number);
    });
    for (final row in rows.take(3)) {
      final season = await _tmdbJson('tv/$id/season/${row.number}', {
        'language': 'zh-CN',
      });
      final path = _firstStillPath(season);
      if (path.isEmpty) continue;
      return _Artwork(
        relayImageUrl(_tmdbImage(path), referer: 'https://www.themoviedb.org/'),
        // 分集剧照原图通常是 1920×1080；给足尺寸，避免在仲裁里被低清图压过。
        width: 1920,
        height: 1080,
        source: 'tmdb-still',
        isStill: true,
      );
    }
    return null;
  }

  /// 从季详情里取第一张可用剧照：优先第 1 集，其次任意一集。
  static String _firstStillPath(Object? season) {
    final episodes = season is Map ? season['episodes'] : null;
    if (episodes is! List) return '';
    var fallback = '';
    for (final raw in episodes) {
      if (raw is! Map) continue;
      final path = (raw['still_path'] ?? '').toString().trim();
      if (path.isEmpty) continue;
      final number = (raw['episode_number'] as num?)?.toInt() ?? 0;
      if (number == 1) return path;
      if (fallback.isEmpty) fallback = path;
    }
    return fallback;
  }

  /// 从 TMDB `images.backdrops` 里挑官方横图。
  ///
  /// 先选「封面」：带 `iso_639_1` 的 backdrop 通常带片名 logo / 主视觉；
  /// 没有封面时才退回 `null` / `xx` 的无文字剧照。两池分开，避免一张
  /// 4K 剧照仅凭分辨率压过 1080p 的官方封面。
  static _Artwork? _pickTmdbBackdrop(Object? backdrops) {
    if (backdrops is! List) return null;
    _Artwork? bestCover;
    var bestCoverScore = 0.0;
    _Artwork? bestStill;
    var bestStillScore = 0.0;
    for (final item in backdrops) {
      if (item is! Map) continue;
      final path = (item['file_path'] ?? '').toString().trim();
      if (path.isEmpty) continue;
      final width = (item['width'] as num?)?.toInt() ?? 0;
      final height = (item['height'] as num?)?.toInt() ?? 0;
      if (width < 1200 || height <= 0) continue;
      final ratio = width / height;
      if (ratio < 1.45 || ratio > 2.0) continue;
      final language = (item['iso_639_1'] ?? '').toString().toLowerCase();
      // `xx` / `none` 与空一样表示「无文字」，这类更可能是剧照。
      final isStill =
          language.isEmpty || language == 'xx' || language == 'none';
      var score = width.toDouble();
      if (ratio >= 1.6 && ratio <= 1.9) score += 400;
      final vote = (item['vote_average'] as num?)?.toDouble() ?? 0;
      score += vote * 12;
      if (!isStill) {
        // 有语言标签的 backdrop 更像官方封面 / 主视觉。
        score +=
            (language == 'zh' ||
                language == 'en' ||
                language == 'ko' ||
                language == 'ja')
            ? 400
            : 120;
      }
      final artwork = _Artwork(
        relayImageUrl(_tmdbImage(path), referer: 'https://www.themoviedb.org/'),
        width: width,
        height: height,
        source: 'tmdb',
        isStill: isStill,
      );
      if (isStill) {
        if (score > bestStillScore) {
          bestStillScore = score;
          bestStill = artwork;
        }
      } else if (score > bestCoverScore) {
        bestCoverScore = score;
        bestCover = artwork;
      }
    }
    return bestCover ?? bestStill;
  }

  Future<List<String?>> _runEpisodeStills(
    String name,
    String year,
    int episodeCount,
    int? seasonHint,
    List<int> episodeNumbers,
  ) async {
    await _acquire();
    try {
      if (ArtworkService._spacing > Duration.zero) {
        await Future<void>.delayed(ArtworkService._spacing);
      }
      var bili = const <String?>[];
      try {
        bili = await _biliEpisodeStills(
          name,
          year,
          episodeCount,
          episodeNumbers,
          seasonHint,
        );
      } catch (e) {
        // B 站风控 / 网络失败只影响 B 站，不能挡住 TMDB 兜底。
        AppLog.w('artwork', '$name 的 B 站分集封面失败，转 TMDB：$e');
      }
      if (bili.any((still) => still != null)) {
        AppLog.i(
          'artwork',
          '$name 的分集封面来源：B 站 '
              '${bili.whereType<String>().length}/$episodeCount 集',
        );
        return bili;
      }
      if (!_tmdbConfigured) {
        AppLog.i('artwork', '$name 没有分集封面：B 站无结果且未配置 TMDB');
        return const <String?>[];
      }
      for (final candidate in episodeTitleCandidates(name)) {
        try {
          final stills = await _tmdbEpisodeStillsForName(
            candidate,
            year,
            episodeCount,
            seasonHint,
            episodeNumbers,
          );
          if (stills.any((still) => still != null)) {
            AppLog.i(
              'artwork',
              '$name 的分集封面来源：TMDB '
                  '${stills.whereType<String>().length}/$episodeCount 集',
            );
            return stills;
          }
        } catch (e) {
          AppLog.w('artwork', '$name 的 TMDB 分集封面失败：$e');
        }
      }
      AppLog.i('artwork', '$name 没有分集封面：B 站与 TMDB 都无结果');
      return const <String?>[];
    } catch (e) {
      AppLog.w('artwork', '$name 的分集封面获取失败：$e');
      return const <String?>[];
    } finally {
      _release();
    }
  }

  Future<List<String?>> _tmdbEpisodeStillsForName(
    String name,
    String year,
    int episodeCount,
    int? seasonHint,
    List<int> episodeNumbers,
  ) async {
    final best = await _tmdbFind(
      name,
      year,
      preferTv: true,
      trailingSequel: true,
    );
    if (best == null) return const <String?>[];
    if ((best['media_type'] ?? '').toString() != 'tv') {
      return const <String?>[];
    }
    final id = (best['id'] as num?)?.toInt() ?? 0;
    if (id <= 0) return const <String?>[];
    final detail = await _tmdbJson('tv/$id', {'language': 'zh-CN'});
    if (detail == null) return const <String?>[];
    final seasonNumbers = pickSeasons(
      detail['seasons'],
      episodeCount,
      seasonHint,
      year: year,
    );
    if (seasonNumbers.isEmpty) return const <String?>[];
    final seasonEpisodes = <int, List<String?>>{};
    for (final number in seasonNumbers) {
      final season = await _tmdbJson('tv/$id/season/$number', {
        'language': 'zh-CN',
      });
      seasonEpisodes[number] = _seasonStills(season);
    }
    return _alignEpisodeStills(seasonEpisodes, episodeCount, episodeNumbers);
  }

  /// 选出与站点集数对应的 TMDB 季：季号提示 → 集数完全一致 → 单季取前 N 集
  /// → 多季集数之和一致 → 年份对得上的季 → 最近一季兜底。
  /// 与 Kazumi/AVBox 的 mapEpisodes 口径一致。
  static List<int> pickSeasons(
    Object? seasons,
    int episodeCount,
    int? seasonHint, {
    String year = '',
  }) {
    if (seasons is! List || episodeCount <= 0) return const [];
    final parsed = <({int number, int count, String airYear})>[];
    for (final raw in seasons) {
      if (raw is! Map) continue;
      final number = (raw['season_number'] as num?)?.toInt() ?? 0;
      final count = (raw['episode_count'] as num?)?.toInt() ?? 0;
      if (number <= 0 || count <= 0) continue;
      final airDate = (raw['air_date'] ?? '').toString().trim();
      final airYear =
          RegExp(r'^(19|20)\d{2}').firstMatch(airDate)?.group(0) ?? '';
      parsed.add((number: number, count: count, airYear: airYear));
    }
    parsed.sort((a, b) => a.number.compareTo(b.number));
    if (parsed.isEmpty) return const [];
    if (seasonHint != null) {
      final hintedIndex = parsed.indexWhere(
        (season) => season.number == seasonHint,
      );
      if (hintedIndex >= 0) {
        final hinted = parsed[hintedIndex];
        // 站点集数不超过该季（更新中 / 缺集）→ 直接用该季。
        if (episodeCount <= hinted.count + 1) return [hinted.number];
        // 站点把连续两季合并编号（第二季 12 集 + 第三季 12 集，
        // 资源站按 24 集排）→ 合并相邻季。
        var total = hinted.count;
        final numbers = <int>[hinted.number];
        for (
          var i = hintedIndex + 1;
          i < parsed.length && numbers.length < 3;
          i++
        ) {
          if (parsed[i].number != numbers.last + 1) break;
          total += parsed[i].count;
          numbers.add(parsed[i].number);
          if (total >= episodeCount) return numbers;
        }
      }
    }
    final exact = parsed
        .where((season) => season.count == episodeCount)
        .toList();
    if (exact.length == 1) return [exact.first.number];
    if (parsed.length == 1 && episodeCount <= parsed.first.count) {
      return [parsed.first.number];
    }
    final total = parsed.fold<int>(0, (sum, season) => sum + season.count);
    if (total == episodeCount) {
      return [for (final season in parsed) season.number];
    }
    // 续作常常只靠年份区分：片名带年份时，优先选该年播出的季。
    if (seasonHint == null && year.isNotEmpty) {
      final byYear = parsed.where((season) => season.airYear == year).toList();
      if (byYear.length == 1) return [byYear.first.number];
    }
    // 多季集数相同（常见 12/12）时集数无法区分，资源站通常列的是当前
    // 正在播的那一季：取最近一季，否则会完全不给封面。
    if (exact.length > 1) return [exact.last.number];
    // 最后兜底：站点集数比最近季少（更新中 / 预告占位），用最近一季补齐。
    if (seasonHint == null && episodeCount <= parsed.last.count) {
      return [parsed.last.number];
    }
    return const [];
  }

  static List<String?> _seasonStills(Object? json) {
    final episodes = json is Map ? json['episodes'] : null;
    if (episodes is! List) return const <String?>[];
    final pairs = <(int, String)>[];
    var max = 0;
    for (final raw in episodes) {
      if (raw is! Map) continue;
      final number = (raw['episode_number'] as num?)?.toInt() ?? 0;
      if (number <= 0) continue;
      final path = (raw['still_path'] ?? '').toString().trim();
      if (path.isEmpty) continue;
      pairs.add((number, _tmdbStill(path)));
      if (number > max) max = number;
    }
    if (max == 0) return const <String?>[];
    final out = List<String?>.filled(max, null);
    for (final pair in pairs) {
      out[pair.$1 - 1] = pair.$2;
    }
    return out;
  }

  static List<String?> _alignEpisodeStills(
    Map<int, List<String?>> seasonEpisodes,
    int episodeCount,
    List<int> episodeNumbers,
  ) {
    final stills = List<String?>.filled(episodeCount, null);
    if (episodeNumbers.length == episodeCount &&
        episodeNumbers.toSet().length == episodeCount) {
      if (seasonEpisodes.length == 1) {
        final list = seasonEpisodes.values.first;
        final max = episodeNumbers.reduce((a, b) => a > b ? a : b);
        if (max <= list.length) {
          for (var i = 0; i < episodeCount; i++) {
            stills[i] = list[episodeNumbers[i] - 1];
          }
          return stills;
        }
      }
    }
    var index = 0;
    final numbers = seasonEpisodes.keys.toList()..sort();
    for (final season in numbers) {
      for (final still in seasonEpisodes[season]!) {
        if (index >= episodeCount) return stills;
        stills[index++] = still;
      }
    }
    return stills;
  }

  /// 从标题识别季号：`第2季` / `Season 2` / `S02`。
  ///
  /// [trailingSequel] 为 true 时，额外把结尾的 ` 2` / ` II` / ` 2nd` 当成
  /// 第二季（动漫站常见「赛博朋克：边缘行者 2」这种写法）。只在分集刮削
  /// 里开启；电影片名（如《玩具总动员2》）仍按完整片名匹配。
  static int? seasonHintOf(String text, {bool trailingSequel = false}) {
    final value = _toHalfWidth(text.trim());
    if (value.isEmpty) return null;
    final zh = RegExp(r'第\s*([0-9]+|[一二三四五六七八九十百零两]+)\s*[季部]')
        .firstMatch(value);
    if (zh != null) {
      final number = _cnNumber(zh.group(1)!);
      if (number != null && number > 0) return number;
    }
    final en = RegExp(
      r'(?:season|series)\s*([0-9]{1,2})',
      caseSensitive: false,
    ).firstMatch(value);
    if (en != null) return int.tryParse(en.group(1)!);
    final ordinal = RegExp(
      r'([0-9]{1,2})(?:st|nd|rd|th)\s+season',
      caseSensitive: false,
    ).firstMatch(value);
    if (ordinal != null) return int.tryParse(ordinal.group(1)!);
    final short = RegExp(
      r'(?:^|[\s._\-:：])S(?:eason)?\s*([0-9]{1,2})(?:[\s._\-]|$)',
      caseSensitive: false,
    ).firstMatch(value);
    if (short != null) return int.tryParse(short.group(1)!);
    if (!trailingSequel) return null;
    final tail = RegExp(
      r'[\s：:\-–—_]\s*(?:第\s*)?'
      r'([2-9]|1[0-9]|II|III|IV|V|VI|VII|VIII|IX|X|2nd|3rd|4th|5th)\s*$',
      caseSensitive: false,
    ).firstMatch(value);
    if (tail == null) return null;
    final token = tail.group(1)!;
    final numeric = int.tryParse(token);
    if (numeric != null) return numeric;
    final ordinalNumber = int.tryParse(
      RegExp(r'^[0-9]+').firstMatch(token)?.group(0) ?? '',
    );
    if (ordinalNumber != null) return ordinalNumber;
    return _romanNumber(token);
  }

  static int? _romanNumber(String raw) {
    const values = {
      'I': 1,
      'II': 2,
      'III': 3,
      'IV': 4,
      'V': 5,
      'VI': 6,
      'VII': 7,
      'VIII': 8,
      'IX': 9,
      'X': 10,
    };
    return values[raw.toUpperCase()];
  }

  static int? _cnNumber(String raw) {
    final direct = int.tryParse(raw);
    if (direct != null) return direct;
    const digits = {
      '零': 0,
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    if (raw == '十') return 10;
    final ten = raw.indexOf('十');
    if (ten >= 0) {
      final tens = ten == 0 ? 1 : digits[raw[0]];
      final ones = ten == raw.length - 1 ? 0 : digits[raw[ten + 1]];
      if (tens == null || ones == null) return null;
      return tens * 10 + ones;
    }
    return digits[raw];
  }

  /// 从站点剧集名提取集号（`第3集` / `EP03` / `03`），与 AVBox 同口径。
  static int episodeNumber(String raw) {
    var text = raw.replaceAll(RegExp(r'\[.*?\]|\(.*?\)|【.*?】'), '');
    text = text.replaceAll(
      RegExp(r'\d+(?:\.\d+)?\s*(?:gb|mb|gib|mib)\b', caseSensitive: false),
      '',
    );
    text = text.replaceAll(RegExp(r'\b(19|20)\d{2}\b'), '');
    text = text.toLowerCase().replaceAll(
      RegExp(
        r'2160p|1080p|720p|480p|4k|h26[45]|x26[45]|hevc|avc|'
        r'\b\d{3,4}[pi]\b|mp4|mkv',
      ),
      '',
    );
    final strong = RegExp(r'(?:ep|第|e)\s?(\d{1,4})').firstMatch(text);
    if (strong != null) return int.tryParse(strong.group(1)!) ?? -1;
    // `Show - 03` 这类用分隔符接集号的形态只接受 1~2 位且必须完整，
    // 避免把 `The.Covenant.2006.108...` 里的 108 当成集号。
    final weak = RegExp(r'[\-.\s]\s?(\d{1,2})(?![0-9])').firstMatch(text);
    if (weak != null) return int.tryParse(weak.group(1)!) ?? -1;
    // 没有 EP/第/Sxx 这类标记时，只接受纯数字集名。
    if (RegExp(r'[a-z\u4e00-\u9fa5]').hasMatch(text)) return -1;
    final digits = text.replaceAll(RegExp(r'\D+'), '');
    if (digits.isEmpty) return -1;
    return int.tryParse(digits) ?? -1;
  }

  /// 从资源名里提取真正的剧名，用于封面匹配。
  ///
  /// `XXX【甄彩】` → `XXX`；`20261026【玉置秋】直播…` → `玉置秋`；
  /// `《玉置秋》尺度…` → `玉置秋`。取不到时保留原片名。
  static String dramaTitle(String raw) {
    final extracted = _extractDramaTitle(raw);
    final cleaned = cleanMetadataTitle(extracted);
    return cleaned.isEmpty ? extracted.trim() : cleaned;
  }

  static String _extractDramaTitle(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return '';
    // 前缀日期：20261026 / 2026-10-26 / [2026-10-26]
    text = text.replaceAll(RegExp(r'^\s*\d{8}\s*'), ' ');
    text = text.replaceAll(
      RegExp(r'^\s*(?:19|20)\d{2}[-./年]\d{1,2}[-./月]\d{1,2}日?\s*'),
      ' ',
    );
    // 前缀演员/频道标签，只去「…」，保留【…】给剧名判断。
    text = text.replaceAll(RegExp(r'^\s*「[^」]{1,30}」\s*'), ' ').trim();
    // 《标题》优先
    final book = RegExp(r'《([^》]{1,80})》').firstMatch(text);
    if (book != null) {
      final inner = book.group(1)!.trim();
      if (inner.isNotEmpty && !_isGenericResourceText(inner)) return inner;
    }
    // 结尾资源标签：XXX【甄彩】/ [HD] / （国语）
    for (var i = 0; i < 3; i++) {
      final before = text;
      text = text
          .replaceAll(
            RegExp(
              r'\s*(?:【[^】]{1,40}】|\[[^\]]{1,40}\]|（[^）]{1,40}）|\([^)]{1,40}\))\s*$',
            ),
            ' ',
          )
          .trim();
      if (text == before) break;
    }
    // 日期后面跟【剧名】直播…：括号里才是剧名
    final bracket = RegExp(r'【([^】]{1,60})】').firstMatch(text);
    if (bracket != null) {
      final inner = bracket.group(1)!.trim();
      final outside = text.replaceAll(RegExp(r'【[^】]*】'), ' ').trim();
      if (inner.isNotEmpty && _isGenericResourceText(outside)) return inner;
    }
    // 演员标签 + 多名字用 / 分隔时取第一个
    text = text
        .replaceAll(RegExp(r'^\s*(?:「[^」]{1,30}」|【[^】]{1,30}】)\s*'), ' ')
        .trim();
    final parts = text.split(RegExp(r'\s*/\s*'));
    if (parts.length > 1 && parts.first.trim().length <= 24) {
      text = parts.first.trim();
    }
    // 开头的直播/回顾等泛词与秒数
    text = text
        .replaceAll(RegExp(r'^\s*(?:直播|回看|回顾|解说|剪辑|花絮|片段|正片片段|二创|混剪)\s*'), ' ')
        .trim();
    text = text.replaceAll(RegExp(r'^\s*\d+秒\s*'), ' ').trim();
    return text;
  }

  static bool _isGenericResourceText(String text) {
    final value = text.trim();
    if (value.isEmpty) return true;
    const words = [
      '直播',
      '回看',
      '回顾',
      '解说',
      '剪辑',
      '花絮',
      '完整版',
      '加长版',
      '抢先版',
      '片段',
      '正片',
      '预告',
      '二创',
      '混剪',
      '第',
    ];
    for (final word in words) {
      if (value.startsWith(word)) return true;
    }
    return value
        .replaceAll(RegExp(r'[\d\s\p{P}\p{S}]', unicode: true), '')
        .isEmpty;
  }

  static const List<String> _metadataTags = [
    '2160p',
    '1080p',
    '720p',
    '480p',
    '4k',
    'hdr',
    'hdr10',
    'dolby',
    'bluray',
    'blu-ray',
    'web-dl',
    'webrip',
    'remux',
    'proper',
    'x265',
    'x264',
    'h264',
    'h265',
    'hevc',
    'avc',
    'aac',
    'dts',
    'atmos',
    '10bit',
    '8bit',
    '国语',
    '粤语',
    '中字',
    '中英',
    '双语',
    '无删减',
    '完整版',
    '加长版',
    '导演剪辑版',
    '加码臻享版',
    '臻享版',
    '加码版',
    '尊享版',
    '特别版',
    '重映版',
    '院线版',
    'imax版',
    'imax',
    '杜比版',
    '点映版',
    '公映版',
    '修复版',
    '高清版',
    '超清版',
    '蓝光版',
    '未删减版',
    '无删减版',
    '抢先版',
    '尝鲜版',
    '会员版',
    '网络版',
    'tv版',
    '普通话版',
    '原声版',
    '双语版',
    '中字版',
    '国粤双语',
    '国英双语',
    '中配版',
    '日语版',
    '国语版',
    '粤语版',
  ];

  /// 版本标签一次替换：按长度倒序，让「中字版」先于「中字」命中，
  /// 避免只删掉词根留下一个孤零零的「版」。
  static final RegExp _metadataTagRegex = RegExp(
    ([..._metadataTags]..sort((a, b) => b.length.compareTo(a.length)))
        .map(RegExp.escape)
        .join('|'),
    caseSensitive: false,
  );

  /// 片名归一：去掉括号里的版本说明、清晰度/压制/语言标签和结尾年份。
  static String cleanMetadataTitle(String raw) {
    var text = raw.replaceAll(
      RegExp(r'\[[^\]]*\]|\([^)]*\)|【[^】]*】|（[^）]*）'),
      ' ',
    );
    text = text.replaceAll(_metadataTagRegex, ' ');
    text = text.replaceAll(
      RegExp(r'\d+(?:\.\d+)?\s*(?:gb|mb|gib|mib)\b', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(
      RegExp(
        r'\.(mkv|mp4|avi|ts|rmvb|flv|m2ts|mov|wmv)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    text = text.replaceAll(RegExp(r'\b(19|20)\d{2}\b'), ' ');
    text = text.replaceAll(RegExp(r'[_\.]+'), ' ');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.replaceAll(RegExp(r'^[-–—]+|[-–—]+$'), '').trim();
  }

  /// 去掉季号后缀，得到适合元数据搜索的主标题。
  static String stripSeasonSuffix(String value, {bool trailingSequel = false}) {
    var text = value.replaceAll(RegExp(r'第\s*[0-9一二三四五六七八九十两]+\s*[季部]'), ' ');
    text = text.replaceAll(
      RegExp(r'season\s*[0-9]{1,2}', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'([0-9]{1,2})(?:st|nd|rd|th)\s+season', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'(?:^|[\s._-])S[0-9]{1,2}(?:[\s._-]|$)', caseSensitive: false),
      ' ',
    );
    if (trailingSequel) {
      text = text.replaceAll(
        RegExp(
          r'[\s：:\-–—_]\s*(?:第\s*)?'
          r'(?:[2-9]|1[0-9]|II|III|IV|V|VI|VII|VIII|IX|X|2nd|3rd|4th|5th)\s*$',
          caseSensitive: false,
        ),
        ' ',
      );
    }
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// 片名归一后的比较键：只用于「是不是同一部片」的判断。
  ///
  /// 去掉标点 / 符号 / 空白 / 配音版本标记，保留文字与数字。
  /// 「鬼灭之刃 柱训练篇」和「鬼灭之刃」会得到不同的键，避免跨季串片。
  static String titleMatchKey(String raw) {
    var text = _toHalfWidth(dramaTitle(raw));
    if (text.isEmpty) text = _toHalfWidth(raw.trim());
    text = text.replaceAll(RegExp('<[^>]*>'), ' ');
    final book = RegExp(r'《([^》]{1,80})》').firstMatch(text);
    if (book != null) text = book.group(1)!;
    text = text.toLowerCase();
    // 配音版本不是片名身份的一部分；同一部番的中配/粤配封面相同。
    text = text.replaceAll(RegExp(r'(中配版|粤配版|国语版|日语版|台配版|中配|粤配|国语|日语|台配)'), '');
    // 「：」「·」「×」「（）」等标点在两边都折叠掉，避免同片不同键。
    return text.replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');
  }

  static _TitleInfo _titleInfo(String raw, {bool trailingSequel = false}) {
    var text = dramaTitle(raw);
    if (text.isEmpty) text = raw.trim();
    final hint = seasonHintOf(text, trailingSequel: trailingSequel);
    final base = hint == null
        ? text
        : stripSeasonSuffix(text, trailingSequel: trailingSequel);
    return _TitleInfo(
      key: titleMatchKey(base.isEmpty ? text : base),
      season: hint ?? 1,
      explicitSeason: hint != null,
      dub: RegExp(r'中配|粤配|国语|日语|台配').hasMatch(raw),
    );
  }

  static String _toHalfWidth(String text) {
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      if (rune == 0x3000) {
        buffer.write(' ');
      } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
        buffer.writeCharCode(rune - 0xFEE0);
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  /// 元数据搜索候选：原名 → 去版本标签 → 去季号。
  static List<String> titleCandidates(String raw) {
    final original = raw.trim();
    if (original.isEmpty) return const [];
    final cleaned = cleanMetadataTitle(original);
    final base = stripSeasonSuffix(cleaned);
    final list = <String>[];
    void add(String value) {
      final text = value.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty || list.contains(text)) return;
      list.add(text);
    }

    // 先搜最干净的片名：原始资源名里的集数 / 清晰度标签会把搜索结果带偏。
    add(cleaned);
    add(base);
    add(original);
    return list;
  }

  /// 分集刮削候选：常规候选之外，把结尾的 ` 2` 当季号剥掉再搜一次。
  ///
  /// 例如「赛博朋克：边缘行者 2」→「赛博朋克：边缘行者」，配合
  /// `seasonHint = 2` 定位到第二季；第一季不会被误选。
  static List<String> episodeTitleCandidates(String raw) {
    final list = <String>[...titleCandidates(raw)];
    final stripped = stripSeasonSuffix(
      dramaTitle(raw),
      trailingSequel: true,
    ).trim();
    if (stripped.isNotEmpty && !list.contains(stripped)) list.add(stripped);
    return list;
  }

  /// 从片名里取年份（用于补全调用方没传 year 的场景）。
  static String metadataYear(String raw) {
    final matches = RegExp(r'(19|20)\d{2}').allMatches(raw);
    if (matches.isEmpty) return '';
    return matches.last.group(0)!;
  }

  /// TMDB 请求统一出口：传输失败时把「域名被污染 / 需要代理」讲清楚。
  Future<HttpResponseText> _tmdbGet(
    String path, {
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
  }) async {
    final url = Uri.parse('https://api.themoviedb.org/3/$path')
        .replace(queryParameters: query)
        .toString();
    try {
      return await http.getText(
        url,
        headers: headers,
        timeout: const Duration(seconds: 15),
      );
    } on AppHttpException catch (e) {
      // 401 / 404 这类是凭据或数据问题，原样抛出，别用代理提示盖住。
      if (e.statusCode != null) rethrow;
      throw AppHttpException(
        '连不上 api.themoviedb.org：${await _tmdbFailureReason(e)}',
      );
    }
  }

  /// 传输层失败时给一句能照着做的原因：很多时候是域名被 DNS 污染，不是配置错。
  Future<String> _tmdbFailureReason(AppHttpException error) async {
    final proxyActive = ProxyRuntime.instance.enabled;
    var addresses = const <String>[];
    try {
      final resolved = await InternetAddress.lookup('api.themoviedb.org')
          .timeout(const Duration(seconds: 5));
      addresses = [for (final item in resolved) item.address];
    } catch (_) {
      // 解析失败按「没有可用地址」处理
    }
    final diagnosis = describeTmdbDns(
      addresses: addresses,
      proxyActive: proxyActive,
    );
    return '${error.message}。$diagnosis';
  }

  /// TMDB 是否已配置（v3 Key 或 v4 Token 任一可用）。
  bool get _tmdbConfigured => _tmdbCredential().isConfigured;

  /// 读取并归一 TMDB 凭据（v3 Key / v4 Token，见 [TmdbCredential]）。
  ///
  /// 填了但格式不对时只记一条脱敏日志，然后按「未配置」处理，
  /// 免得把一份错配置当成能用的来源反复请求。
  TmdbCredential _tmdbCredential() {
    final settings = config();
    final credential = TmdbCredential.resolve(
      apiKey: settings.tmdbApiKey,
      readToken: settings.tmdbReadToken,
    );
    if (!credential.isConfigured && credential.problem.isNotEmpty) {
      AppLog.w('artwork', 'TMDB 凭据无法识别：${credential.problem}');
    }
    return credential;
  }

  static String _tmdbImage(String path) => tmdbImageUrl(path);

  static String _tmdbStill(String path) => tmdbImageUrl(path, size: 'w780');
}
