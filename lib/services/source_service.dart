import 'dart:convert';

import '../core/logging/app_log.dart';
import '../core/logging/log_redact.dart';
import '../core/net/app_http.dart';
import '../models/site_config.dart';
import '../models/spider_action.dart';
import '../models/vod.dart';
import 'cms_source.dart';
import 'jar_spider_service.dart';
import 'js_spider_service.dart';
import 'kazumi/kazumi_source.dart';
import 'play_page_unwrap.dart';
import 'play_result_parser.dart' show directPlay;
import 'py_spider_service.dart';
import 'search_round.dart';
import 'source/source_adapter.dart';
import 'source/source_adapters.dart';

class SourceService {
  SourceService(this.cms, this.js, this.py, this.jar)
    : kazumi = KazumiSource(cms.http) {
    // 顺序即优先级；CMS 是兜底，必须放最后（它的 supports 恒为 true）。
    _adapters = [
      KazumiSourceAdapter(kazumi),
      JsSourceAdapter(js),
      PySourceAdapter(py),
      JarSourceAdapter(jar),
      CmsSourceAdapter(cms),
    ];
  }

  final CmsSource cms;
  final JsSpiderService js;
  final PySpiderService py;
  final JarSpiderService jar;

  /// Kazumi 规则源（type=5）：搜索/选集走规则，播放交给网页嗅探。
  final KazumiSource kazumi;

  late final List<SourceAdapter> _adapters;

  /// 详情短时缓存：同一集短时间内重复进入（返回 / 重新点进来）不再重新请求。
  ///
  /// 只缓存**成功**结果且 TTL 很短（45 秒）：详情里的播放地址可能是带时效的签名直链，
  /// 缓存过久会拿到过期地址，所以宁可短不可长。缓存键含站点 key，换源不串。
  final Map<String, _DetailCacheEntry> _detailCache =
      <String, _DetailCacheEntry>{};
  static const Duration _detailTtl = Duration(seconds: 45);
  static const int _detailCacheMax = 40;

  /// 清空详情缓存（换订阅 / 退出登录等凭据变化时调用，避免拿到旧数据）。
  void clearDetailCache() => _detailCache.clear();

  /// 取详情（带短时缓存）。命中未过期缓存时直接返回，不发请求。
  Future<VodDetail?> _detailCached(
    SourceBean site,
    String id,
    String name,
  ) async {
    final key = '${site.key}|$id';
    final hit = _detailCache[key];
    if (hit != null && DateTime.now().difference(hit.at) < _detailTtl) {
      AppLog.i('source', 'detail 命中缓存 key=${site.key} id=${shorten(id, 60)}');
      return hit.detail;
    }
    final detail = await _adapterFor(site).detail(site, id, name: name);
    // 缓存的 detail 带上本次请求用的 id：续播 / 重进详情时按请求 ID
    // 查缓存才能命中（VodDetail.copyWith 见 d43d138 #65 模型层）。
    final result = detail?.copyWith(detailRequestId: id);
    if (result != null) {
      _detailCache[key] = _DetailCacheEntry(result, DateTime.now());
      if (_detailCache.length > _detailCacheMax) {
        // 先清过期项；还超就淘汰最早写入的一条。
        _detailCache.removeWhere(
          (_, e) => DateTime.now().difference(e.at) >= _detailTtl,
        );
        if (_detailCache.length > _detailCacheMax) {
          _detailCache.remove(_detailCache.keys.first);
        }
      }
    }
    return result;
  }

  SourceAdapter _adapterFor(SourceBean site) =>
      _adapters.firstWhere((adapter) => adapter.supports(site));

  /// 配置级全局 spider jar：JAR 源自身未写 `jar` 时用它。
  void setGlobalJar(String url) => jar.globalJar = url.trim();

  /// 应用退出：结束常驻取流进程（PY / JAR）与猫源 Node 进程等后台子进程。
  Future<void> shutdown() async {
    await js.dispose();
    await py.shutdown();
    await jar.shutdown();
  }

