import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../drive/uc_native.dart';

/// 本地中继的纯逻辑（B6a 从 local_relay_io.dart 外抽）：无状态、可单测的
/// 字符串/数值处理。LocalRelay 原文件留同名薄转发，调用点与行为零变化；
/// 有状态的转发/缓存/Cookie 会话本体仍在 LocalRelay 里。

/// 该线路是否是会出现「跨度限速」的网盘 CDN。
/// 只对夸克 / UC / 百度夹取：普通 HTTP 直链、WebDAV、B 站 CDN 没有这个
/// 问题，没必要把一次长请求拆成几十段。provider 缺失时按 host 兜底
/// （壳的 `do=pan` 有时不带 `site` 参数）。
bool relayShouldClampRange(String provider, String target) {
  final p = provider.toLowerCase().trim();
  if (p.startsWith('quark') || p.startsWith('uc') || p.startsWith('baidu')) {
    return true;
  }
  final host = Uri.tryParse(target)?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  return host.contains('quark.cn') ||
      host.contains('uc.cn') ||
      host.contains('ucweb.com') ||
      host.contains('baidupcs.com') ||
      host.contains('bcebos.com') ||
      host.contains('baidu.com');
}

/// 单次上游请求的 Range 跨度上限（32MB）。
///
/// 实测（夸克 672MB / 2GB 两个直链，同一 cookie、同一节点）：
///   · `bytes=0-`（开放）→ 0.1 MB/s
///   · 跨度 2GB / 1GB / 512MB → 0.1 MB/s
///   · 跨度 400MB / 350MB → 0.1 / 4.6 MB/s（阈值在 ~360MB 附近）
///   · 跨度 300MB / 256MB → 5.4 / 7.8 MB/s
///   · 跨度 128MB / 64MB / 32MB → 9.8 / 9.6 / 13.0 MB/s
///   · 跨度 16MB / 8MB → 8.5 / **19.2** MB/s
/// 也就是说速度与请求跨度反相关，开放区间是最差的一种。
/// 播放器（尤其 fvp / mpv）开场习惯发 `bytes=0-`，正好踩在这个坑上。
const int relayMaxUpstreamRangeBytes = 32 * 1024 * 1024;

/// **首段**请求的跨度：8MB。
///
/// ★ 为什么首段不用 32MB（2026-11-17 实测）：
///   玩偶「嫁金钗」的夸克原画 5.0~5.7GB 版本全部卡在 25 秒 initialize 超时，
///   而同片 1.2 / 1.89GB 版本正常。规律是「文件越大越卡」。
///
///   原因在 fvp（libmdk/ffmpeg）读 mkv 的顺序：它要先拿文件头，再 seek 到
///   **文件尾**读 Cues/moov，才可能出首帧。中继把 `bytes=0-` 夹成 32MB 后，
///   播放器得先等满 32MB 才能继续 seek；文件越大、CDN 越慢，这一段就越久。
///   上表的 8MB 一档实测 19.2 MB/s（比 32MB 的 13.0 还快），而且需要等的
///   数据量只有 1/4 —— 首帧时间直接缩短。
///
///   续请求（`bytes=<非零>-`）仍然用 32MB：那时播放器已经在连续拉流，
///   跨度大才有吞吐优势。
const int relayFirstUpstreamRangeBytes = 8 * 1024 * 1024;

/// 把播放器的 Range 夹到安全跨度；无法解析时原样透传（不猜）。
///
/// 只处理单区间 `bytes=<start>-<end|*>`：多区间（带逗号）与 `-<suffix>` 形态
/// 直接透传 —— 那些在媒体播放里几乎不出现，改动它们风险大于收益。
///
/// `start == 0`（首段，含 `bytes=0-` 与 `bytes=0-<大数>`）用更小的跨度，
/// 让播放器尽早拿到第一批数据去做尾部 seek；其余用 [relayMaxUpstreamRangeBytes]。
String? relayClampRange(String? range, {int? totalLength}) {
  if (range == null || range.trim().isEmpty) return range;
  final m = RegExp(
    r'^bytes\s*=\s*(\d+)\s*-\s*(\d*)$',
    caseSensitive: false,
  ).firstMatch(range.trim());
  if (m == null) return range;
  final start = int.tryParse(m.group(1)!);
  if (start == null || start < 0) return range;
  final span = start == 0
      ? relayFirstUpstreamRangeBytes
      : relayMaxUpstreamRangeBytes;
  var maxEnd = start + span - 1;
  // 已知道总长时不要把请求伸到文件外：部分 CDN 对越界 Range 直接回 416。
  if (totalLength != null && totalLength > 0 && maxEnd >= totalLength) {
    maxEnd = totalLength - 1;
  }
  if (maxEnd < start) return range;
  final endText = m.group(2)!.trim();
  if (endText.isEmpty) {
    // 开放区间：夹成固定跨度（首段更小）
    return 'bytes=$start-$maxEnd';
  }
  final end = int.tryParse(endText);
  if (end == null || end < start) return range;
  if (end <= maxEnd) return range;
  return 'bytes=$start-$maxEnd';
}

