import '../core/utils/text_utils.dart';
import 'subtitle_sidecar.dart';

class FilterOption {
  const FilterOption({this.tab = '', required this.n, required this.v});
  final String tab;
  final String n;
  final String v;
}

class FilterGroup {
  const FilterGroup({
    required this.key,
    required this.name,
    required this.values,
  });
  final String key;
  final String name;
  final List<FilterOption> values;
}

class SortClass {
  const SortClass({
    required this.id,
    required this.name,
    this.flag,
    this.filters = const [],
  });
  final String id;
  final String name;
  final String? flag;
  final List<FilterGroup> filters;
}

class VodItem {
  const VodItem({
    required this.id,
    required this.name,
    this.pic = '',
    this.remarks = '',
    this.year = '',
    this.area = '',
    this.type = '',
    this.sourceKey = '',
    this.tag = '',
    this.action = '',
    this.sourceName = '',
    this.sameFromOtherSources = 0,
  });

  final String id;
  final String name;
  final String pic;
  final String remarks;
  final String year;
  final String area;
  final String type;
  final String sourceKey;
  final String tag;

  /// TVBox 原生配置中心：条目带 `action` 时点击不进详情，而是调
  /// `spider.action(action)`，由蜘蛛返回 `web` 页面（见 [SpiderActionResult]）。
  final String action;
  final String sourceName;
  final int sameFromOtherSources;

  String get cleanPic => splitUrlHeadersClean(pic);
  Map<String, String> get picHeaders => splitUrlHeaders(pic);

  /// `vod_tag=1/folder`：分类文件夹（直播源的「网游 → 英雄联盟」）。
  /// 点击应进入它的分类列表，而不是打开详情页。
  bool get isFolder {
    final value = tag.trim().toLowerCase();
    return value == '1' || value == 'folder';
  }

  /// 带 `action` 的条目是操作项（登录 / 清除 / 打开配置页），不是影片。
  bool get isAction => action.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'pic': pic,
    'remarks': remarks,
    'year': year,
    'area': area,
    'type': type,
    'sourceKey': sourceKey,
    if (tag.isNotEmpty) 'tag': tag,
    if (action.isNotEmpty) 'action': action,
    if (sourceName.isNotEmpty) 'sourceName': sourceName,
    if (sameFromOtherSources > 0) 'sameFromOtherSources': sameFromOtherSources,
  };

  factory VodItem.fromJson(Map<String, dynamic> j) => VodItem(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    pic: (j['pic'] ?? '').toString(),
    remarks: (j['remarks'] ?? '').toString(),
    year: (j['year'] ?? '').toString(),
    area: (j['area'] ?? '').toString(),
    type: (j['type'] ?? '').toString(),
    sourceKey: (j['sourceKey'] ?? '').toString(),
    tag: (j['tag'] ?? '').toString(),
    action: (j['action'] ?? '').toString(),
    sourceName: (j['sourceName'] ?? '').toString(),
    sameFromOtherSources: (j['sameFromOtherSources'] as num?)?.toInt() ?? 0,
  );
}

/// 云盘蜘蛛站首页里混着返回的配置操作项（登入 / 清除 / 排序 / 授权 …），不是影片。
///
/// 点进详情会把配置伪 id 送进进程内原生蜘蛛调 `detailContent`，加固壳
/// payload 能让 JVM 原生崩溃（SIGSEGV，Dart try/catch 拦不住），所以必须
/// 在条目级拦截，根本不调。
///
/// 判定（词表与 `drive_config_sheet.dart` 里 `_isClear` / `_targetProvider`
/// 一致）：名字/id 含操作词（清除/登入/登录/授权/排序/Token/Cookie）且
/// 含网盘名（阿里/夸克/UC/百度/115/哔哩）。两个条件都要满足，普通影片名
/// 几乎不可能同时命中。
bool isDriveConfigItemText(String text) {
  final lower = text.toLowerCase();
  const actions = ['清除', 'clear', '登入', '登录', '授权', '排序', 'token', 'cookie'];
  const drives = [
    '阿里',
    '夸克',
    '夸父',
    'quark',
    '优汐',
    '优视',
    'uc',
    '百度',
    'baidu',
    '115',
    '哔哩',
    'bili',
  ];
  return actions.any(lower.contains) && drives.any(lower.contains);
}

/// 见 [isDriveConfigItemText]：按条目的名字 + id 判定。
bool isDriveConfigItem(VodItem item) =>
    isDriveConfigItemText('${item.name} ${item.id}');

