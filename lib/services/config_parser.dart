import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

import '../core/net/url_utils.dart';
import '../core/utils/json_utils.dart';
import '../models/site_config.dart';

/// [ConfigParser.parseAsync] 的 isolate 入口：参数与返回值都必须是
/// 可跨 isolate 传递的 plain data（String / bool / Map / List 与
/// [ParsedConfig] 里的纯数据模型），不能带闭包或平台对象。
ParsedConfig _parseConfigIsolateEntry(Map<String, Object?> args) =>
    ConfigParser.parse(
      args['content'] as String,
      baseUrl: args['baseUrl'] as String? ?? '',
      jarReady: args['jarReady'] as bool? ?? false,
    );

class ParsedConfig {
  const ParsedConfig({
    required this.config,
    required this.report,
    this.warnings = const [],
    this.multiUrls = const [],
  });

  final SiteConfig config;
  final ImportReport report;
  final List<String> warnings;
  final List<MultiConfigEntry> multiUrls;
}

class MultiConfigEntry {
  const MultiConfigEntry({required this.name, required this.url});
  final String name;
  final String url;
}

const _defaultSiteTimeout = 15;
const _siteTimeoutMin = 5;
const _siteTimeoutMax = 60;

class ConfigParser {
  static const empty = SiteConfig();