/// 只把音视频 / 图片 / 二进制当作可缓存内容，避免把 HTML 错误页写进缓存。
bool relayCacheableContentType(String type) {
  final value = type.toLowerCase();
  if (value.isEmpty) return true;
  return value.startsWith('video/') ||
      value.startsWith('audio/') ||
      value.startsWith('image/') ||
      value.contains('octet-stream') ||
      value.contains('mp2t') ||
      value.contains('mp4');
}

/// 从 `do=pan` 的参数里拼出可解链的文本（分享链接 / 描述符 / 本人盘 fileId / shareId）。
String relayPanShareText(Map<String, String> q, String provider) {
  for (final key in const ['url', 'u', 'share', 's', 'target', 'link', 'raw']) {
    final value = (q[key] ?? '').trim();
    if (value.isEmpty) continue;
    final compound = looksLikeUcCompound(value);
    if (value.startsWith('baidu@') ||
        value.startsWith('uc@') ||
        value.startsWith('quark@') ||
        compound ||
        RegExp(r'^https?://', caseSensitive: false).hasMatch(value)) {
      final pwd = (q['pwd'] ?? q['code'] ?? '').trim();
      // 复合串带固定段序，追加 `?pwd=` 会让正则失配。
      if (pwd.isNotEmpty && !compound && !value.contains('pwd=')) {
        final sep = value.contains('?') ? '&' : '?';
        return '$value${sep}pwd=$pwd';
      }
      return value;
    }
  }
  // 爪/壳的宿主约定：`do=pan&site=<网盘>&shareId=<surl>&fileId=<fsid>&fileToken=<sekey>`
  final shareId = (q['shareId'] ?? q['share_id'] ?? q['surl'] ?? '').trim();
  if (shareId.isNotEmpty) {
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(shareId)) {
      return shareId;
    }
    final pwd = (q['pwd'] ?? q['code'] ?? '').trim();
    if (provider.startsWith('baidu') || provider.isEmpty) {
      return 'https://pan.baidu.com/s/$shareId${pwd.isEmpty ? '' : '?pwd=$pwd'}';
    }
    final fileId = (q['fileId'] ?? q['file_id'] ?? '').trim();
    final token = (q['fileToken'] ?? q['token'] ?? '').trim();
    // 夸克 / UC 的原生解链只认描述符，不认 `do=pan&site=…` 文本；
    // 直接透传会让它们退化成「未识别分享链接」。
    final quarkLike =
        provider.startsWith('quark') ||
        provider.contains('夸克') ||
        provider.contains('夸父');
    final ucLike = provider.startsWith('uc') || provider.contains('优汐');
    if (quarkLike || ucLike) {
      return relayPanDescriptorText(
        quarkLike ? 'quark' : 'uc',
        shareId: shareId,
        fileId: fileId,
        fileToken: token,
        passcode: pwd,
        name: (q['name'] ?? '').trim(),
      );
    }
    return 'do=pan&site=$provider&shareId=$shareId'
        '&fileId=$fileId&fileToken=$token';
  }
  final fileId = (q['fileId'] ?? q['fsid'] ?? '').trim();
  if (fileId.isNotEmpty) {
    final site = provider.isEmpty ? 'baidu' : provider;
    return 'do=pan&site=$site&fileId=$fileId';
  }
  // 有的壳直接把 `名称[大小]__<fsid>` 描述符放进 name/desc。
  final desc = (q['desc'] ?? q['name'] ?? '').trim();
  if (desc.contains('__')) return desc;
  return '';
}

