part of 'artwork_service.dart';

// B3 拆分：bili provider 实现（extension 同库，行为与拆分前一致）。
extension _ArtworkBili on ArtworkService {
  // ------------------------------------------------------------------ B 站

  /// B 站番剧 / 影视的官方横图。
  ///
  /// 优先 `bkg_cover`（条目背景横图），没有就用第一集的 16:9 封面。
  /// hdslb CDN 国内直连很快，而且标题是 B 站自己匹配好的，准确率比
  /// 中文片名去 IMDb 撞运气高得多。
  Future<_Artwork?> _biliBackdrop(String name, String year) async {
    final cookie = await _biliCookieValue();
    if (cookie.isEmpty) return null;
    final seen = <int>{};
    for (final candidate in _ArtworkTmdb.titleCandidates(name)) {
      try {
        final hit = await _biliSearch(candidate, year, cookie, 0, null);
        if (hit == null) continue;
        final seasonId = (hit['season_id'] as num?)?.toInt() ?? 0;
        if (seasonId <= 0 || !seen.add(seasonId)) continue;
        final result = await _biliSeason(seasonId, cookie);
        if (result == null) continue;
        // 条目背景图通常是 1920×1080；分集封面实测常为 960×600，
        // 不能按 1600×900 冒充高清图，否则会提前压过更高清的豆瓣 / TMDB。
        final background = (result['bkg_cover'] ?? '').toString().trim();
        if (background.isNotEmpty) {
          return _Artwork(
            relayImageUrl(
              _biliHttpsUrl(background),
              referer: 'https://www.bilibili.com/',
            ),
            width: 1600,
            height: 900,
            source: 'bilibili',
          );
        }
        for (final episode
            in result['episodes'] is List
                ? result['episodes'] as List
                : const <Object>[]) {
          if (episode is! Map) continue;
          final raw = (episode['cover'] ?? episode['ep_cover'] ?? '')
              .toString()
              .trim();
          if (raw.isEmpty) continue;
          return _Artwork(
            relayImageUrl(
              _biliHttpsUrl(raw),
              referer: 'https://www.bilibili.com/',
            ),
            // 保守估值：分集封面多为 960×600，只作为兜底候选参与仲裁。
            width: 960,
            height: 600,
            source: 'bilibili',
            isStill: true,
          );
        }
      } catch (e) {
        AppLog.w('artwork', 'B 站横图获取失败（$candidate）：$e');
        return null;
      }
    }
    return null;
  }

  /// B 站番剧分集封面：无需 Key，国内可直连。
  Future<List<String?>> _biliEpisodeStills(
    String name,
    String year,
    int episodeCount,
    List<int> episodeNumbers,
    int? seasonHint,
  ) async {
    var cookie = await _biliCookieValue();
    if (cookie.isEmpty) return const <String?>[];
    for (final candidate in _ArtworkTmdb.episodeTitleCandidates(name)) {
      try {
        final stills = await _biliStillsForCandidate(
          candidate,
          cookie,
          year,
          episodeCount,
          episodeNumbers,
          seasonHint,
        );
        if (stills != null) return stills;
      } on AppHttpException catch (e) {
        // 412/403 基本是 Cookie 失效或风控：清缓存、重新取首页 Cookie，
        // 当前候选重试一次；其它错误交给上层转 TMDB。
        if (e.statusCode != 412 && e.statusCode != 403) rethrow;
        AppLog.w('artwork', 'B 站搜索被拦截（HTTP ${e.statusCode}），刷新 Cookie 后重试');
        _biliCookie = null;
        _biliCookieAt = null;
        _wbiMixinKey = null;
        _wbiKeyAt = null;
        cookie = await _biliCookieValue();
        if (cookie.isEmpty) rethrow;
        final stills = await _biliStillsForCandidate(
          candidate,
          cookie,
          year,
          episodeCount,
          episodeNumbers,
          seasonHint,
        );
        if (stills != null) return stills;
      }
    }
    return const <String?>[];
  }

