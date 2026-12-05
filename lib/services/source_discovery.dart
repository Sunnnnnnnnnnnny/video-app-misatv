import 'dart:async';
import 'dart:convert';

/// Fork 自动发现新源。
///
/// 两个发现渠道（都不自动添加，只出候选清单，用户逐条确认）：
/// 1. laoma528/awesome-zhuiju-free 的 `resources/resources.json`
///    （17,494 星，130 个资源，每天检测可用性，无需鉴权）：
///    解析其中像 TVBox 配置 / 直播源的条目。
/// 2. GitHub 代码搜索（api.github.com/search/code）：需要 token，
///    且有严格的频率限制，只作补充渠道。
///
/// 候选源的校验只做到「地址能拉到、内容是含非空 sites 的 TVBox JSON」；
/// 真正能不能播，仍以 App 内订阅体检（SourceHealth）为准。
/// 本文件不 import AppState，不触碰任何订阅落盘逻辑。

/// 一条发现到的候选源。
class DiscoveredSource {
  const DiscoveredSource({
    required this.id,
    required this.name,
    required this.url,
    required this.origin,
    this.note = '',
  });

  final String id;
  final String name;
  final String url;

  /// 'zhuiju' / 'github-search'。
  final String origin;
  final String note;
}

/// awesome-zhuiju-free 资源清单的 raw 地址。
const kZhuijuResourcesUrl =
    'https://raw.githubusercontent.com/laoma528/awesome-zhuiju-free/main/resources/resources.json';

/// GitHub 代码搜索 TVBox 配置的查询串（需要 token，见 [githubCodeSearchUrl]）。
const kGithubTvboxSearchQuery =
    'tvbox extension:json "sites" in:file';

/// 拼出 GitHub 代码搜索 API 地址。
///
/// 注意：代码搜索接口必须带 token 才能用，且频率限制很严
/// （每分钟 10 次）；无 token 时直接返回 null，调用方改走追剧清单渠道。
Uri? githubCodeSearchUrl({required String? token}) {
  if (token == null || token.isEmpty) return null;
  return Uri.parse(
    'https://api.github.com/search/code?q=${Uri.encodeQueryComponent(kGithubTvboxSearchQuery)}&per_page=20',
  );
}

/// 校验一段文本是不是可用的 TVBox 配置：JSON 对象 + 非空 sites 数组。
bool isValidTvboxConfig(String text) {
  try {
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic>) return false;
    final sites = data['sites'];
    return sites is List && sites.isNotEmpty;
  } catch (_) {
    return false;
  }
}

/// 从 awesome-zhuiju-free 的 resources.json 里筛出像 TVBox 配置 / 直播源的条目。
///
/// resources.json 的 category 字段没有公开的固定枚举，这里用启发式判断：
/// url 以 .json / .txt 结尾，或名字 / 标签里提到 TVBox / 影视仓 / 直播。
/// 只做结构筛选，不发任何网络请求；返回的条目仍需逐条拉取校验。
List<DiscoveredSource> parseZhuijuResources(String jsonText) {
  final data = jsonDecode(jsonText);
  if (data is! Map<String, dynamic>) return const [];
  final resources = data['resources'] as List? ?? const [];
  final out = <DiscoveredSource>[];
  for (final item in resources) {
    if (item is! Map) continue;
    final map = Map<String, dynamic>.from(item);
    final id = (map['id'] ?? '').toString();
    final name = (map['name'] ?? '').toString();
    final url = (map['url'] ?? '').toString().trim();
    if (id.isEmpty || name.isEmpty || !url.startsWith('http')) continue;
    final tags = (map['tags'] as List? ?? const [])
        .map((e) => e.toString())
        .join(' ');
    final haystack = '$name $tags $url'.toLowerCase();
    final looksTvbox =
        url.endsWith('.json') ||
        url.endsWith('.txt') ||
        haystack.contains('tvbox') ||
        haystack.contains('影视仓') ||
        haystack.contains('直播源');
    if (!looksTvbox) continue;
    out.add(
      DiscoveredSource(
        id: 'zhuiju-$id',
        name: name,
        url: url,
        origin: 'zhuiju',
        note: (map['summary_short'] ?? map['summary'] ?? '').toString(),
      ),
    );
  }
  return out;
}

typedef DiscoveryFetcher = Future<String> Function(Uri url);

/// 自动发现服务：拉取候选清单并逐条校验。
///
/// [fetchText] 由调用方注入（App 内用 AppHttp；单测用假实现），
/// 本类自己不建 HTTP 客户端。校验上限 20 条，避免一次发现打爆网络。
class SourceDiscoveryService {
  SourceDiscoveryService(this.fetchText);

  final DiscoveryFetcher fetchText;

  static const maxCandidates = 20;

  /// 从追剧清单发现候选源：解析 → 逐条拉取 → 只保留通过 TVBox 校验的。
  ///
  /// 拉取失败的条目直接跳过（不抛错），调用方拿到的是已校验的子集。
  Future<List<DiscoveredSource>> discoverFromZhuiju() async {
    final text = await fetchText(Uri.parse(kZhuijuResourcesUrl));
    final candidates = parseZhuijuResources(text).take(maxCandidates);
    final valid = <DiscoveredSource>[];
    for (final candidate in candidates) {
      try {
        final config = await fetchText(Uri.parse(candidate.url));
        if (isValidTvboxConfig(config)) valid.add(candidate);
      } catch (_) {
        // 单条拉取失败只跳过这一条，不影响其余候选。
      }
    }
    return valid;
  }

  /// 从 GitHub 代码搜索发现候选源（需要 token）。
  ///
  /// 返回原始搜索结果里的仓库文件地址；调用方仍需逐条拉取并用
  /// [isValidTvboxConfig] 校验后才能展示。无 token 时返回空清单。
  Future<List<DiscoveredSource>> discoverFromGithubSearch({
    required String? token,
  }) async {
    final url = githubCodeSearchUrl(token: token);
    if (url == null) return const [];
    final text = await fetchText(url);
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic>) return const [];
    final items = data['items'] as List? ?? const [];
    final out = <DiscoveredSource>[];
    for (final item in items) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final htmlUrl = (map['html_url'] ?? '').toString();
      final repo = ((map['repository'] as Map?)?['full_name'] ?? '')
          .toString();
      final path = (map['path'] ?? '').toString();
      if (htmlUrl.isEmpty || repo.isEmpty || path.isEmpty) continue;
      out.add(
        DiscoveredSource(
          id: 'github-$repo-$path',
          name: '$repo/$path',
          url: htmlUrl,
          origin: 'github-search',
          note: 'GitHub 代码搜索结果，需拉取校验后才能导入',
        ),
      );
      if (out.length >= maxCandidates) break;
    }
    return out;
  }
}