  /// 部分订阅地址直接返回 base64 包着的 JSON；能解出配置就返回明文，
  /// 否则原样返回交给宽容 JSON 解析。
  static String decodeBase64Payload(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty || trimmed.contains('{') || trimmed.contains('[')) {
      return body;
    }
    final compact = trimmed.replaceAll(RegExp(r'\s+'), '');
    if (compact.length < 24 || compact.length % 4 == 1) return body;
    if (!RegExp(r'^[A-Za-z0-9+/_=-]+$').hasMatch(compact)) return body;
    var padded = compact.replaceAll('-', '+').replaceAll('_', '/');
    final mod = padded.length % 4;
    if (mod > 0) padded = padded.padRight(padded.length + (4 - mod), '=');
    try {
      final decoded = utf8
          .decode(base64.decode(padded), allowMalformed: true)
          .trim();
      if (decoded.contains('{') || decoded.contains('[')) return decoded;
    } catch (_) {
      // 解不出来就按原文处理
    }
    return body;
  }

  /// 潇洒系订阅的自包含 wire format：
  /// hex(`$#key#$` + AES-CBC/PKCS7 密文 + 13 字节 IV)，key/IV 右补 ASCII `0` 到 16 字节。
  ///
  /// 只做本地解密，不向第三方发送订阅地址；格式、块长、padding 或输出任一不符
  /// 就返回原文，避免把损坏数据当配置。
  static String decodeCbcPayload(String body) {
    final compact = body.trim().replaceAll(RegExp(r'\s+'), '');
    if (compact.length < 64 || compact.length.isOdd) return body;
    if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(compact)) return body;
    final bytes = _hexBytes(compact);
    if (bytes == null || bytes.length < 42) return body;
    if (bytes[0] != 0x24 || bytes[1] != 0x23) return body; // "$#"
    var sep = -1;
    for (var i = 2; i + 1 < bytes.length; i++) {
      if (bytes[i] == 0x23 && bytes[i + 1] == 0x24) {
        sep = i; // "#$"
        break;
      }
    }
    if (sep < 0) return body;
    final keyBytes = bytes.sublist(2, sep);
    final payload = bytes.sublist(sep + 2);
    if (keyBytes.isEmpty || keyBytes.length > 16) return body;
    for (final b in keyBytes) {
      if (b < 0x21 || b > 0x7e) return body;
    }
    if (payload.length < 16 + 13) return body;
    final cipherBytes = payload.sublist(0, payload.length - 13);
    final ivBytes = payload.sublist(payload.length - 13);
    if (cipherBytes.isEmpty || cipherBytes.length % 16 != 0) return body;

    try {
      final key = Uint8List(16)..fillRange(0, 16, 0x30);
      key.setRange(0, keyBytes.length, keyBytes);
      final iv = Uint8List(16)..fillRange(0, 16, 0x30);
      iv.setRange(0, 13, ivBytes);
      final cbc = CBCBlockCipher(AESEngine())
        ..init(false, ParametersWithIV(KeyParameter(key), iv));
      final out = Uint8List(cipherBytes.length);
      for (var off = 0; off < cipherBytes.length; off += 16) {
        cbc.processBlock(cipherBytes, off, out, off);
      }
      final pad = out.last;
      if (pad < 1 || pad > 16 || pad > out.length) return body;
      for (var i = out.length - pad; i < out.length; i++) {
        if (out[i] != pad) return body;
      }
      final text = utf8
          .decode(out.sublist(0, out.length - pad), allowMalformed: true)
          .trim();
      if (text.startsWith('{') || text.startsWith('[')) return text;
    } catch (_) {
      // 解密失败按原文处理
    }
    return body;
  }

  /// 订阅载体的统一解码入口：先试 CBC（hex + 标记），再试 base64。
  static String decodePayload(String body) {
    final embedded = decodeEmbeddedBase64Payload(body);
    if (!identical(embedded, body)) return embedded;
    final cbc = decodeCbcPayload(body);
    if (!identical(cbc, body)) return cbc;
    return decodeBase64Payload(body);
  }

  /// 部分订阅把配置 JSON 以 base64 **追加在图片末尾**（饭太硬 `/tv` 实测：
  /// JPEG 数据 + 17 KB base64）。整段不是 base64，只能从尾部找可解出 `sites/urls`
  /// 的连续 base64 段。
  static String decodeEmbeddedBase64Payload(String body) {
    if (body.isEmpty) return body;
    final matches = RegExp(r'[A-Za-z0-9+/=]{64,}').allMatches(body).toList();
    for (final m in matches.reversed) {
      var text = m.group(0)!;
      while (text.length % 4 != 0 && text.isNotEmpty) {
        text = text.substring(0, text.length - 1);
      }
      try {
        final decoded = utf8.decode(base64.decode(text), allowMalformed: true);
        if (decoded.contains('{') &&
            (decoded.contains('"sites"') || decoded.contains('"urls"'))) {
          return decoded;
        }
      } catch (_) {
        // 不是这一段的 base64 → 继续试前一段
      }
    }
    return body;
  }

  static Uint8List? _hexBytes(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final hi = _hexVal(hex.codeUnitAt(i * 2));
      final lo = _hexVal(hex.codeUnitAt(i * 2 + 1));
      if (hi < 0 || lo < 0) return null;
      out[i] = (hi << 4) | lo;
    }
    return out;
  }

  static int _hexVal(int code) {
    if (code >= 0x30 && code <= 0x39) return code - 0x30;
    if (code >= 0x61 && code <= 0x66) return code - 0x61 + 10;
    if (code >= 0x41 && code <= 0x46) return code - 0x41 + 10;
    return -1;
  }

  /// 苹果 CMS 采集接口直接返回影片页。只保存站点定义，不能把当天的
  /// 影片列表当订阅快照，否则每次刷新都会产生无意义的历史版本。
  static String decodeUrlSubscription(String raw, String url) {
    final body = decodePayload(raw);
    if (!body.contains('"list"') || !body.trimLeft().startsWith('{')) {
      return body;
    }
    final api = normalizeHostUrl(url);
    final uri = Uri.tryParse(api);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      return body;
    }
    final dynamic root;
    try {
      root = jsonDecode(body);
    } on FormatException {
      return body;
    }
    const configKeys = ['sites', 'lives', 'live', 'urls', 'storeHouse'];
    if (root is! Map ||
        configKeys.any(root.containsKey) ||
        (root.containsKey('code') && root['code'].toString() != '1')) {
      return body;
    }
    final list = root['list'];
    final classes = root['class'];
    if (list is! List) return body;
    final hasClasses =
        classes is List &&
        classes.any(
          (c) => c is Map && c['type_id'] != null && c['type_name'] is String,
        );
    final hasVideos = list.any(
      (v) => v is Map && v['vod_id'] != null && v['vod_name'] is String,
    );
    final isVodApi = RegExp(
      r'/provide/vod/?$',
      caseSensitive: false,
    ).hasMatch(uri.path);
    if (!isVodApi && !hasClasses) return body;
    if (!hasVideos && !(isVodApi && hasClasses && list.isEmpty)) {
      return body;
    }
    return jsonEncode({
      'sites': [
        {
          'key': 'cms_${crypto.sha256.convert(utf8.encode(api))}',
          'name': uri.host,
          'type': 1,
          'api': api,
        },
      ],
    });
  }

  /// 把订阅 JSON 解析挪到后台 isolate：大订阅（几百个源）在主 isolate 同步
  /// 解析会卡住首屏 / 导入进度条。`compute()` 在 Web 上退化为同线程执行，
  /// 行为与 [parse] 一致；解析失败时异常原样抛回调用方。
  static Future<ParsedConfig> parseAsync(
    String content, {
    String baseUrl = '',
    bool jarReady = false,
  }) => compute(_parseConfigIsolateEntry, <String, Object?>{
    'content': content,
    'baseUrl': baseUrl,
    'jarReady': jarReady,
  });

  static ParsedConfig parse(
    String content, {
    String baseUrl = '',
    bool jarReady = false,
  }) {
    final warnings = <String>[];
    final text = fixContentPath(baseUrl, decodePayload(content));
    final multi = parseCollection(text);
    if (multi != null) {
      return ParsedConfig(
        config: SiteConfig(),
        report: ImportReport.empty,
        warnings: warnings,
        multiUrls: multi,
      );
    }
    final jsonText = trimJsonObject(text);
    if (jsonText.isEmpty) {
      return ParsedConfig(
        config: SiteConfig(),
        report: ImportReport.empty,
        warnings: ['配置为空或无可识别 JSON 对象'],
      );
    }
    final dynamic decoded = parseJsonLenient(jsonText);
    if (decoded is! Map) {
      throw const FormatException('配置顶层必须是 JSON 对象');
    }
    final root = Map<String, dynamic>.from(decoded);
    if (root.isEmpty) {
      // 空配置 `{}`：不是非法订阅，只是没有站点——给警告不抛错，
      // 导入流程可以继续（例如空订阅档案），调用方按 warnings 提示用户。
      return ParsedConfig(
        config: SiteConfig(),
        report: ImportReport.empty,
        warnings: ['配置为空（没有 sites）'],
      );
    }
    if (root.containsKey('storeHouse') && !root.containsKey('sites')) {
      warnings.add('检测到 storeHouse 仓库格式，安卓端不支持，已忽略');
    }
    final sitesRaw = root['sites'];
    final hasConfigKeys = root.keys.any(
      (k) => const {'parses', 'spider', 'wallpaper', 'danmaku'}.contains(k),
    );
    if (sitesRaw is! List && !hasConfigKeys) {
      throw const FormatException('返回的 JSON 不是 TVBox 订阅配置（没有 sites）');
    }
    final sites = <SourceBean>[];
    final items = <SiteReportItem>[];
    if (sitesRaw is List) {
      for (var i = 0; i < sitesRaw.length; i++) {
        final result = parseSite(sitesRaw[i], i, jarReady: jarReady);
        if (result.bean != null) sites.add(result.bean!);
        items.add(result.report);
      }
    }
    final parses = <ParseBean>[];
    if (root['parses'] is List) {
      for (final p in root['parses'] as List) {
        if (p is Map) {
          parses.add(ParseBean.fromJson(Map<String, dynamic>.from(p)));
        }
      }
    }
    final hosts = <String, String>{};
    final hostsRaw = root['hosts'];
    if (hostsRaw is List) {
      for (final h in hostsRaw) {
        final s = h.toString();
        final idx = s.indexOf('=');
        if (idx <= 0) continue;
        hosts[s.substring(0, idx)] = s.substring(idx + 1);
      }
    }
    final config = SiteConfig(
      sites: sites,
      parses: parses,
      flags: safeStringList(root, 'flags'),
      spider: safeString(root, 'spider'),
      jarCache: safeString(root, 'jarCache', 'true'),
      danmaku: safeString(root, 'danmaku'),
      wallpaper: safeString(root, 'wallpaper'),
      hosts: hosts,
      rules: root['rules'] is List ? root['rules'] as List : const [],
      doh: safeStringList(root, 'doh'),
      ads: safeStringList(root, 'ads'),
      proxy: root['proxy'] is List ? root['proxy'] as List : const [],
      headers: parseHeaderRules(root['headers']),
    );
    return ParsedConfig(
      config: config,
      report: buildImportReport(items),
      warnings: warnings,
    );
  }

  /// 解析多仓列表。真实世界里的多仓文件不总是规整的 `{urls:[...]}`：
  ///   · 顶层直接是数组 `[{name,url}, ...]`；
  ///   · `urls` 与 `sites: []` 同时出现（多仓作者用空 sites 占位）；
  ///   · 外层包一层 `{data:{urls:[...]}}` / `{config:{urls:[...]}}`；
  ///   · `urls` 是 `{名称: 地址}` 映射。
  /// 只要确实列出了子仓就按多仓处理，交给 [AppState] 决定懒加载。
  static List<MultiConfigEntry>? parseCollection(String text) {
    try {
      final trimmed = text.trim();
      // trimJsonObject 会把顶层数组的 `[` / `]` 剥掉，数组型多仓必须用原文。
      final isArray = trimmed.startsWith('[');
      final json = isArray ? trimmed : trimJsonObject(text);
      if (json.isEmpty) return null;
      dynamic decoded;
      if (isArray) {
        try {
          decoded = jsonDecode(json);
        } catch (_) {
          try {
            decoded = jsonDecode(repairJsonFull(json));
          } catch (_) {
            return null;
          }
        }
      } else {
        decoded = parseJsonLenient(json);
      }
      dynamic raw;
      if (decoded is List) {
        raw = decoded;
      } else if (decoded is Map) {
        final root = Map<String, dynamic>.from(decoded);
        raw = root['urls'];
        if (raw is! List && raw is! Map) {
          for (final wrapperKey in const ['data', 'config']) {
            final wrapper = root[wrapperKey];
            if (wrapper is Map &&
                (wrapper['urls'] is List || wrapper['urls'] is Map)) {
              raw = wrapper['urls'];
              break;
            }
          }
        }
      } else {
        return null;
      }
      final out = <MultiConfigEntry>[];
      void add(dynamic element, {String fallbackName = ''}) {
        var name = fallbackName;
        var url = '';
        if (element is Map) {
          final m = Map<String, dynamic>.from(element);
          name = safeString(m, 'name').isNotEmpty
              ? safeString(m, 'name')
              : fallbackName;
          url = safeString(m, 'url');
          if (url.isEmpty) url = safeString(m, 'api');
        } else if (element is String) {
          url = element;
        }
        url = url.trim();
        if (url.isNotEmpty) {
          out.add(MultiConfigEntry(name: name.trim(), url: url));
        }
      }

      if (raw is List) {
        for (final element in raw) {
          add(element);
        }
      } else if (raw is Map) {
        // {名称: 地址} 或 {名称: {url: 地址}}
        raw.forEach((key, value) {
          add(value, fallbackName: key.toString());
        });
      } else {
        return null;
      }
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }

  static SiteParseResult parseSite(
    dynamic obj,
    int index, {
    bool jarReady = false,
  }) {
    final o = obj is Map ? Map<String, dynamic>.from(obj) : <String, dynamic>{};
    final hasKey = o['key'] != null && o['key'].toString().trim().isNotEmpty;
    final hasType = o['type'] != null;
    final hasApi = o['api'] != null && o['api'].toString().trim().isNotEmpty;
    final key = hasKey ? o['key'].toString().trim() : '';
    final api = hasApi ? o['api'].toString().trim() : '';
    final type = hasType ? safeInt(o, 'type', 0) : 0;

    // 分组标题（`{"key":"1","name":"--- 1 ---"}`）：没有 type/api，
    // TVBox 用它分隔源列表，这里没有对应 UI，按要求忽略而不是报成坏源。
    if (hasKey && !hasType && !hasApi) {
      final name = safeString(o, 'name', key);
      if (RegExp(r'^\s*-{2,}').hasMatch(name) &&
          !o.containsKey('ext') &&
          !o.containsKey('jar')) {
        return SiteParseResult(
          bean: null,
          report: SiteReportItem(
            index: index,
            key: key,
            name: name,
            type: type,
            api: api,
            status: 'SKIP',
            reason: 'SEPARATOR',
            message: '分组标题，已忽略',
          ),
        );
      }
    }

    if (!hasKey || !hasType || !hasApi) {
      final reason = !hasKey
          ? 'MISSING_KEY'
          : (!hasType ? 'MISSING_TYPE' : 'MISSING_API');
      return SiteParseResult(
        bean: null,
        report: SiteReportItem(
          index: index,
          key: key,
          name: key,
          type: type,
          api: api,
          status: 'SKIP',
          reason: reason,
          message: '跳过：缺少必填字段 ($reason)',
        ),
      );
    }

    // 直播站（v3.0.7，用户 2026-12-07 10:39「直播站直接就过滤」）：
    // 只认明确是直播的，直接跳过，不进站点列表、不进搜索、不参与审计。
    // 先于通用的非点播过滤判，让导入报告里以 LIVE 而不是 NON_VOD 计。
    if (isLiveSite(api: api, name: safeString(o, 'name', key))) {
      return SiteParseResult(
        bean: null,
        report: SiteReportItem(
          index: index,
          key: key,
          name: safeString(o, 'name', key),
          type: type,
          api: api,
          status: 'SKIP',
          reason: 'LIVE',
          message: '跳过：直播站',
        ),
      );
    }

    // 非点播站过滤（v3.0.0）：只保留剧集/电影/综艺点播；直播/音乐/网盘/
    // 推送/应用市场等非点播站直接跳过，不进站点列表、不进搜索。
    // 只按 api 与名称判定，绝不因 searchable==1 而误删点播站；
    // 通用蜘蛛（drpy/js/py/CMS/App 点播）一律保留。
    if (isNonVodSite(api: api, name: safeString(o, 'name', key))) {
      return SiteParseResult(
        bean: null,
        report: SiteReportItem(
          index: index,
          key: key,
          name: safeString(o, 'name', key),
          type: type,
          api: api,
          status: 'SKIP',
          reason: 'NON_VOD',
          message: '跳过：非点播站（直播/音乐/网盘/推送/应用市场）',
        ),
      );
    }

    if (type == 2) {
      return SiteParseResult(
        bean: null,
        report: SiteReportItem(
          index: index,
          key: key,
          name: safeString(o, 'name', key),
          type: type,
          api: api,
          status: 'SKIP',
          reason: 'UNKNOWN_TYPE',
          message: '跳过：type=2 无分发分支',
        ),
      );
    }

    final pyPrefix = key.startsWith('py_');
    final timeout = clampSiteTimeout(safeInt(o, 'timeout', 0));
    final bean = SourceBean(
      key: key,
      name: safeString(o, 'name', key),
      type: type,
      api: api,
      searchable: safeInt(o, 'searchable', 1),
      quickSearch: safeInt(o, 'quickSearch', 1),
      changeable: safeInt(o, 'changeable', 1),
      filterable: pyPrefix ? 1 : safeInt(o, 'filterable', 1),
      playUrl: safeString(o, 'playUrl'),
      ext: safeString(o, 'ext'),
      jar: safeString(o, 'jar'),
      playerType: safeInt(o, 'playerType', -1),
      categories: o['categories'] is List
          ? safeStringList(o, 'categories')
          : null,
      timeout: timeout,
      click: safeString(o, 'click'),
      style: safeString(o, 'style'),
      homePage: safeString(o, 'homePage'),
    );

    String status = 'OK';
    String? reason;
    String message = '已导入';
    if (type == -1) {
      status = 'DEGRADE';
      reason = 'UNSUPPORTED_PUSH';
      message = '降级：推送源暂不支持';
    } else if (type == 3 && bean.isJsSpider) {
      status = 'OK';
      message = '已导入（JS 蜘蛛）';
    } else if (type == 3 && bean.isPySpider) {
      status = 'OK';
      message = '已导入（PY 蜘蛛，首次使用自动准备运行时）';
    } else if (type == 3) {
      if (jarReady) {
        status = 'OK';
        message = '已导入（JAR / DEX 蜘蛛）';
      } else {
        status = 'DEGRADE';
        reason = 'UNSUPPORTED_JAR';
        message = '降级：JVM 运行时不可用，请重新安装应用后重试';
      }
    } else if (type == 5) {
      status = 'OK';
      message = '已导入（Kazumi 规则源）';
    } else if (type != 0 && type != 1 && type != 4) {
      status = 'SKIP';
      reason = 'UNKNOWN_TYPE';
      message = '跳过：未知源类型 $type';
    }

    return SiteParseResult(
      bean: bean,
      report: SiteReportItem(
        index: index,
        key: key,
        name: bean.name,
        type: type,
        api: api,
        status: status,
        reason: reason,
        message: message,
      ),
    );
  }

  /// 非点播站判定：api 命中已知非点播蜘蛛，或名称含直播/音乐/网盘等关键词。
  ///
  /// 保守策略：只认明确的非点播 api 片段与名称关键词；drpy/js/py 通用蜘蛛、
  /// CMS 采集、App 点播蜘蛛、磁力站一律保留。名称关键词不含「电视」
  /// （「电视┃点播」是点播站）、不含「短剧/短视频」（短剧是剧集）。
  static bool isNonVodSite({required String api, required String name}) {
    final a = api.toLowerCase();
    // py_xxx：只认明确的直播/央视/体育（py_文才影视等点播站保留）。
    if (a.startsWith('py_')) {
      final stem = a.substring(3);
      if (stem.startsWith('cctv') || stem == 'qie') return true;
    }
    // api 片段命中（覆盖 csp_Xxx 与 csp_XxxGuard 变体、js 路径）。
    const apiNeedles = [
      'alllive',
      'justlive',
      'livelm',
      'kslive',
      'live',
      'douyu',
      'music',
      'kugou',
      'buguyy',
      'chuxin',
      'aitingmusic',
      'yueting',
      'tingbook',
      'tingyou',
      'duopan',
      'pansearch',
      'mipanso',
      'pansou',
      'pansso',
      'upyun',
      'dovx',
      'zhaozy',
      'kkss',
      'uuss',
      'soai',
      'fishps',
      'seedhub',
      'ypanso',
      'bpan',
      'alist',
      'webdav',
      'mydrive',
      'fishdrive',
      'panwebshare',
      'panconfig',
      'mypan',
      'local',
      'push',
      'market',
      'fishconfig',
      'firstaid',
      'wallpaper',
      'kanqiu',
      'sir88',
      'qiutongty',
      'guazity',
      'c919ty',
      'cctv',
      'sport',
    ];
    // 本地托管脚本（local_js/local_py 目录，见 LocalImportService）是用户
    // 明确选文件导入的点播蜘蛛，api 路径里的 local 不是 csp_Local 类
    // 非点播蜘蛛，不能被 'local' 片段误杀；站名关键词仍照常判（名含
    // 「直播」的本地脚本照样过滤）。
    final managedScript =
        a.startsWith('file://') &&
        (a.contains('/local_js/') || a.contains('/local_py/'));
    if (!managedScript) {
      for (final needle in apiNeedles) {
        if (a.contains(needle)) return true;
      }
    }
    // 名称关键词。
    const nameKeywords = [
      '直播',
      '音乐',
      '网盘',
      '云盘',
      '推送',
      '商店',
      '电台',
      '有声',
      '听书',
      '小说',
      '壁纸',
      '教学',
      '体育',
      '看球',
    ];
    for (final keyword in nameKeywords) {
      if (name.contains(keyword)) return true;
    }
    return false;
  }

  /// 直播站判定（v3.0.7，用户 2026-12-07 10:39「直播站直接就过滤」）。
  ///
  /// 只认明确是直播的，三条满足其一即是直播站：
  ///   1. 站名含「直播」；
  ///   2. 站名含独立的 LIVE（不分大小写；「alive」这种粘着的不算，
  ///      「LiveTV」这种粘着的也不算——源列表里直播站的 LIVE 都是
  ///      单独写的，如「一直播┃LIVE」「Live TV」）；
  ///   3. api 是 Alllive 直播蜘蛛（csp_Alllive，含变体）。
  ///
  /// 通用蜘蛛（drpy/js/csp_XPath/csp_Yj1211 等）只凭 api 认不出是
  /// 不是直播，一律看站名；点播站名里不会出现「直播」/独立 LIVE，
  /// 不会误伤。注意它和 [isNonVodSite] 的关系：isNonVodSite 的站名
  /// 关键词里已有「直播」、api 片段里已有 all/live，所以本规则是其中
  /// 「直播」这一项的明确化 + LIVE 独立词的补口——先判它只是为了让
  /// 导入报告里以 LIVE 计，行为上不重复造轮子。
  static bool isLiveSite({required String api, required String name}) {
    if (name.contains('直播')) return true;
    if (_liveToken.hasMatch(name)) return true;
    if (api.trim().toLowerCase().contains('alllive')) return true;
    return false;
  }

  /// 独立的 LIVE（前后不是字母，或在串头/串尾）。
  static final _liveToken = RegExp(
    r'(?:^|[^a-zA-Z])live(?:[^a-zA-Z]|$)',
    caseSensitive: false,
  );

  /// 根部 `headers`：兼容 `[{host, header}]` 与单个 `{host, header}` 两种写法。
  static List<HeaderRule> parseHeaderRules(dynamic raw) {
    final out = <HeaderRule>[];
    void add(dynamic item) {
      if (item is! Map) return;
      final rule = HeaderRule.fromJson(Map<String, dynamic>.from(item));
      if (rule.host.trim().isEmpty || rule.header.isEmpty) return;
      if (out.any((e) => e.host.toLowerCase() == rule.host.toLowerCase())) {
        return;
      }
      out.add(rule);
    }

    if (raw is List) {
      for (final item in raw) {
        add(item);
      }
    } else {
      add(raw);
    }
    return out;
  }

  static ImportReport buildImportReport(List<SiteReportItem> items) {
    var ok = 0;
    var skipped = 0;
    var degraded = 0;
    for (final it in items) {
      if (it.status == 'OK') {
        ok++;
      } else if (it.status == 'SKIP') {
        skipped++;
      } else {
        degraded++;
      }
    }
    return ImportReport(
      total: items.length,
      ok: ok,
      skipped: skipped,
      degraded: degraded,
      items: items,
    );
  }

  static int clampSiteTimeout(int v) {
    if (v <= 0) return _defaultSiteTimeout;
    if (v < _siteTimeoutMin) return _siteTimeoutMin;
    if (v > _siteTimeoutMax) return _siteTimeoutMax;
    return v;
  }

  /// 把订阅里的相对路径按订阅地址解析成绝对地址。
  ///
  /// 相对路径不只出现在 JSON 值开头，TVBox 订阅里还有两种写法，漏掉就会让蜘蛛
  /// 拿到一个打不开的相对地址：`ext` 用 `$$$` 串多段文件
  /// （`./lib/token.json$$$./json/a.txt`），以及 `ext` 是单引号包着的 JSON 串
  /// （`{'token': './lib/token.json'}`）。
  /// 所以 `./` / `../` 只在「字符串起头」和「`$$$` 之后」两种位置才当路径。
  static String fixContentPath(String baseUrl, String content) {
    final normalized = normalizeHostUrl(baseUrl);
    if (normalized.isEmpty || content.isEmpty) return content;
    if (!content.contains('./') && !content.contains('../')) return content;
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(normalized)) {
      return content;
    }
    // 以 URI 路径为基准。直接按最后一个斜杠截取会把无路径的域名截掉，
    // 也会把查询参数或片段中的另一个地址误当作目录。
    final base = Uri.tryParse(normalized);
    if (base == null || base.host.isEmpty) return content;
    final dot = base.resolve('./').toString();
    final dotDot = base.resolve('../').toString();
    const sep = r'$$$';

    return content
        .replaceAll('"./', '"$dot')
        .replaceAll('"../', '"$dotDot')
        .replaceAll("'./", "'$dot")
        .replaceAll("'../", "'$dotDot")
        .replaceAll(r'$$$./', '$sep$dot')
        .replaceAll(r'$$$../', '$sep$dotDot');
  }

  static bool looksLikeSubscribeJson(String text) {
    final t = text.trim();
    if (!t.startsWith('{')) return false;
    final head = t.length > 4096 ? t.substring(0, 4096) : t;
    return RegExp(r'"(sites|urls|spider|parses|wallpaper|danmaku)"\s*:')
        .hasMatch(head);
  }

  /// 正文是否像订阅 JSON（对象或数组）。
  ///
  /// 不少国产接口会把配置挂在图床 CDN 上，响应头写成 `image/jpeg` 躲封禁，
  /// 判断类型时要看正文而不是只看 Content-Type。
  static bool looksLikeJsonBody(String body) {
    final head = body.trimLeft().replaceFirst('\uFEFF', '').trimLeft();
    return head.startsWith('{') || head.startsWith('[');
  }

  static SiteConfig merge(List<SiteConfig> configs) {
    final sites = <SourceBean>[];
    final seenKeys = <String, int>{};
    final parses = <ParseBean>[];
    final flags = <String>{};
    final hosts = <String, String>{};
    final rules = <dynamic>[];
    final doh = <String>{};
    final ads = <String>{};
    final proxy = <dynamic>[];
    final headers = <String, HeaderRule>{};
    var spider = '';

    for (final c in configs) {
      for (final site in c.sites) {
        var key = site.key;
        if (seenKeys.containsKey(key)) {
          final n = seenKeys[key]! + 1;
          seenKeys[key] = n;
          key = '${site.key}_$n';
          sites.add(
            SourceBean(
              key: key,
              name: '${site.name} ($n)',
              type: site.type,
              api: site.api,
              searchable: site.searchable,
              quickSearch: site.quickSearch,
              changeable: site.changeable,
              filterable: site.filterable,
              playUrl: site.playUrl,
              ext: site.ext,
              jar: site.jar,
              playerType: site.playerType,
              categories: site.categories,
              timeout: site.timeout,
              click: site.click,
              style: site.style,
              homePage: site.homePage,
            ),
          );
        } else {
          seenKeys[key] = 0;
          sites.add(site);
        }
      }
      for (final p in c.parses) {
        if (!parses.any((e) => e.name == p.name && e.url == p.url)) {
          parses.add(p);
        }
      }
      flags.addAll(c.flags);
      hosts.addAll(c.hosts);
      rules.addAll(c.rules);
      doh.addAll(c.doh);
      ads.addAll(c.ads);
      proxy.addAll(c.proxy);
      for (final rule in c.headers) {
        headers.putIfAbsent(rule.host.toLowerCase(), () => rule);
      }
      if (spider.isEmpty) spider = c.spider;
    }
    return SiteConfig(
      sites: sites,
      parses: parses,
      flags: flags.toList(),
      spider: spider,
      hosts: hosts,
      rules: rules,
      doh: doh.toList(),
      ads: ads.toList(),
      proxy: proxy,
      headers: headers.values.toList(),
    );
  }

  /// 合并导出：与导入时「重名追加 _2」不同，这里按 key 去重（先到先得），
  /// 并把各档案不同的全局 spider 回填到源自己的 `jar`，保证导出后仍可独立运行。
  static SiteConfig mergeForExport(List<SiteConfig> configs) {
    final spider = configs
        .map((c) => c.spider.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final sites = <SourceBean>[];
    final seenKeys = <String>{};
    final parses = <ParseBean>[];
    final flags = <String>{};
    final hosts = <String, String>{};
    final rules = <dynamic>[];
    final doh = <String>{};
    final ads = <String>{};
    final proxy = <dynamic>[];
    final headers = <String, HeaderRule>{};

    for (final c in configs) {
      for (final site in c.sites) {
        if (!seenKeys.add(site.key)) continue;
        final jar = site.jar.trim();
        final fallbackJar =
            jar.isEmpty &&
                c.spider.trim().isNotEmpty &&
                c.spider.trim() != spider
            ? c.spider.trim()
            : '';
        sites.add(
          fallbackJar.isEmpty
              ? site
              : SourceBean(
                  key: site.key,
                  name: site.name,
                  type: site.type,
                  api: site.api,
                  searchable: site.searchable,
                  quickSearch: site.quickSearch,
                  changeable: site.changeable,
                  filterable: site.filterable,
                  playUrl: site.playUrl,
                  ext: site.ext,
                  jar: fallbackJar,
                  playerType: site.playerType,
                  categories: site.categories,
                  timeout: site.timeout,
                  click: site.click,
                  style: site.style,
                  homePage: site.homePage,
                ),
        );
      }
      for (final p in c.parses) {
        if (!parses.any((e) => e.name == p.name && e.url == p.url)) {
          parses.add(p);
        }
      }
      flags.addAll(c.flags);
      hosts.addAll(c.hosts);
      rules.addAll(c.rules);
      doh.addAll(c.doh);
      ads.addAll(c.ads);
      proxy.addAll(c.proxy);
      for (final rule in c.headers) {
        headers.putIfAbsent(rule.host.toLowerCase(), () => rule);
      }
    }

    return SiteConfig(
      sites: sites,
      parses: parses,
      flags: flags.toList(),
      spider: spider,
      hosts: hosts,
      rules: rules,
      doh: doh.toList(),
      ads: ads.toList(),
      proxy: proxy,
      headers: headers.values.toList(),
    );
  }
}

class SiteParseResult {
  const SiteParseResult({required this.bean, required this.report});
  final SourceBean? bean;
  final SiteReportItem report;
}