  Future<List<String?>?> _biliStillsForCandidate(
    String candidate,
    String cookie,
    String year,
    int episodeCount,
    List<int> episodeNumbers,
    int? seasonHint,
  ) async {
    final hit = await _biliSearch(
      candidate,
      year,
      cookie,
      episodeCount,
      seasonHint,
    );
    if (hit == null) return null;
    final seasonId = (hit['season_id'] as num?)?.toInt() ?? 0;
    if (seasonId <= 0) return null;
    final result = await _biliSeason(seasonId, cookie);
    final stills = _biliStillsFromSeason(result, episodeCount, episodeNumbers);
    return stills.any((still) => still != null) ? stills : null;
  }

  static List<String?> _biliStillsFromSeason(
    Object? result,
    int episodeCount,
    List<int> episodeNumbers,
  ) {
    final episodes = result is Map ? result['episodes'] : null;
    if (episodes is! List) return const <String?>[];
    final numbered = <(int, String)>[];
    final unnumbered = <String>[];
    for (final raw in episodes) {
      if (raw is! Map) continue;
      final cover = (raw['cover'] ?? raw['ep_cover'] ?? '').toString().trim();
      if (cover.isEmpty) continue;
      final url = cover.startsWith('http://')
          ? 'https://${cover.substring(7)}'
          : cover;
      final number = _ArtworkTmdb.episodeNumber(
        (raw['title'] ?? '').toString(),
      );
      if (number > 0) {
        numbered.add((number, url));
      } else {
        unnumbered.add(url);
      }
    }
    if (numbered.isEmpty && unnumbered.isEmpty) return const <String?>[];
    numbered.sort((a, b) => a.$1.compareTo(b.$1));
    final byNumber = <int, String>{
      for (final entry in numbered) entry.$1: entry.$2,
    };
    final max = numbered.isEmpty ? 0 : numbered.last.$1;
    final stills = List<String?>.filled(episodeCount, null);
    if (episodeNumbers.length == episodeCount &&
        episodeNumbers.toSet().length == episodeCount &&
        max > 0) {
      final valid = episodeNumbers.every(
        (number) => number > 0 && number <= max && byNumber.containsKey(number),
      );
      if (valid) {
        for (var i = 0; i < episodeCount; i++) {
          stills[i] = byNumber[episodeNumbers[i]];
        }
        return stills;
      }
    }
    // 集号对不上时按集号顺序回填。预告 / 花絮没有集号，不能混进正片序列，
    // 否则会把「预告」封面当成第一集，后面全部错位。
    final ordered = numbered.isNotEmpty
        ? [for (final entry in numbered) entry.$2]
        : unnumbered;
    for (var i = 0; i < episodeCount && i < ordered.length; i++) {
      stills[i] = ordered[i];
    }
    return stills;
  }

  Future<String> _biliCookieValue() async {
    final now = DateTime.now();
    final cached = _biliCookie;
    final at = _biliCookieAt;
    if (cached != null &&
        at != null &&
        now.difference(at) < const Duration(hours: 6)) {
      return cached;
    }
    // 搜索风控只认首页下发的 buvid3 + b_nut。finger/spi 的 b_3/b_4
    // 单独使用会稳定 412（2026-11 实测），所以首页优先、SPI 兜底。
    try {
      await http.probeText(
        'https://www.bilibili.com/',
        headers: {
          'User-Agent': ArtworkService._desktopUa,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9',
        },
        timeout: const Duration(seconds: 12),
        maxBytes: 4096,
      );
      final warm = http.cookiesFor('https://www.bilibili.com/');
      if (warm.isNotEmpty) {
        _biliCookie = warm;
        _biliCookieAt = now;
        return warm;
      }
    } catch (e) {
      AppLog.w('artwork', 'B 站首页 Cookie 获取失败：$e');
    }
    // 兜底：首页不可用时再用 finger/spi（部分网络下仍可能被搜索风控拦）。
    try {
      final res = await http.getText(
        'https://api.bilibili.com/x/frontend/finger/spi',
        headers: {
          'User-Agent': ArtworkService._desktopUa,
          'Referer': 'https://www.bilibili.com/',
          'Accept': 'application/json',
        },
        timeout: const Duration(seconds: 12),
      );
      final decoded = jsonDecode(res.body);
      final data = decoded is Map ? decoded['data'] : null;
      final b3 = data is Map ? (data['b_3'] ?? '').toString().trim() : '';
      final b4 = data is Map ? (data['b_4'] ?? '').toString().trim() : '';
      final cookie = [
        if (b3.isNotEmpty) 'buvid3=$b3',
        if (b4.isNotEmpty) 'buvid4=$b4',
      ].join('; ');
      if (cookie.isNotEmpty) {
        _biliCookie = cookie;
        _biliCookieAt = now;
      }
      return cookie;
    } catch (e) {
      AppLog.w('artwork', 'B 站指纹获取失败：$e');
      return '';
    }
  }

