part of 'artwork_service.dart';

// B3 拆分：so360 provider 实现（extension 同库，行为与拆分前一致）。
extension _ArtworkSo360 on ArtworkService {
  // ------------------------------------------------------------------- 360

  /// 360 图片搜索兜底（Win-box 同款）：无 Key、无鉴权，中文影视物料最全。
  ///
  /// 接口：`https://image.so.com/j?q=<关键词>&src=srp&sn=0&pn=10`
  /// 关键词先用「横版 封面 / 海报」，没有封面再退「横版 剧照 / 壁纸」。
  Future<_Artwork?> _so360Backdrop(String name, String year) async {
    final title = _ArtworkTmdb.dramaTitle(name).isEmpty
        ? name.trim()
        : _ArtworkTmdb.dramaTitle(name);
    // 两个字的通用片名（如《爸爸》）会搜到《爸爸去哪儿》，宁可不补。
    if (_ArtworkTmdb.titleMatchKey(title).length < 3) return null;
    final prefix = year.trim().isEmpty ? title : '$title ${year.trim()}';
    for (final suffix in const ['横版 封面', '横版 剧照', '高清 壁纸']) {
      final candidates = await _fetchSo360('$prefix $suffix');
      final best = pickSo360Backdrop(candidates, title, year: year);
      if (best != null) {
        AppLog.i('artwork', '$name 360 补图命中 ${best.width}x${best.height}');
        return _Artwork(
          relayImageUrl(best.url, referer: 'https://image.so.com/'),
          width: best.width,
          height: best.height,
          source: '360',
          isStill: !_ArtworkImdb._looksLikeCover(best.title),
        );
      }
    }
    return null;
  }

  Future<List<So360Image>> _fetchSo360(String keyword) async {
    try {
      final uri = Uri.https('image.so.com', '/j', {
        'q': keyword,
        'src': 'srp',
        'correct': keyword,
        'sn': '0',
        'pn': '10',
      });
      final res = await http.getText(
        uri.toString(),
        headers: const {
          'Accept': 'application/json',
          'User-Agent': ArtworkService._desktopUa,
          'Referer': 'https://image.so.com/',
        },
        timeout: const Duration(seconds: 6),
      );
      return parseSo360(jsonDecode(res.body));
    } catch (e) {
      AppLog.w('artwork', '360 图片搜索失败（$keyword）：$e');
      return const [];
    }
  }

