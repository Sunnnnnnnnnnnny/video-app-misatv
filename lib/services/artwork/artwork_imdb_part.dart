part of 'artwork_service.dart';

// B3 拆分：imdb provider 实现（extension 同库，行为与拆分前一致）。
extension _ArtworkImdb on ArtworkService {
  // ------------------------------------------------------------------ IMDb

  /// IMDb 公开建议接口找条目 → GraphQL 取剧照（无需账号或 Key）。
  ///
  /// 剧集还会并发查 TVmaze（按 IMDb id 映射）：TVmaze 的分集剧照通常是
  /// 1920×1080 的官方图，比豆瓣竖版海报裁切清晰得多。
  Future<_Artwork?> _imdbBackdrop(String name, String year) async {
    for (final candidate in _ArtworkTmdb.titleCandidates(name)) {
      final match = await _imdbFind(candidate, year);
      if (match == null) continue;
      final id = (match['id'] ?? '').toString();
      if (id.isEmpty) continue;
      final kind = (match['qid'] ?? '').toString();
      final isTv = kind.startsWith('tv');
      final englishTitle = (match['l'] ?? '').toString().trim();
      final itemYear = (match['y'] as num?)?.toInt().toString().trim() ?? year;
      final results = await Future.wait([
        _imdbImages(id),
        if (isTv)
          _tvmazeStill(id, title: englishTitle, year: itemYear)
        else
          Future<_Artwork?>.value(),
      ]);
      _Artwork? best;
      for (final artwork in results) {
        if (artwork == null) continue;
        if (best == null || artwork.score > best.score) best = artwork;
      }
      if (best != null) return best;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _imdbFind(String name, String year) async {
    final queryKey = _ArtworkTmdb.titleMatchKey(name);
    if (queryKey.isEmpty) return null;
    final res = await http.getText(
      'https://v3.sg.media-imdb.com/suggestion/x/'
      '${Uri.encodeComponent(name)}.json',
      headers: {'User-Agent': ArtworkService._desktopUa},
      timeout: const Duration(seconds: 8),
    );
    final decoded = jsonDecode(res.body);
    final list = decoded is Map ? decoded['d'] : null;
    if (list is! List) return null;
    Map? best;
    var bestScore = -1000.0;
    var bestTitleMatched = false;
    Map? firstYear;
    var index = 0;
    for (final item in list) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString();
      final title = (item['l'] ?? '').toString();
      final kind = (item['qid'] ?? '').toString();
      final itemYear = (item['y'] as num?)?.toInt();
      if (id.isEmpty || !id.startsWith('tt')) continue;
      if (kind != 'movie' &&
          kind != 'tvSeries' &&
          kind != 'tvMiniSeries' &&
          kind != 'tvMovie') {
        continue;
      }
      if (year.isNotEmpty && '$itemYear' == year) firstYear ??= item;
      final itemKey = _ArtworkTmdb.titleMatchKey(title);
      var titleScore = 0.0;
      if (itemKey == queryKey) {
        titleScore = 120;
      } else if (itemKey.contains(queryKey) || queryKey.contains(itemKey)) {
        final shorter = itemKey.length < queryKey.length
            ? itemKey.length
            : queryKey.length;
        final longer = itemKey.length < queryKey.length
            ? queryKey.length
            : itemKey.length;
        final ratio = longer == 0 ? 0.0 : shorter / longer;
        titleScore = ratio >= 0.6 ? 50 : 8;
      }
      var score = titleScore;
      if (year.isNotEmpty) {
        if ('$itemYear' == year) {
          score += 40;
        } else if (itemYear != null) {
          score -= 12;
        }
      }
      // 建议接口按相关度排序，越靠前越可能是同一部。
      score += (10 - index.clamp(0, 10)) * 0.6;
      if (score > bestScore) {
        bestScore = score;
        bestTitleMatched = titleScore > 0;
        best = item;
      }
      index++;
    }
    // 中文片名对应的 IMDb 条目名是英文（《漫长的季节》→ The Long Season），
    // 标题永远匹配不上。以前直接信任接口第一条，结果《黑球》《生日快乐》
    // 这类通用词会匹配到完全无关的片子（《黑球》→ La bola negra）。
    // 年份加分会让「只有年份相同」的条目也拿到 40 分，所以判断要看标题本身
    // 有没有匹配上，而不是看总分：标题完全不匹配时只接受「年份一致 + 片名
    // 足够长」的同年条目，其余交给豆瓣 / B 站 / 必应，宁缺毋滥。
    if (RegExp(r'[\u3400-\u9fff]').hasMatch(name) && !bestTitleMatched) {
      if (year.isNotEmpty && firstYear != null && queryKey.length >= 4) {
        return Map<String, dynamic>.from(firstYear);
      }
      return null;
    }
    return best == null ? null : Map<String, dynamic>.from(best);
  }

  Future<_Artwork?> _imdbImages(String imdbId) async {
    final query =
        'query { title(id: "$imdbId") { id images(first: 50) '
        '{ edges { node { url width height } } } } }';
    final res = await http.postJson(
      'https://api.graphql.imdb.com/',
      body: {'query': query},
      headers: {
        'User-Agent': ArtworkService._desktopUa,
        'Origin': 'https://www.imdb.com',
        'Referer': 'https://www.imdb.com/',
      },
      timeout: const Duration(seconds: 10),
    );
    final decoded = jsonDecode(res.body);
    final data = decoded is Map ? decoded['data'] : null;
    final title = data is Map ? data['title'] : null;
    final images = title is Map ? title['images'] : null;
    final edges = images is Map ? images['edges'] : null;
    if (edges is! List) return null;
    _Artwork? best;
    var bestScore = 0.0;
    // IMDb 图库混有竖版海报和低分辨率剧照：只挑横图，按宽度 + 16:9 接近度排序。
    for (final edge in edges) {
      if (edge is! Map) continue;
      final node = edge['node'];
      if (node is! Map) continue;
      final url = (node['url'] ?? '').toString().trim();
      final width = (node['width'] as num?)?.toInt() ?? 0;
      final height = (node['height'] as num?)?.toInt() ?? 0;
      if (url.isEmpty || width < 1200 || height <= 0) continue;
      final ratio = width / height;
      // 2.35:1 超宽图裁进 16:9 会切掉主体，4:3 则上下留黑边，直接排除。
      if (ratio < 1.45 || ratio > 2.0) continue;
      var score = width.toDouble();
      if (ratio >= 1.6 && ratio <= 1.9) {
        score += 500;
      } else if (ratio >= 1.5) {
        score += 200;
      }
      if (score > bestScore) {
        bestScore = score;
        // 超过 1920 的 Amazon 图会被裁成 1920×1080，按实际尺寸计分。
        final cropped =
            width > 1920 && url.contains('media-amazon.com/images/');
        final shownWidth = cropped ? 1920 : width;
        final shownHeight = cropped ? 1080 : height;
        best = _Artwork(
          relayImageUrl(
            _imdbDisplayUrl(url, width),
            referer: 'https://www.imdb.com/',
          ),
          width: shownWidth,
          height: shownHeight,
          source: 'imdb',
          isStill: true,
        );
      }
    }
    return best;
  }

  /// IMDb 图库常见 4000~8000 宽的原图（单张 2~5MB），Hero 只需要 1920。
  ///
  /// Amazon 图床支持在 URL 里裁剪 / 缩放：统一换成 1920×1080 中心裁切版，
  /// 体积从几 MB 降到 ~200KB，加载速度和内存占用都会明显改善。
  static String _imdbDisplayUrl(String url, int width) {
    if (width < 1920) return url;
    if (!url.contains('media-amazon.com/images/')) return url;
    final index = url.lastIndexOf('._V1_');
    if (index < 0) return url;
    final dot = url.lastIndexOf('.');
    final ext = dot > index ? url.substring(dot + 1) : 'jpg';
    return '${url.substring(0, index)}'
        '._V1_QL75_UX1920_CR0,0,1920,1080_.$ext';
  }

  /// 搜索结果标题是否在「讲这部片」：忽略空白 / 标点后要求完整包含片名，
  /// 查询带季号时结果必须出现同一个季号。
  ///
  /// 比「必须《片名》或片名开头」宽松：像「2025 年电影《深度安静》首映」
  /// 这种标题也能命中；但「电影《独一无二》」不会命中「独一无二的浪漫」。
  static bool _titleMatches(String text, String title) {
    final haystack = _ArtworkSo360._relevanceKey(text);
    final needle = _ArtworkSo360._relevanceKey(title);
    if (haystack.isEmpty || needle.isEmpty) return false;
    final season = _ArtworkSo360.so360SeasonNo(title);
    if (season > 0 && _ArtworkSo360.so360SeasonNo(text) != season) return false;
    return haystack.contains(needle);
  }

  /// 标题里带「封面 / 海报 / 横版」的图更像官方主视觉，优先于剧照。
  static bool _looksLikeCover(String title) =>
      RegExp(r'封面|海报|横版|cover|poster', caseSensitive: false).hasMatch(title);

  /// 自媒体解说 / 混剪 / 盘点 / 花絮类标题，封面通常糊着大字，
  /// 或者只是拍摄现场，不适合做背景图。
  static bool _junkCoverTitle(String title) => RegExp(
    r'(解析|解说|拉片|混剪|剪辑|逐帧|盘点|影评|剧评|速看|一口气|图解|吐槽|'
    r'花絮|预告|片段|特辑|采访|发布会|路透|饭拍|生图)',
  ).hasMatch(title);
}