  Future<Map<String, dynamic>?> _biliSearch(
    String name,
    String year,
    String cookie,
    int episodeCount,
    int? seasonHint,
  ) async {
    final query = _ArtworkTmdb._titleInfo(name, trailingSequel: true);
    if (query.key.isEmpty) return null;
    // 显式季号优先；否则用片名里的季号（`第二季` / `2`）。
    final wantedSeason =
        seasonHint ?? (query.explicitSeason ? query.season : null);
    Map<String, dynamic>? best;
    var bestScore = 0;
    var bestYear = '';
    var bestType = '';
    var confident = false;
    // 番剧和影视（国产剧 / 自制剧）属于两个分类：只搜 media_bangumi 会漏掉
    // 大量真人剧。先搜番剧；如果已经按季号 + 集数精确命中，就不再多打一次
    // 接口，减少触发风控的概率。
    for (final searchType in const ['media_bangumi', 'media_ft']) {
      final List results;
      try {
        results = await _biliSearchResults(searchType, name, cookie);
      } catch (e) {
        // 412/403 要交给上层刷新 Cookie 后重试；media_ft 失败只跳过该分类。
        if (searchType == 'media_bangumi') rethrow;
        AppLog.w('artwork', 'B 站 $searchType 搜索失败，跳过：$e');
        continue;
      }
      for (final item in results) {
        if (item is! Map) continue;
        final title = _cleanBiliText((item['title'] ?? '').toString());
        final original = _cleanBiliText((item['org_title'] ?? '').toString());
        final titleInfo = _ArtworkTmdb._titleInfo(title, trailingSequel: true);
        final originalInfo = _ArtworkTmdb._titleInfo(
          original,
          trailingSequel: true,
        );
        // 只认归一后完全一致的片名。以前用 contains 通配，
        // 「鬼灭之刃 柱训练篇」「鬼灭之刃 第二季」都会被当成「鬼灭之刃」，
        // 再按集数决胜就会刮到完全错误的季。
        final hitInfo = _biliTitleHit(query, titleInfo)
            ? titleInfo
            : (_biliTitleHit(query, originalInfo) ? originalInfo : null);
        if (hitInfo == null) continue;
        final hitSeason = titleInfo.explicitSeason
            ? titleInfo.season
            : (originalInfo.explicitSeason ? originalInfo.season : null);
        var seasonPenalty = 0;
        if (wantedSeason != null) {
          // 没有季号标记的条目按第一季处理：搜第二季时不能拿第一季来顶。
          if ((hitSeason ?? 1) != wantedSeason) continue;
        } else if (hitSeason != null && hitSeason > 1) {
          // 片名没写季号时不直接丢弃续作：资源站常把「某某 第二季」写成
          // 普通片名，直接排除会一个候选都命中不了。这里只降权，
          // 有第一季时仍然优先第一季。
          seasonPenalty = -20;
        }
        final epSize = (item['ep_size'] as num?)?.toInt() ?? 0;
        var score = 100 + seasonPenalty;
        if (wantedSeason == null && hitSeason == null) score += 10;
        final pubYear = _yearFromBiliTime(item['pubtime']);
        if (year.isNotEmpty && pubYear == year) score += 10;
        if (episodeCount > 0 && epSize > 0) {
          final diff = (epSize - episodeCount).abs();
          if (diff == 0) {
            score += 8;
          } else if (diff <= 2) {
            score += 3;
          } else if (diff > 6) {
            score -= 6;
          }
        }
        // 同一部番的中配/粤配封面相同：没有指定配音时优先原版条目。
        final hitDub = titleInfo.dub || originalInfo.dub;
        if (hitDub) score += query.dub ? 2 : -2;
        if (score > bestScore) {
          bestScore = score;
          bestYear = pubYear;
          best = Map<String, dynamic>.from(item);
          bestType = searchType;
          confident =
              epSize > 0 &&
              epSize == episodeCount &&
              (wantedSeason == null
                  ? hitSeason == null
                  : (hitSeason ?? 1) == wantedSeason);
        }
      }
      if (best != null && confident) break;
    }
    final picked = best == null
        ? '无结果'
        : '选中 ${_cleanBiliText((best['title'] ?? '').toString())} '
              '[$bestType] ep=${best['ep_size']} 年份=$bestYear';
    AppLog.i(
      'artwork',
      'B 站匹配 $name → key=${query.key} 季=${wantedSeason ?? 1} $picked',
    );
    return best;
  }