/// 夸克参数实际是 UC 分享时，拼出 UC 描述符供二次解析。
///
/// 壳的「夸克无限」线路经常直接下发 UC 的 `shareId/fileId/fileToken`；
/// 只有拿到可识别的 UC 文本才重试，避免对真正的夸克失败多做一次网络请求。
String relayUcTextFromPan(Map<String, String> q, String text) {
  if (text.startsWith('uc@') || looksLikeUcCompound(text)) return text;
  final shareId = (q['shareId'] ?? q['share_id'] ?? q['surl'] ?? '').trim();
  if (shareId.isEmpty) return '';
  return relayPanDescriptorText(
    'uc',
    shareId: shareId,
    fileId: (q['fileId'] ?? q['file_id'] ?? q['fsid'] ?? '').trim(),
    fileToken: (q['fileToken'] ?? q['token'] ?? '').trim(),
    passcode: (q['pwd'] ?? q['code'] ?? '').trim(),
    name: (q['name'] ?? '').trim(),
  );
}

/// 把 `do=pan` 的 shareId / fileId / fileToken 拼成网盘描述符。
String relayPanDescriptorText(
  String provider, {
  required String shareId,
  required String fileId,
  required String fileToken,
  required String passcode,
  required String name,
}) {
  final data = <String, String>{
    'shareId': shareId,
    if (fileId.isNotEmpty) 'fileId': fileId,
    if (fileToken.isNotEmpty) 'share_fid_token': fileToken,
    if (passcode.isNotEmpty) 'passcode': passcode,
    if (name.isNotEmpty) 'name': name,
  };
  final encoded = base64Url
      .encode(utf8.encode(jsonEncode(data)))
      .replaceAll('=', '');
  return '$provider@$encoded';
}

/// 把 `winbox-baidu-context` 的结果拼成 `baidu@base64` 描述符。
String relayBaiduContextDescriptor(
  Map<String, dynamic> ctx, {
  required String name,
}) {
  String field(String key) => (ctx[key] ?? '').toString().trim();
  final shareId = field('share_id');
  final uk = field('uk');
  final fsid = field('fs_id');
  final sekey = field('seKey');
  if (!RegExp(r'^\d+$').hasMatch(shareId) ||
      !RegExp(r'^\d+$').hasMatch(uk) ||
      !RegExp(r'^\d+$').hasMatch(fsid) ||
      sekey.isEmpty) {
    return '';
  }
  final data = <String, String>{
    'shareId': shareId,
    'uk': uk,
    'fs_id': fsid,
    'seKey': sekey,
    if (name.isNotEmpty) 'name': name,
  };
  final encoded = base64Url
      .encode(utf8.encode(jsonEncode(data)))
      .replaceAll('=', '');
  return 'baidu@$encoded';
}

/// 大小写不敏感地取请求头值。
String relayHeaderValue(Map<String, String> headers, String name) {
  final lower = name.toLowerCase();
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == lower) return entry.value;
  }
  return '';
}

/// 大小写不敏感地覆盖请求头，避免 `Cookie` / `cookie` 同时存在。
void relaySetHeader(Map<String, String> headers, String name, String value) {
  final lower = name.toLowerCase();
  headers.removeWhere((key, _) => key.toLowerCase() == lower);
  headers[name] = value;
}

String relayFindProxyDirectLoopback(Uri uri) {
  final h = uri.host.toLowerCase();
  if (h == '127.0.0.1' || h == 'localhost' || h == '::1') return 'DIRECT';
  return HttpClient.findProxyFromEnvironment(uri);
}

bool relayIsSameOrigin(Uri a, Uri b) =>
    a.isScheme(b.scheme) && a.host == b.host && a.port == b.port;

/// 跨源重定向时不能继续携带的敏感头（与 Dart 内置策略同口径）。
bool relayIsSensitiveHeaderOnRedirect(String name) {
  switch (name.toLowerCase()) {
    case 'cookie':
    case 'cookie2':
    case 'authorization':
    case 'proxy-authorization':
    case 'www-authenticate':
    case 'proxy-authenticate':
      return true;
  }
  return false;
}

/// 把会话 Cookie 合并进请求 Cookie：同名以会话里的新值覆盖。
String relayMergeCookieJar(Map<String, String>? jar, String cookie) {
  if (jar == null || jar.isEmpty) return cookie;
  final merged = <String, String>{};
  for (final part in cookie.split(';')) {
    final pair = relayCookiePairOf(part);
    if (pair == null) continue;
    merged[relayCookieNameOf(pair)] = pair;
  }
  for (final entry in jar.entries) {
    merged[entry.key] = entry.value;
  }
  return merged.values.join('; ');
}

/// 取 `Set-Cookie` 的第一段 `name=value`（忽略 Path / Domain / HttpOnly 等属性）。
String? relayCookiePairOf(String raw) {
  final first = raw.split(';').first.trim();
  if (first.isEmpty) return null;
  final index = first.indexOf('=');
  if (index <= 0) return null;
  return first;
}