  /// 新一轮聚合搜索开始：让 JAR 蜘蛛作废旧轮次排队中的调用。
  void beginSearchRound(int round) => jar.beginSearchRound(round);

  /// 搜索取消 / 时间预算到期：只作废指定的轮次。
  void cancelSearchRound(int round) => jar.cancelSearchRound(round);

  /// 单源搜索超时：立刻结束该站点的 JAR 搜索调用并释放蜘蛛实例。
  Future<void> cancelSiteSearch(String siteKey) =>
      jar.cancelSiteSearch(siteKey);

  /// 当前正在跑搜索的 JAR serve host 总数（内存水位信号）。
  int get activeSearchCount => jar.activeSearchCount;

  /// 统一记录一次源调用（类型 / 耗时 / 结果 / 失败堆栈），便于复盘。
  Future<T> _logged<T>(
    String op,
    SourceBean site,
    Future<T> Function() body, {
    String note = '',
    String Function(T value)? summarize,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final value = await body();
      AppLog.i(
        'source',
        '$op key=${site.key} type=${site.type} ${note.isEmpty ? '' : '$note '}'
            '${sw.elapsedMilliseconds}ms${summarize == null ? '' : ' ${summarize(value)}'}',
      );
      return value;
    } catch (e, s) {
      // 搜索轮次过期是预期行为，不该在日志里伪装成源站失败。
      if (e is! SearchCancelledException) {
        AppLog.e(
          'source',
          '$op key=${site.key} type=${site.type} ${note.isEmpty ? '' : '$note '}'
              '${sw.elapsedMilliseconds}ms api=${redactUrl(site.api)}',
          e,
          s,
        );
      }
      rethrow;
    }
  }

  Future<CmsResult> home(SourceBean site) => _logged(
    'home',
    site,
    () => _adapterFor(site).home(site),
    summarize: (r) => 'items=${r.items.length} classes=${r.classes.length}',
  );

  Future<CmsResult> category(
    SourceBean site,
    String tid,
    String pg,
    Map<String, String> filters,
  ) => _logged(
    'category',
    site,
    () => _adapterFor(site).category(site, tid, pg, filters),
    note: 'tid=$tid pg=$pg filters=${filters.length}',
    summarize: (r) => 'items=${r.items.length} page=${r.page}/${r.pagecount}',
  );

  Future<VodDetail?> detail(SourceBean site, String id, {String name = ''}) {
    // 纵深防御：云盘配置操作项绝不能进原生蜘蛛——伪 id 会让加固壳 JVM
    // 原生崩溃，Dart try/catch 拦不住。直接返回 null，详情页走现有
    // 「详情为空」错误 UI。正常入口（_openDetail）已在条目级拦截，这里是
    // 搜索结果 / 历史等其他路径进来的兜底。
    if (isDriveConfigItemText('$name $id')) {
      AppLog.i('source', '网盘配置项不进详情 site=${site.key} id=${shorten(id, 80)}');
      return Future<VodDetail?>.value();
    }
    return _logged(
      'detail',
      site,
      () => _detailCached(site, id, name),
      note: 'id=${shorten(id, 80)}',
      summarize: (d) => d == null
          ? 'null'
          : 'flags=${d.flags.length} episodes=${d.flags.map((f) => d.episodes[f]?.length ?? 0).join(',')}',
    );
  }

  Future<List<VodItem>> search(SourceBean site, String keyword) => _logged(
    'search',
    site,
    () => _adapterFor(site).search(site, keyword),
    note: 'wd=${shorten(keyword, 40)}',
    summarize: (items) => 'items=${items.length}',
  );

  /// 蜘蛛的 `action(action)`：TVBox 配置中心 / 扫码登录入口。
  ///
  /// 失败一律按「没有结果」返回（不抛）—— 调用方靠空结果回落到自建面板。
  Future<SpiderActionResult> action(SourceBean site, String action) async {
    try {
      return await _logged(
        'action',
        site,
        () =>
            _adapterFor(site)
                .action(site, action)
                .timeout(Duration(seconds: site.timeout + 15)),
        note: 'action=${shorten(action, 60)}',
        summarize: (r) => 'web=${r.hasWeb} msg=${shorten(r.msg, 60)}',
      );
    } catch (e) {
      AppLog.w('source', 'action 失败 key=${site.key}：$e');
      return const SpiderActionResult();
    }
  }