class Episode {
  const Episode({required this.name, required this.url});
  final String name;
  final String url;

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  factory Episode.fromJson(Map<String, dynamic> json) => Episode(
    name: (json['name'] ?? '').toString(),
    url: (json['url'] ?? '').toString(),
  );
}

class VodDetail {
  const VodDetail({
    required this.id,
    this.detailRequestId = '',
    required this.name,
    this.pic = '',
    this.type = '',
    this.year = '',
    this.area = '',
    this.director = '',
    this.actor = '',
    this.des = '',
    this.remarks = '',
    this.flags = const [],
    this.episodes = const {},
    this.folders = const [],
    this.sourceKey = '',
  });

  final String id;

  /// ID supplied to the source when requesting detail.
  final String detailRequestId;
  String get detailLookupId => detailRequestId.isEmpty ? id : detailRequestId;
  final String name;
  final String pic;
  final String type;
  final String year;
  final String area;
  final String director;
  final String actor;
  final String des;
  final String remarks;
  final List<String> flags;
  final Map<String, List<Episode>> episodes;

  /// detailContent 返回的 `vod_tag=folder` 子目录；网盘型加固源常见。
  final List<VodItem> folders;
  final String sourceKey;

  VodDetail copyWith({String? id, String? detailRequestId}) => VodDetail(
    id: id ?? this.id,
    detailRequestId: detailRequestId ?? this.detailRequestId,
    name: name,
    pic: pic,
    type: type,
    year: year,
    area: area,
    director: director,
    actor: actor,
    des: des,
    remarks: remarks,
    flags: flags,
    episodes: episodes,
    folders: folders,
    sourceKey: sourceKey,
  );

  List<Episode> episodeList(String flag) {
    if (episodes.containsKey(flag)) return episodes[flag]!;
    if (episodes.isNotEmpty) return episodes.values.first;
    return const [];
  }

  String get cleanPic => splitUrlHeadersClean(pic);
  Map<String, String> get picHeaders => splitUrlHeaders(pic);

  Map<String, dynamic> toJson() => {
    'id': id,
    if (detailRequestId.isNotEmpty) 'detailRequestId': detailRequestId,
    'name': name,
    'pic': pic,
    'type': type,
    'year': year,
    'area': area,
    'director': director,
    'actor': actor,
    'des': des,
    'remarks': remarks,
    'flags': flags,
    'episodes': {
      for (final entry in episodes.entries)
        entry.key: entry.value.map((e) => e.toJson()).toList(),
    },
    'folders': folders.map((e) => e.toJson()).toList(),
    'sourceKey': sourceKey,
  };