  /// B 站命中判定：完全一致优先；「主标题 + 副标题」允许前缀命中，
  /// 但续作 / 篇章 / 剧场版必须排除。
  ///
  /// 例：「复仇者联盟4 加码臻享版」清洗成「复仇者联盟4」后，B 站条目是
  /// 「复仇者联盟4：终局之战」，属于同一部片；而「鬼灭之刃」不能命中
  /// 「鬼灭之刃 柱训练篇」。
  static bool _biliTitleHit(_TitleInfo query, _TitleInfo hit) {
    if (query.key == hit.key) return true;
    final short = query.key.length <= hit.key.length ? query.key : hit.key;
    final long = query.key.length <= hit.key.length ? hit.key : query.key;
    if (short.length < 4 || !long.startsWith(short)) return false;
    final suffix = long.substring(short.length);
    return !RegExp(
      r'(第|篇|季|章|剧场版|ova|oad|special|final|最终|完结|前传|后传|外传|特别|上篇|下篇|中篇|part|[0-9])',
      caseSensitive: false,
    ).hasMatch(suffix);
  }

  Future<List> _biliSearchResults(
    String searchType,
    String keyword,
    String cookie,
  ) async {
    final params = <String, String>{
      'search_type': searchType,
      'keyword': keyword,
      // 默认只返回 10 条，正片（第一季）常被续作/中配版挤出列表；
      // 放宽到 30 条才能看到全部候选。
      'page_size': '30',
    };
    // WBI 签名：搜索接口对未签名的请求风控更严，带上 `w_rid` + `wts`
    // 能明显降低 412。取不到密钥时退回普通接口，不让签名故障挡住刮削。
    var endpoint = 'https://api.bilibili.com/x/web-interface/search/type';
    final mixinKey = await _wbiMixinKeyValue(cookie);
    if (mixinKey.isNotEmpty) {
      params.addAll(_wbiSign(params, mixinKey));
      endpoint = 'https://api.bilibili.com/x/web-interface/wbi/search/type';
    }
    final res = await http.getText(
      Uri.parse(endpoint).replace(queryParameters: params).toString(),
      headers: {
        'User-Agent': ArtworkService._desktopUa,
        'Referer': 'https://www.bilibili.com/',
        'Accept': 'application/json',
        'Cookie': cookie,
      },
      timeout: const Duration(seconds: 15),
    );
    final decoded = jsonDecode(res.body);
    if (decoded is! Map) return const [];
    final code = decoded['code'];
    if (code is num && code.toInt() != 0) return const [];
    final data = decoded['data'];
    final results = data is Map ? data['result'] : null;
    return results is List ? results : const [];
  }

