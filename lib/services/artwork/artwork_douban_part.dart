part of 'artwork_service.dart';

// B3 拆分：douban provider 实现（extension 同库，行为与拆分前一致）。
extension _ArtworkDouban on ArtworkService {
  // ------------------------------------------------------------------ 豆瓣

  Future<_Artwork?> _doubanBackdrop(String name, String year) async {
    final seen = <String>{};
    for (final candidate in _ArtworkTmdb.titleCandidates(name)) {
      // findSubject 内部：subject_suggest（常被限流）→ HTML 搜索兜底。
      final subject = await _douban.findSubject(candidate, year: year);
      if (subject == null) continue;
      // 同一个条目换个候选片名还会再命中，别重复拉照片。
      if (!seen.add('${subject.mediaType}|${subject.id}')) continue;
      // 剧照横图与预告片封面并发取：剧照 ≥1200 宽、接近 16:9，铺满 Hero 清楚得多；
      // 预告片封面只有 720×405，放大到整屏一眼就发虚，只在剧照不合格时兜底。
      final results = await Future.wait<_Artwork?>([
        _widestDoubanPhoto(subject.mediaType, subject.id),
        _doubanTrailerCover(
          subject.mediaType,
          subject.id,
        ).timeout(const Duration(seconds: 2), onTimeout: () => null),
      ]);
      final photo = results[0];
      final trailer = results[1];
      if (photo != null && photo.url.trim().isNotEmpty) return photo;
      if (trailer != null && trailer.url.trim().isNotEmpty) return trailer;
    }
    return null;
  }

  /// 用搜索引擎补豆瓣条目：豆瓣自己的搜索接口已要求登录（`need_login`），
  /// 但按条目 ID 取剧照的接口仍然免登录。先用必应站内搜索找到
  /// `movie.douban.com/subject/<id>`，再照常取剧照 / 预告片封面。
  Future<_Artwork?> _doubanBackdropViaBing(String name, String year) async {
    final ids = <String>[];
    for (final candidate in _ArtworkTmdb.titleCandidates(name).take(2)) {
      for (final id in await _doubanIdsViaBing(candidate, year)) {
        if (ids.contains(id)) continue;
        ids.add(id);
        if (ids.length >= 2) break;
      }
      if (ids.length >= 2) break;
    }
    if (ids.isEmpty) return null;
    // 站内搜索只给 subject id，不带 movie / tv 类型，也可能搜到同名不同片。
    // 先读条目详情核对片名 / 年份，确认是同一部片后再取剧照。
    final subjects = <(String, String)>[];
    for (final id in ids) {
      for (final type in const ['movie', 'tv']) {
        final subject = await _doubanSubject(type, id);
        if (subject == null) continue;
        if (!_doubanSubjectMatches(subject, name, year)) break;
        subjects.add((type, id));
        break;
      }
      if (subjects.length >= 2) break;
    }
    // 剧照横图优先（≥1200 宽、接近 16:9），720×405 的预告片封面只在剧照
    // 不合格时兜底：后者放大到整屏 Hero 一眼就发虚。
    for (final subject in subjects) {
      final photos = await _doubanPhotoPage(subject.$1, subject.$2, 0);
      if (photos.isEmpty) continue;
      final artwork = _pickDoubanPhotos([photos]);
      if (artwork != null) {
        AppLog.i('artwork', '$name 豆瓣补搜命中 ${subject.$1}/${subject.$2}');
        return artwork;
      }
    }
    for (final subject in subjects) {
      final trailer = await _doubanTrailerCover(
        subject.$1,
        subject.$2,
      ).timeout(const Duration(seconds: 2), onTimeout: () => null);
      if (trailer != null) {
        AppLog.i('artwork', '$name 豆瓣补搜命中 ${subject.$1}/${subject.$2}');
        return trailer;
      }
    }
    return null;
  }