  factory VodDetail.fromJson(Map<String, dynamic> json) {
    final rawEpisodes = json['episodes'];
    final episodes = <String, List<Episode>>{};
    if (rawEpisodes is Map) {
      for (final entry in rawEpisodes.entries) {
        final list = entry.value;
        if (list is! List) continue;
        episodes[entry.key.toString()] = [
          for (final item in list)
            if (item is Map) Episode.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
    }
    return VodDetail(
      id: (json['id'] ?? '').toString(),
      detailRequestId: (json['detailRequestId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      pic: (json['pic'] ?? '').toString(),
      type: (json['type'] ?? '').toString(),
      year: (json['year'] ?? '').toString(),
      area: (json['area'] ?? '').toString(),
      director: (json['director'] ?? '').toString(),
      actor: (json['actor'] ?? '').toString(),
      des: (json['des'] ?? '').toString(),
      remarks: (json['remarks'] ?? '').toString(),
      flags: [
        for (final item
            in (json['flags'] is List ? json['flags'] as List : const []))
          item.toString(),
      ],
      episodes: episodes,
      folders: [
        for (final item
            in (json['folders'] is List ? json['folders'] as List : const []))
          if (item is Map) VodItem.fromJson(Map<String, dynamic>.from(item)),
      ],
      sourceKey: (json['sourceKey'] ?? '').toString(),
    );
  }
}

/// 最终播放地址是否可以直接交给播放器。
///
/// 与 winbox 的最终校验一致：空地址、源内选集参数（`parse_api=…&url=…`）、
/// 普通相对路径、错误占位视频都不能当成可播直链；HTTP(S) 等协议地址和
/// Windows 本地绝对路径（`D:\…` / `file://`）放行。
bool isPlayableMediaUrl(String raw) {
  final url = raw.trim();
  if (url.isEmpty) return false;
  if (url.toLowerCase().contains('error.mp4')) return false;
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(url)) return true;
  if (url.toLowerCase().startsWith('file://')) return true;
  return RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://').hasMatch(url);
}

/// 是否是「视频网站的网页播放页」而不是媒体直链。
///
/// 蜘蛛（尤其 py / 特供源）经常把 `v.qq.com/x/cover/...html` 这类网页当成
/// `parse=0` 的直链返回；直接交给播放器只会得到 `invalid or unsupported media`。
/// 命中后调用方应改走解析器 / 网页嗅探（`parse=1`）。
bool isLikelyVideoPage(String raw) {
  final url = splitUrlHeadersClean(raw).trim();
  if (url.isEmpty) return false;
  final lower = url.toLowerCase();
  if (!RegExp(r'^https?://').hasMatch(lower)) return false;
  // 带媒体扩展名的仍然是直链（含 query 的 CDN 地址）。
  if (RegExp(r'\.(m3u8|mp4|flv|ts|mkv|webm|mov|avi|mp3|m4a|m4v|mpd)($|\?)')
      .hasMatch(lower)) {
    return false;
  }
  const hosts = <String>[
    'v.qq.com',
    'iqiyi.com',
    'qiyi.com',
    'youku.com',
    'mgtv.com',
    'bilibili.com',
    'sohu.com',
    'le.com',
    'pptv.com',
    '1905.com',
    'wasu.cn',
    'ixigua.com',
    'douyin.com',
    'acfun.cn',
    'tudou.com',
    'ruyi.tv',
    'migu.cn',
  ];
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  for (final h in hosts) {
    if (host == h || host.endsWith('.$h')) return true;
  }
  return false;
}

/// 网页嗅探确认的类型。无扩展名时也能避免再次把媒体当 HTML 抓取。
enum WebMediaKind { video, hls, dash }

class PlayResult {
  const PlayResult({
    this.alternatives = const [],
    this.sidecars = const [],
    this.qualityLabel = '',
    required this.url,
    this.parse = 0,
    this.playUrl = '',
    this.flag = '',
    this.headers = const {},
    this.message = '',
    this.externalLink = '',
    this.guest = false,
    this.webMediaKind,
  });

  final String url;
  final int parse;
  final String playUrl;
  final String flag;
  final Map<String, String> headers;
  final String message;
  final String externalLink;

  /// 同次取链的其他清晰度，只在本次播放时使用，不把临时地址存入历史。
  /// （上游 a2a82a2 选择性合并）
  final List<PlayResult> alternatives;

  /// 本次取链的随片外挂字幕（Emby/Jellyfin），带鉴权、仅本次播放使用，
  /// 不序列化进历史/窗口载荷。蜘蛛 subs 接线本批不取，fromJson 不填。
  final List<SubtitleSidecar> sidecars;
  final String qualityLabel;

  /// 直链来自网盘「免登录（游客态）」取链。
  ///
  /// 游客直链**不能带账号 Cookie**（夸克连 Referer 都不能带），所以中继必须
  /// 跳过 provider 的 Cookie 注入与播放期 Cookie 会话，否则 CDN 直接 403。
  final bool guest;

  /// 网页嗅探确认的媒体类型（上游 73f58a9）；无扩展名 HLS 靠它
  /// 让中继按清单改写分片，而不是当普通文件透传/缓存。
  final WebMediaKind? webMediaKind;

  bool get playable => externalLink.isEmpty && isPlayableMediaUrl(url);

  Map<String, dynamic> toJson({bool includeAlternatives = false}) => {
    if (qualityLabel.isNotEmpty) 'qualityLabel': qualityLabel,
    if (includeAlternatives && alternatives.isNotEmpty)
      'alternatives': [for (final item in alternatives) item.toJson()],
    'url': url,
    'parse': parse,
    'playUrl': playUrl,
    'flag': flag,
    'headers': headers,
    'message': message,
    'externalLink': externalLink,
    'guest': guest,
    if (webMediaKind != null) 'webMediaKind': webMediaKind!.name,
  };

  factory PlayResult.fromJson(Map<String, dynamic> json) => PlayResult(
    qualityLabel: (json['qualityLabel'] ?? '').toString(),
    alternatives: [
      if (json['alternatives'] is List)
        for (final item in (json['alternatives'] as List).whereType<Map>())
          PlayResult.fromJson(
            Map<String, dynamic>.from(item)..remove('alternatives'),
          ),
    ],
    url: (json['url'] ?? '').toString(),
    parse: (json['parse'] as num?)?.toInt() ?? 0,
    playUrl: (json['playUrl'] ?? '').toString(),
    flag: (json['flag'] ?? '').toString(),
    headers: {
      for (final entry
          in (json['headers'] is Map ? json['headers'] as Map : const {})
              .entries)
        entry.key.toString(): entry.value.toString(),
    },
    message: (json['message'] ?? '').toString(),
    externalLink: (json['externalLink'] ?? '').toString(),
    guest: json['guest'] == true,
    webMediaKind: WebMediaKind.values
        .where((kind) => kind.name == json['webMediaKind'])
        .firstOrNull,
  );
}

class CmsResult {
  const CmsResult({
    this.classes = const [],
    this.items = const [],
    this.page = 0,
    this.pagecount = 0,
    this.total = 0,
    this.homeFallback = false,
  });

  final List<SortClass> classes;
  final List<VodItem> items;
  final int page;
  final int pagecount;
  final int total;
  final bool homeFallback;
}

class SourceException implements Exception {
  SourceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// CMS 站点明确返回「暂不支持搜索」：不是站点故障，只是该站不支持搜索接口。
///
/// 搜索服务捕获后记入本会话备忘，后续搜索直接跳过该站，不计入熔断。
class SearchUnsupportedException implements Exception {
  SearchUnsupportedException(this.siteKey, {this.siteName = ''});
  final String siteKey;
  final String siteName;
  @override
  String toString() => '站点${siteName.isEmpty ? siteKey : siteName}暂不支持搜索';
}

class SearchPerSource {
  const SearchPerSource({
    required this.key,
    required this.name,
    required this.status,
    this.count = 0,
    this.error = '',
    this.ms = 0,
  });
  final String key;
  final String name;
  final String status; // ok / empty / error
  final int count;
  final String error;
  final int ms;
}

class SearchProgress {
  const SearchProgress({
    required this.items,
    required this.perSource,
    required this.done,
    required this.total,
    this.finished = false,
    this.skipped = 0,
    this.generation = 0,
    this.sourceItems = const {},
    this.allItems,
    this.filterSummary = '',
    this.timedOut = false,
  });

  /// 跨源同名去重后的合并结果，保留每个片名的一条代表资源。
  final List<VodItem> items;
  final List<SearchPerSource> perSource;
  final int done;
  final int total;

  /// 已计入 done 但因冷却等原因未派发的站点。
  final int skipped;

  /// 搜索代际号；0 表示占位快照（不可停止）。停止按钮按代际取消，
  /// 避免误停用户随后新开的一轮。
  final int generation;
  final bool finished;

  /// 是否因为整轮时间预算到期而提前收口（部分源未返回，已返回结果保留）。
  final bool timedOut;

  /// 每个源自己的原始结果（未做跨源去重），供「只看某个源」切换。
  final Map<String, List<VodItem>> sourceItems;

  /// 各源原始结果的汇总（不去重），供搜索页「全部」展示。
  ///
  /// [items] 仍保留跨源同名去重后的合并结果，供需要单条代表资源的逻辑使用。
  final List<VodItem>? allItems;

  /// 搜索页实际应展示的全部结果；旧快照没有 [allItems] 时回退到 [items]。
  List<VodItem> get aggregatedItems => allItems ?? items;

  /// 按内容过滤生成展示用的快照：items / allItems / sourceItems 都过滤，
  /// 各源计数按过滤后的 sourceItems 重算，保证「全部」计数等于各分类
  /// 计数之和（以前 perSource 沿用过滤前的计数，内容过滤开启时两者对不上，
  /// 上游 #46 同款问题）。
  SearchProgress filteredByContent(bool Function(VodItem item) keep) {
    final filteredItems = items.where(keep).toList();
    final filteredAll = aggregatedItems.where(keep).toList();
    final filteredSources = <String, List<VodItem>>{
      for (final entry in sourceItems.entries)
        entry.key: entry.value.where(keep).toList(),
    };
    final filteredPerSource = <SearchPerSource>[
      for (final source in perSource)
        SearchPerSource(
          key: source.key,
          name: source.name,
          status:
              (filteredSources[source.key]?.isEmpty ?? true) &&
                  source.status == 'ok'
              ? 'empty'
              : source.status,
          count: filteredSources[source.key]?.length ?? source.count,
          error: source.error,
          ms: source.ms,
        ),
    ];
    return SearchProgress(
      items: filteredItems,
      allItems: filteredAll,
      perSource: filteredPerSource,
      sourceItems: filteredSources,
      done: done,
      total: total,
      finished: finished,
      skipped: skipped,
      generation: generation,
      timedOut: timedOut,
      filterSummary: filterSummary,
    );
  }

  /// 结构化搜索语法的生效摘要（如 `2024 · 电影`）；空串表示没有过滤条件。
  final String filterSummary;
}