  /// 直链播放初始化超时后的换路重取：跳过原生免转存，直接让 serve host 出 `/chunk`。
  ///
  /// 只对 JAR 蜘蛛源有意义（只有它们有 serve host）。夸克直链被 libmdk 顺读时
  /// 永远等不到 mkv 的 Cues，而同一份数据经壳内 `/chunk` 是秒开 —— 见
  /// [JarSpiderService.replayViaServe] 的实测记录。
  Future<PlayResult?> replayViaServe({
    required SourceBean site,
    required SiteConfig config,
    required String flag,
    required String rawUrl,
  }) async {
    if (!site.isJarSpider) return null;
    final sw = Stopwatch()..start();
    try {
      final result = await jar.replayViaServe(
        site,
        flag,
        rawUrl,
        vipFlags: config.flags,
      );
      AppLog.i(
        'play',
        '换路重取 site=${site.key} flag=$flag ${sw.elapsedMilliseconds}ms '
            'url=${redactUrl(result?.url ?? '')} msg=${shorten(result?.message ?? '', 120)}',
      );
      return result;
    } catch (e, s) {
      AppLog.e(
        'play',
        '换路重取失败 site=${site.key} flag=$flag ${sw.elapsedMilliseconds}ms',
        e,
        s,
      );
      return null;
    }
  }

  Future<PlayResult> resolvePlay({
    required SourceBean site,
    required SiteConfig config,
    required String flag,
    required String rawUrl,
    bool jarReady = false,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final result = await _resolvePlayInner(
        site: site,
        config: config,
        flag: flag,
        rawUrl: rawUrl,
        jarReady: jarReady,
      );
      AppLog.i(
        'play',
        'resolve site=${site.key} flag=$flag ${sw.elapsedMilliseconds}ms '
            'url=${redactUrl(result.url)} parse=${result.parse} '
            'raw=${shorten(redactUrl(rawUrl), 120)} '
            'msg=${shorten(result.message, 160)}',
      );
      return result;
    } catch (e, s) {
      AppLog.e(
        'play',
        'resolve site=${site.key} flag=$flag ${sw.elapsedMilliseconds}ms '
            'raw=${redactUrl(rawUrl)}',
        e,
        s,
      );
      rethrow;
    }
  }