  /// 豆瓣条目详情（免登录）：用来核对搜索结果确实是这部片。
  Future<Map?> _doubanSubject(String type, String id) async {
    try {
      final res = await http.getText(
        'https://m.douban.com/rexxar/api/v2/$type/$id?for_mobile=1',
        headers: {
          'User-Agent': ArtworkService._desktopUa,
          'Accept': 'application/json',
          'Referer': 'https://m.douban.com/$type/subject/$id/',
        },
        timeout: const Duration(seconds: 5),
      );
      final decoded = jsonDecode(res.body);
      return decoded is Map ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// 条目片名（含原名 / 别名）与年份是否都对得上。
  static bool _doubanSubjectMatches(Map subject, String title, String year) {
    final names = <String>[
      (subject['title'] ?? '').toString(),
      (subject['original_title'] ?? '').toString(),
      if (subject['aka'] is List)
        for (final aka in subject['aka'] as List) aka.toString(),
    ];
    final key = _ArtworkTmdb.titleMatchKey(title);
    // 两个字的通用片名只认完全同名：搜「爸爸」时，必应会给出
    // 《爸爸去哪儿》这类前缀相同的条目，取了就是错片。
    final matched = key.length <= 2
        ? names.any(
            (name) =>
                name.trim().isNotEmpty &&
                _ArtworkTmdb.titleMatchKey(name) == key,
          )
        : names.any(
            (name) =>
                name.trim().isNotEmpty &&
                _ArtworkImdb._titleMatches(name, title),
          );
    if (!matched) return false;
    final wanted = year.trim();
    final actual = (subject['year'] ?? '').toString().trim();
    if (wanted.isNotEmpty && actual.isNotEmpty && wanted != actual) {
      return false;
    }
    return true;
  }

  /// 必应站内搜索豆瓣条目 ID：结果标题必须能对上片名，
  /// 避免把「相关影片 / 影评」页面里的 ID 当成这部片。
  Future<List<String>> _doubanIdsViaBing(String title, String year) async {
    final key = _ArtworkTmdb.titleMatchKey(title);
    if (key.length < 2) return const [];
    final query = [
      'site:movie.douban.com/subject',
      title,
      if (year.trim().isNotEmpty) year.trim(),
    ].join(' ');
    final uri = Uri.https('cn.bing.com', '/search', {
      'q': query,
      'count': '20',
      'setlang': 'zh-CN',
    });
    try {
      final res = await http.getText(
        uri.toString(),
        headers: const {
          'User-Agent': ArtworkService._desktopUa,
          'Accept-Language': 'zh-CN,zh;q=0.9',
        },
        timeout: const Duration(seconds: 6),
      );
      final ids = <String>[];
      for (final match in RegExp(
        r'movie\.douban\.com/subject/(\d+)/?[^"]*"[^>]*>(.*?)</a>',
        dotAll: true,
      ).allMatches(res.body)) {
        final id = match.group(1) ?? '';
        if (id.isEmpty || ids.contains(id)) continue;
        final text = _ArtworkSo360._htmlUnescape(
          (match.group(2) ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
        );
        if (!_ArtworkImdb._titleMatches(text, title)) continue;
        ids.add(id);
        if (ids.length >= 2) break;
      }
      if (ids.isNotEmpty) {
        AppLog.i('artwork', '豆瓣补搜 $title → ${ids.join(',')}');
      }
      return ids;
    } catch (e) {
      AppLog.w('artwork', '豆瓣补搜失败（$title）：$e');
      return const [];
    }
  }

  /// 豆瓣剧照里挑一张最宽、分辨率最高、最接近 16:9 的图。
  ///
  /// 先翻第一页；第一页就有 1280 宽以上的标准横图时直接返回，避免每部片
  /// 都固定打 4 个照片请求。电视剧横图少且排得靠后，才继续翻后面几页。
  Future<_Artwork?> _widestDoubanPhoto(String mediaType, String id) async {
    final type = mediaType == 'tv' ? 'tv' : 'movie';
    final firstPage = await _doubanPhotoPage(type, id, 0);
    final first = _pickDoubanPhotos([firstPage]);
    if (first != null && first.width >= 1280 && first.usable) return first;
    if (type != 'tv') return first;
    // 第一页不满 50 张说明已经是全部剧照，再翻只是三次空请求。
    if (firstPage.length < 50) return first;
    final pages = await Future.wait([
      for (final start in const [50, 100, 150])
        _doubanPhotoPage(type, id, start),
    ]);
    return _pickDoubanPhotos([firstPage, ...pages]) ?? first;
  }

  static _Artwork? _pickDoubanPhotos(Iterable<List> pages) {
    _Artwork? best;
    var bestScore = 0.0;
    for (final photos in pages) {
      for (final item in photos) {
        if (item is! Map) continue;
        final image = item['image'];
        if (image is! Map) continue;
        final large = image['large'] is Map ? image['large'] as Map : image;
        var url = (large['url'] ?? '').toString().trim();
        final width = (large['width'] as num?)?.toDouble() ?? 0;
        final height = (large['height'] as num?)?.toDouble() ?? 0;
        if (url.isEmpty || width <= 0 || height <= 0) continue;
        final ratio = width / height;
        // 竖图 / 4:3 / 2.35:1 超宽图裁进 16:9 卡片都会「异形」或糊，
        // 只接受接近 16:9 且足够宽的剧照。
        if (width < 1200 || ratio < 1.45 || ratio > 2.0) continue;
        url = _fullDoubanPhotoUrl(url);
        var score = width;
        if (ratio >= 1.6 && ratio <= 1.9) {
          score += 600;
        } else if (ratio >= 1.5) {
          score += 250;
        }
        if (score > bestScore) {
          bestScore = score;
          best = _Artwork(
            relayImageUrl(url, referer: 'https://m.douban.com/'),
            width: width.round(),
            height: height.round(),
            source: 'douban',
            isStill: true,
          );
        }
      }
    }
    return best;
  }

  /// 豆瓣预告片封面：720×405 的 16:9 官方截图。
  ///
  /// 分辨率不如剧照，但胜在「一定有、且一定对应该条目」——国产剧的剧照
  /// 列表经常 200 张全是竖版海报，这时它就是最快的合格兜底。
  Future<_Artwork?> _doubanTrailerCover(String mediaType, String id) async {
    try {
      final type = mediaType == 'tv' ? 'tv' : 'movie';
      final res = await http.getText(
        'https://m.douban.com/rexxar/api/v2/$type/$id/trailers?for_mobile=1',
        headers: {
          'User-Agent': ArtworkService._desktopUa,
          'Referer': 'https://m.douban.com/$type/subject/$id/',
        },
        timeout: const Duration(seconds: 5),
      );
      final decoded = jsonDecode(res.body);
      final trailers = decoded is Map ? decoded['trailers'] : null;
      if (trailers is! List) return null;
      // 优先「预告片」而不是花絮 / MV：正片物料更接近海报视觉。
      Map? pick;
      for (final item in trailers) {
        if (item is! Map) continue;
        final cover = (item['cover_url'] ?? '').toString().trim();
        if (cover.isEmpty) continue;
        pick ??= item;
        final title = (item['title'] ?? '').toString();
        if (title.contains('预告')) {
          pick = item;
          break;
        }
      }
      final cover = (pick?['cover_url'] ?? '').toString().trim();
      if (cover.isEmpty) return null;
      return _Artwork(
        relayImageUrl(cover, referer: 'https://movie.douban.com/'),
        width: 720,
        height: 405,
        source: 'douban-trailer',
      );
    } catch (_) {
      return null;
    }
  }

  Future<List> _doubanPhotoPage(String type, String id, int start) async {
    try {
      final res = await http.getText(
        'https://m.douban.com/rexxar/api/v2/$type/$id/photos'
        '?start=$start&count=50&for_mobile=1',
        headers: {
          'User-Agent': ArtworkService._desktopUa,
          'Referer': 'https://m.douban.com/$type/subject/$id/',
        },
        timeout: const Duration(seconds: 8),
      );
      final decoded = jsonDecode(res.body);
      final photos = decoded is Map ? decoded['photos'] : null;
      return photos is List ? photos : const [];
    } catch (_) {
      return const [];
    }
  }

  /// 豆瓣照片地址还原成原图：
  /// `…/view/photo/large/public/p2890906384.jpg?…w/600…`（600px 签名缩略图）
  /// → `https://img3.doubanio.com/view/photo/l/public/p2890906384.jpg`。
  static String _fullDoubanPhotoUrl(String raw) {
    final match = RegExp(r'/public/(p\d+)\.jpg').firstMatch(raw);
    if (match == null) return raw;
    return 'https://img3.doubanio.com/view/photo/l/public/'
        '${match.group(1)}.jpg';
  }
}
