part of 'artwork_service.dart';

// B3 拆分：artwork 尾部模型类。
/// 片名归一后的季号信息：`key` 判断是否同一部片，`season` 区分第几季。
class _TitleInfo {
  const _TitleInfo({
    required this.key,
    required this.season,
    required this.explicitSeason,
    required this.dub,
  });

  final String key;
  final int season;

  /// 标题里是否明确写了季号；没有写的按第一季处理。
  final bool explicitSeason;

  /// 中配 / 粤配 / 国语版等配音版本。
  final bool dub;
}

class ArtworkProbeResult {
  const ArtworkProbeResult({
    required this.source,
    required this.url,
    required this.error,
  });

  final String source;
  final String url;
  final String error;

  bool get ok => url.isNotEmpty;
}

/// 一张候选横图：URL + 真实尺寸 + 来源，用于多来源之间的质量仲裁。
/// 360 图片搜索的一条结果（供单测直接构造）。
@visibleForTesting
class So360Image {
  const So360Image({
    required this.title,
    required this.url,
    this.width = 0,
    this.height = 0,
  });

  final String title;
  final String url;
  final int width;
  final int height;
}

class _Artwork {
  const _Artwork(
    this.url, {
    this.width = 0,
    this.height = 0,
    this.source = '',
    this.isStill = false,
  });

  final String url;
  final int width;
  final int height;
  final String source;

  /// 剧照 / 分集截图。横版封面优先，只有没有任何封面时才用剧照。
  final bool isStill;

  double get ratio => height > 0 ? width / height : 0;

  /// 尺寸未知（如 TMDB 搜索结果只给 backdrop_path）时按最低分参与兜底。
  bool get hasSize => width > 0 && height > 0 && ratio >= 1.15;

  /// 能直接铺 16:9：竖图、4:3 和 2.35:1 超宽图都会裁出「异形」，不参与仲裁。
  bool get usable => hasSize && ratio >= 1.45 && ratio <= 2.0;

  /// 「够用」：≥1280 宽的标准横图，先上屏再说。
  bool get good => usable && width >= 1280;

  double get score {
    if (!hasSize) return 1;
    var value = width.toDouble();
    final deviation = (ratio - 16 / 9).abs();
    value += (1 - deviation.clamp(0.0, 1.0)) * 300;
    if (ratio >= 1.5 && ratio <= 1.95) {
      value += 500;
    } else if (ratio > 2.2) {
      value -= 400;
    }
    // 官方/无水印横图优先：TMDB 的 backdrop 最干净，其次分集剧照；
    // 豆瓣剧照有字幕和综艺花字的情况更多。
    if (source == 'tmdb') {
      value += 350;
    } else if (source == 'tmdb-still') {
      value += 320;
    } else if (source == 'imdb') {
      value += 120;
    }
    // B 站横图是条目自己的官方物料，中文片名匹配由 B 站完成，准确率高，
    // 且 hdslb CDN 国内直连很快。
    if (source == 'bilibili') {
      value += 900;
    }
    // 国内网络下豆瓣图床（img*.doubanio.com）实测 32~128ms，
    // Amazon / TVmaze 要 600ms~2.5s；1600 宽已经足够铺满 1080p Hero，
    // 同等分辨率优先用豆瓣，避免为了多 300px 白等一两秒。
    if (source.startsWith('douban')) {
      value += width >= 1400 ? 800 : 300;
    }
    return value;
  }
}

class _CachedBackdrop {
  const _CachedBackdrop(this.value, this.at, {required this.found});

  final String value;
  final DateTime at;
  final bool found;
}