  /// 解析 360 图片搜索结果（纯函数，供单测）。
  static List<So360Image> parseSo360(Object? json) {
    if (json is! Map) return const [];
    final list = json['list'];
    if (list is! List) return const [];
    final out = <So360Image>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final url = (raw['img'] ?? raw['thumb'] ?? '').toString().trim();
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) continue;
      final title = (raw['title'] ?? raw['litetitle'] ?? '').toString().trim();
      final width = int.tryParse((raw['width'] ?? '').toString()) ?? 0;
      final height = int.tryParse((raw['height'] ?? '').toString()) ?? 0;
      out.add(So360Image(title: title, url: url, width: width, height: height));
    }
    return out;
  }

  static final RegExp _relevanceNoise = RegExp(
    r'''[\s·・\-—_.,，。:：;；!！?？'"“”‘’()（）\[\]【】<>《》/\\|]+''',
  );

  /// 相关性比较键：小写 + 去空白 / 常见标点。
  static String _relevanceKey(String raw) =>
      _ArtworkTmdb._toHalfWidth(raw)
          .toLowerCase()
          .replaceAll(_relevanceNoise, '');

  static int _cn2num(String token) {
    const digits = {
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
    if (RegExp(r'^\d+$').hasMatch(token)) return int.tryParse(token) ?? 0;
    final match = RegExp(r'^([一二三四五六七八九]?)(十?)([一二三四五六七八九]?)$')
        .firstMatch(token);
    if (match == null) return 0;
    final head = match.group(1) ?? '';
    final ten = match.group(2) ?? '';
    final tail = match.group(3) ?? '';
    if (head.isEmpty && ten.isEmpty && tail.isEmpty) return 0;
    final tens = ten.isNotEmpty
        ? (head.isEmpty ? 10 : (digits[head] ?? 0) * 10)
        : 0;
    final ones = tail.isEmpty ? 0 : (digits[tail] ?? 0);
    final value = tens + ones;
    return value > 0 ? value : (digits[head] ?? 0);
  }

  /// 「第4季 / 第四季 / 第十二部」→ 季号；没有季号返回 0。
  static int so360SeasonNo(String raw) {
    final match = RegExp(r'第\s*(\d+|[一二两三四五六七八九十]+)\s*[季部]').firstMatch(raw);
    if (match == null) return 0;
    return _cn2num(match.group(1)!);
  }

  /// 360 结果相关性（Win-box 同款）：结果标题与查询词要有足够长的共同子串
  /// （中文 ≥4 字 / 拉丁 ≥6 字符）；查询带季号时结果必须是同一季。
  ///
  /// 长剧情式片名直接搜会撞上无关图，宁可不出封面也不给错图。
  static bool so360RelevantHit(String query, String title) {
    final q = _relevanceKey(query);
    final t = _relevanceKey(title);
    if (q.isEmpty || t.isEmpty) return false;
    final season = so360SeasonNo(query);
    if (season > 0 && so360SeasonNo(title) != season) return false;
    if (t.contains(q) || q.contains(t)) return true;
    final min = RegExp(r'[\u3400-\u9fff]').hasMatch(q) ? 4 : 6;
    final shorter = q.length <= t.length ? q : t;
    final longer = q.length <= t.length ? t : q;
    for (var length = shorter.length; length >= min; length--) {
      for (var i = 0; i + length <= shorter.length; i++) {
        if (longer.contains(shorter.substring(i, i + length))) return true;
      }
    }
    return false;
  }

  /// 从 360 结果里挑一张可用的横图（纯函数，供单测）。
  ///
  /// 过滤：竖图 / 缩略图 / 年份冲突 / 自媒体解说 / 网盘下载文 / B 站与百度
  /// 缩略图 CDN；排序：剧照关键词加分，越接近 16:9 越优先，同分取面积大的。
  static So360Image? pickSo360Backdrop(
    List<So360Image> candidates,
    String name, {
    String year = '',
  }) {
    final wanted = _relevanceKey(name);
    if (wanted.isEmpty) return null;
    final picked = <So360Image>[];
    for (final candidate in candidates) {
      final ratio = candidate.height > 0
          ? candidate.width / candidate.height
          : 0.0;
      if (candidate.width < 800 ||
          candidate.height < 400 ||
          ratio < 1.4 ||
          ratio > 2.4) {
        continue;
      }
      if (!_relevanceKey(candidate.title).contains(wanted)) continue;
      if (!so360RelevantHit(name, candidate.title)) continue;
      if (_ArtworkImdb._junkCoverTitle(candidate.title)) continue;
      if (RegExp(
        r'(游戏|攻略|下载|百度云|网盘|资源)',
        caseSensitive: false,
      ).hasMatch(candidate.title)) {
        continue;
      }
      final host = (Uri.tryParse(candidate.url)?.host ?? '').toLowerCase();
      if (host.contains('hdslb.com') || host.contains('bilibili')) continue;
      if (host.contains('baidu.com') || host.contains('bdstatic.com')) {
        continue;
      }
      final years = RegExp(r'(?:19|20)\d{2}')
          .allMatches(candidate.title)
          .map((match) => match.group(0)!)
          .toSet();
      final wantedYear = year.trim();
      if (wantedYear.isNotEmpty &&
          years.isNotEmpty &&
          !years.contains(wantedYear)) {
        continue;
      }
      if (picked.any((item) => item.url == candidate.url)) continue;
      picked.add(candidate);
    }
    if (picked.isEmpty) return null;
    double score(So360Image candidate) {
      var value = 0.0;
      if (_ArtworkImdb._looksLikeCover(candidate.title)) {
        value += 25;
      } else if (RegExp(
        r'剧照|横版|壁纸|still|backdrop',
        caseSensitive: false,
      ).hasMatch(candidate.title)) {
        value += 10;
      }
      if (RegExp(r'下载|百度云|网盘|资源').hasMatch(candidate.title)) {
        value -= 20;
      }
      value -= ((candidate.width / candidate.height) - 16 / 9).abs();
      return value;
    }

    picked.sort((a, b) {
      final byScore = score(b).compareTo(score(a));
      if (byScore != 0) return byScore;
      return (b.width * b.height).compareTo(a.width * a.height);
    });
    return picked.first;
  }

  /// 只处理必应 `m="..."` 属性里用到的 HTML 实体。
  static String _htmlUnescape(String raw) => raw
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  /// TVmaze 分集剧照：先按 IMDb id 映射，映射不到再用英文片名 + 年份搜索。
  ///
  /// 日韩 / 国产剧在 TVmaze 上常常没有 IMDb 映射，但用英文名能搜到
  /// （《漫长的季节》→ The Long Season），剧照通常是 1920×1080。
  ///
  /// 接口不返回尺寸；`original_untouched` 对主流剧集通常是 1920×1080，
  /// 这里按 1600×900 保守估值参与仲裁（不会压过真正的 1920 宽豆瓣剧照）。
  Future<_Artwork?> _tvmazeStill(
    String imdbId, {
    String title = '',
    String year = '',
  }) async {
    try {
      var showId = 0;
      final lookup = await http.getText(
        'https://api.tvmaze.com/lookup/shows?imdb=$imdbId',
        headers: const {'Accept': 'application/json'},
        timeout: const Duration(seconds: 5),
      );
      if (lookup.statusCode == 200) {
        final show = jsonDecode(lookup.body);
        showId = (show is Map ? show['id'] as num? : null)?.toInt() ?? 0;
      }
      if (showId <= 0 && title.isNotEmpty) {
        final search = await http.getText(
          'https://api.tvmaze.com/search/shows'
          '?q=${Uri.encodeQueryComponent(title)}',
          headers: const {'Accept': 'application/json'},
          timeout: const Duration(seconds: 6),
        );
        if (search.statusCode != 200) return null;
        final rows = jsonDecode(search.body);
        if (rows is! List) return null;
        var fallbackId = 0;
        for (final row in rows) {
          if (row is! Map) continue;
          final show = row['show'];
          if (show is! Map) continue;
          final id = (show['id'] as num?)?.toInt() ?? 0;
          if (id <= 0) continue;
          if (fallbackId == 0) fallbackId = id;
          final premiered = (show['premiered'] ?? '').toString();
          if (year.isNotEmpty && premiered.startsWith(year)) {
            showId = id;
            break;
          }
        }
        if (showId <= 0) showId = fallbackId;
      }
      if (showId <= 0) return null;
      final res = await http.getText(
        'https://api.tvmaze.com/shows/$showId/episodes',
        headers: const {'Accept': 'application/json'},
        timeout: const Duration(seconds: 6),
      );
      if (res.statusCode != 200) return null;
      final episodes = jsonDecode(res.body);
      if (episodes is! List) return null;
      for (final episode in episodes) {
        if (episode is! Map) continue;
        final image = episode['image'];
        if (image is! Map) continue;
        final url = (image['original'] ?? image['medium'] ?? '')
            .toString()
            .trim();
        if (url.isEmpty) continue;
        return _Artwork(
          relayImageUrl(url, referer: 'https://www.tvmaze.com/'),
          width: 1600,
          height: 900,
          source: 'tvmaze',
          isStill: true,
        );
      }
    } catch (_) {
      // TVmaze 只是补充来源，失败不影响 IMDb 主链路。
    }
    return null;
  }
}