  Future<PlayResult> _resolvePlayInner({
    required SourceBean site,
    required SiteConfig config,
    required String flag,
    required String rawUrl,
    bool jarReady = false,
  }) async {
    if (!(site.supported || (jarReady && site.isJarSpider))) {
      return PlayResult(url: '', message: site.unsupportedReason);
    }
    final raw = rawUrl.trim();
    if (raw.isEmpty) return const PlayResult(url: '', message: '播放地址为空');

    final adapter = _adapterFor(site);

    // Kazumi 规则：剧集地址是播放页 → parse=1，由上游网页嗅探出媒体直链；
    // 选集接口直接给 m3u8/mp4 时按直链播放。
    if (adapter.family == SourceFamily.kazumi) {
      return await adapter.play(site, flag, raw, vipFlags: config.flags) ??
          const PlayResult(url: '', message: 'Kazumi 规则未返回播放地址');
    }

    String? spiderError;
    if (adapter.family != SourceFamily.cms) {
      try {
        final spiderPlay = await adapter.play(
          site,
          flag,
          raw,
          vipFlags: config.flags,
        );
        if (spiderPlay != null) return spiderPlay;
      } on SourceException catch (e) {
        spiderError = e.message;
      }
    }

    // site.playUrl 模板：含 `{playUrl}` 时用剧集地址替换（对齐 TVBox 的 CMS 播放口径）。
    var target = raw;
    final template = site.playUrl.trim();
    if (site.type != 3 && template.contains('{playUrl}')) {
      target = template.replaceAll('{playUrl}', raw);
    }

    // 磁力/电驴链接直接交给内置 BT 引擎：剧集地址本身就是 magnet 时，
    // 蜘蛛的 playerContent 只会回「不是可播放直链」，上层再误判成线路不可用。
    if (RegExp(r'^magnet:', caseSensitive: false).hasMatch(target) ||
        RegExp(r'^ed2k://', caseSensitive: false).hasMatch(target)) {
      return PlayResult(
        url: '',
        flag: flag,
        message: '磁力/电驴链接由内置 BT 引擎播放',
        externalLink: target,
      );
    }

    if (config.flags.contains(flag)) {
      return PlayResult(
        url: '',
        parse: 1,
        flag: flag,
        message: '该资源需要 VIP 解析（$flag），轻量内核暂未内置解析服务',
      );
    }

    if (RegExp(r'^thunder://', caseSensitive: false).hasMatch(target)) {
      final inner = decodeThunder(target);
      if (inner.isEmpty) {
        return const PlayResult(url: '', message: 'thunder 链接解码失败');
      }
      return resolvePlay(
        site: site,
        config: config,
        flag: flag,
        rawUrl: inner,
        jarReady: jarReady,
      );
    }
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(target)) {
      // 和蜘蛛一致，将 TVBox 的 @Referer / @User-Agent 放进请求头，
      // 不能把它们也拼进传给播放器的路径或签名参数（上游 a8d4692）。
      final play = directPlay(target, flag);
      // 直链先轻量探测：404/403 或返回 HTML 页面的地址直接失败并提示
      // 换线路/换源，不再交给播放器报 invalid media（用户 2026-12-06
      // 遇到的报错）。云播播放页（/play/、/share/ 等）跳过探测，交给
      // 后续 unwrapPlayPage 提取直链；探测超时/网络异常原样放行。
      // 探测对象用拆头后的 play.url/headers，不探带后缀的原始串。
      if (!PlayPageUnwrap.needsUnwrap(play.url)) {
        final probe = await cms.http.probeMedia(
          play.url,
          headers: play.headers,
        );
        if (probe.status == MediaProbeStatus.notFound) {
          return PlayResult(
            url: '',
            flag: flag,
            message: '播放地址已失效（HTTP ${probe.statusCode ?? ''}），请换线路或换源',
          );
        }
        if (probe.status == MediaProbeStatus.htmlPage) {
          return PlayResult(
            url: '',
            flag: flag,
            message: '播放地址返回的是网页，不是可播媒体，请换线路或换源',
          );
        }
      }
      return play;
    }
    if (RegExp(r'^(rtmp|rtsp|mms)', caseSensitive: false).hasMatch(target)) {
      return PlayResult(url: target, flag: flag);
    }
    if (RegExp(r'^ftp://', caseSensitive: false).hasMatch(target)) {
      return PlayResult(
        url: '',
        flag: flag,
        message: 'FTP 地址需要外部播放器',
        externalLink: target,
      );
    }
    if (spiderError != null && spiderError.isNotEmpty) {
      return PlayResult(url: '', flag: flag, message: spiderError);
    }
    return PlayResult(
      url: '',
      parse: 1,
      flag: flag,
      message: '该地址需要第三方解析，轻量内核暂未内置',
    );
  }

  static String decodeThunder(String raw) {
    final s = raw.trim();
    if (!RegExp(r'^thunder://', caseSensitive: false).hasMatch(s)) return '';
    final b64 = s
        .replaceFirst(RegExp(r'^thunder://', caseSensitive: false), '')
        .trim();
    if (b64.isEmpty) return '';
    try {
      final decoded = utf8.decode(base64.decode(b64), allowMalformed: true);
      final m = RegExp(r'^AA([\s\S]*?)ZZ$').firstMatch(decoded);
      return m?.group(1)?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }
}

/// 详情短时缓存项：内容 + 写入时间（用于 TTL 判断）。
class _DetailCacheEntry {
  const _DetailCacheEntry(this.detail, this.at);

  final VodDetail detail;
  final DateTime at;
}