  /// WBI mixinKey 的固定重排表（B 站前端常量）。
  static const List<int> _wbiMixinKeyEncTab = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
    37,
    48,
    7,
    16,
    24,
    55,
    40,
    61,
    26,
    17,
    0,
    1,
    60,
    51,
    30,
    4,
    22,
    25,
    54,
    21,
    56,
    59,
    6,
    63,
    57,
    62,
    11,
    36,
    20,
    34,
    44,
    52,
  ];

  /// 取 WBI 的 mixinKey：`nav` 接口不需要登录，未登录也会返回 `wbi_img`。
  Future<String> _wbiMixinKeyValue(String cookie) async {
    final now = DateTime.now();
    final cached = _wbiMixinKey;
    final at = _wbiKeyAt;
    if (cached != null &&
        at != null &&
        now.difference(at) < const Duration(hours: 6)) {
      return cached;
    }
    try {
      final res = await http.getText(
        'https://api.bilibili.com/x/web-interface/nav',
        headers: {
          'User-Agent': ArtworkService._desktopUa,
          'Referer': 'https://www.bilibili.com/',
          'Accept': 'application/json',
          'Cookie': cookie,
        },
        timeout: const Duration(seconds: 12),
      );
      final decoded = jsonDecode(res.body);
      // 未登录时 code=-101，但 data.wbi_img 仍然存在，不能按 code 判断。
      final data = decoded is Map ? decoded['data'] : null;
      final wbi = data is Map ? data['wbi_img'] : null;
      final imgKey = _wbiKeyFromUrl(
        wbi is Map ? (wbi['img_url'] ?? '').toString() : '',
      );
      final subKey = _wbiKeyFromUrl(
        wbi is Map ? (wbi['sub_url'] ?? '').toString() : '',
      );
      if (imgKey.isEmpty || subKey.isEmpty) return '';
      final orig = imgKey + subKey;
      final mixin = StringBuffer();
      for (final index in _wbiMixinKeyEncTab) {
        if (index >= orig.length || mixin.length >= 32) break;
        mixin.write(orig[index]);
      }
      final key = mixin.toString();
      if (key.length != 32) return '';
      _wbiMixinKey = key;
      _wbiKeyAt = now;
      return key;
    } catch (e) {
      AppLog.w('artwork', 'B 站 WBI 密钥获取失败：$e');
      return '';
    }
  }

  /// 从 `https://i0.hdslb.com/bfs/wbi/<key>.png` 里取出 `<key>`。
  static String _wbiKeyFromUrl(String url) {
    final name = url.split('/').last.trim();
    if (name.isEmpty) return '';
    final dot = name.indexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /// 生成 `wts` / `w_rid`：按 key 排序 → 过滤 `!'()*` → RFC 3986 编码
  /// → 拼 mixinKey 后取 MD5。
  static Map<String, String> _wbiSign(
    Map<String, String> params,
    String mixinKey,
  ) {
    final wts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
    final all = <String, String>{...params, 'wts': wts};
    final keys = all.keys.toList()..sort();
    final query = keys
        .map((key) {
          final value = all[key]!.replaceAll(RegExp(r"[!'()*]"), '');
          return '${_wbiEncode(key)}=${_wbiEncode(value)}';
        })
        .join('&');
    return {
      'wts': wts,
      'w_rid': md5.convert(utf8.encode('$query$mixinKey')).toString(),
    };
  }

  /// `encodeURIComponent` 口径：空格编码成 %20，而不是 `+`。
  static String _wbiEncode(String input) {
    final out = StringBuffer();
    for (final byte in utf8.encode(input)) {
      final plain =
          (byte >= 0x30 && byte <= 0x39) || // 0-9
          (byte >= 0x41 && byte <= 0x5A) || // A-Z
          (byte >= 0x61 && byte <= 0x7A) || // a-z
          byte == 0x2D || // -
          byte == 0x2E || // .
          byte == 0x5F || // _
          byte == 0x7E; // ~
      if (plain) {
        out.writeCharCode(byte);
      } else {
        out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    return out.toString();
  }

  static String _yearFromBiliTime(Object? raw) {
    if (raw is num && raw > 0) {
      final value = raw.toInt();
      final millis = value > 1000000000000 ? value : value * 1000;
      return '${DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).year}';
    }
    final text = raw?.toString().trim() ?? '';
    final match = RegExp(r'(19|20)\d{2}').firstMatch(text);
    return match?.group(0) ?? '';
  }

  Future<Map<String, dynamic>?> _biliSeason(int seasonId, String cookie) async {
    final res = await http.getText(
      Uri.parse('https://api.bilibili.com/pgc/view/web/season')
          .replace(queryParameters: {'season_id': '$seasonId'})
          .toString(),
      headers: {
        'User-Agent': ArtworkService._desktopUa,
        'Referer': 'https://www.bilibili.com/',
        'Accept': 'application/json',
        'Cookie': cookie,
      },
      timeout: const Duration(seconds: 15),
    );
    final decoded = jsonDecode(res.body);
    if (decoded is! Map) return null;
    final code = decoded['code'];
    if (code is num && code.toInt() != 0) return null;
    final result = decoded['result'];
    return result is Map ? Map<String, dynamic>.from(result) : null;
  }

  static String _biliHttpsUrl(String raw) =>
      raw.startsWith('http://') ? 'https://${raw.substring(7)}' : raw;

  static String _cleanBiliText(String raw) {
    var text = raw.replaceAll(RegExp('<[^>]*>'), '');
    text = text
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
    return text.trim();
  }
}