String relayCookieNameOf(String pair) =>
    pair.substring(0, pair.indexOf('=')).trim();

/// DASH 清单的地址改写：只动**绝对 URL**，不动相对片段名。
///
/// MPD 与 m3u8 的结构完全不同（XML 而非逐行文本），但需求一样：清单里的
/// 分片地址必须换回中继，才能继续注入 Referer / UA / Cookie。B 站的
/// `<BaseURL>` 指向 bilivideo CDN，不带 Referer 就 403。
///
/// 只处理三种具体形态，避免误伤 XML 属性：
///   · `<BaseURL>https://…</BaseURL>`（B 站 / 常见 DASH 首选）
///   · `media="https://…"` / `initialization="https://…"`（SegmentTemplate）
///   · `sourceURL="https://…"`（部分封装工具）
/// 相对地址交给播放器按清单基址解析，改写成中继反而会破坏它。
String relayRewriteMpd(
  String text,
  String baseUrl, {
  required String Function(String abs) wrapUrl,
}) {
  String wrap(String raw) {
    final abs = relayResolveRef(baseUrl, raw);
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(abs)) {
      return raw;
    }
    return wrapUrl(abs);
  }

  var out = text.replaceAllMapped(
    RegExp(r'<BaseURL>([^<]+)</BaseURL>'),
    (m) => '<BaseURL>${wrap(m.group(1) ?? '')}</BaseURL>',
  );
  out = out.replaceAllMapped(
    RegExp(r'(media|initialization|sourceURL)="([^"]+)"'),
    (m) => '${m.group(1)}="${wrap(m.group(2) ?? '')}"',
  );
  return out;
}

String relayRewritePlaylist(
  String text,
  String baseUrl, {
  required String Function(String abs) wrapUrl,
}) {
  final out = <String>[];
  final uriAttr = RegExp(r'URI="([^"]*)"');
  for (final raw in text.replaceAll('\r\n', '\n').split('\n')) {
    final line = raw.trimRight();
    if (line.isEmpty) {
      out.add(line);
      continue;
    }
    if (line.startsWith('#')) {
      out.add(
        line.replaceAllMapped(uriAttr, (m) {
          final abs = relayResolveRef(baseUrl, m.group(1) ?? '');
          if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(abs)) {
            return m.group(0)!;
          }
          return 'URI="${wrapUrl(abs)}"';
        }),
      );
      continue;
    }
    final abs = relayResolveRef(baseUrl, line);
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(abs)) {
      out.add(line);
    } else {
      out.add(wrapUrl(abs));
    }
  }
  return out.join('\n');
}

String relayResolveRef(String base, String ref) {
  final value = ref.trim();
  if (value.isEmpty) return value;
  if (RegExp(
    r'^(https?:|data:|skd:|file:)',
    caseSensitive: false,
  ).hasMatch(value)) {
    return value;
  }
  try {
    return Uri.parse(base).resolve(value).toString();
  } catch (_) {
    return value;
  }
}

String relayImgCacheKey(String target, String referer) =>
    sha1.convert(utf8.encode('$target\u0001$referer')).toString();

String relayDecodeRel(String raw) {
  try {
    return Uri.decodeComponent(raw);
  } catch (_) {
    return raw;
  }
}

String relayContentTypeOf(String path) {
  final ext = p.extension(path).toLowerCase();
  return switch (ext) {
    '.m3u8' => 'application/vnd.apple.mpegurl',
    '.ts' => 'video/mp2t',
    '.m4s' => 'video/iso.segment',
    '.mp4' => 'video/mp4',
    '.m4v' => 'video/mp4',
    '.webm' => 'video/webm',
    '.mkv' => 'video/x-matroska',
    '.flv' => 'video/x-flv',
    '.mov' => 'video/quicktime',
    '.mpd' => 'application/dash+xml',
    '.json' => 'application/json',
    '.js' => 'application/javascript',
    '.py' => 'text/plain; charset=utf-8',
    '.html' || '.htm' => 'text/html; charset=utf-8',
    '.css' => 'text/css; charset=utf-8',
    '.png' => 'image/png',
    '.jpg' || '.jpeg' => 'image/jpeg',
    '.gif' => 'image/gif',
    '.webp' => 'image/webp',
    '.xml' => 'application/xml',
    '.txt' || '.log' => 'text/plain; charset=utf-8',
    _ => 'application/octet-stream',
  };
}
