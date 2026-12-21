import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:gbk_codec/gbk_codec.dart';
import 'package:http/http.dart' as http;

import '../errors/app_error.dart';
import '../logging/app_log.dart';
import '../logging/log_redact.dart';
import '../../services/relay/proxy_rules.dart';
import 'doh_client.dart';
import 'url_utils.dart';

/// 播放地址探测结果：只区分「可播 / 已失效 / 是网页 / 未知」四种，
/// 调用方按此决定放行、换线路还是原样交给播放器。
enum MediaProbeStatus {
  /// 200 且内容像媒体（video/audio/m3u8/octet-stream，或无明确反证）。
  ok,

  /// 明确已失效：404 / 403 / 410（403 已先用浏览器 UA 重试过）。
  notFound,

  /// 200 但返回的是 HTML 页面，不是媒体。
  htmlPage,

  /// 网络异常 / 超时 / 其它状态码：无法判断，调用方应原样放行。
  unknown,
}

@visibleForTesting
class MediaProbe {
  const MediaProbe(this.status, {this.statusCode, this.contentType = ''});
  final MediaProbeStatus status;
  final int? statusCode;
  final String contentType;
}

class AppHttpException implements Exception {
  AppHttpException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class HttpResponseText {
  HttpResponseText(
    this.url,
    this.body,
    this.statusCode, [
    this.contentType = '',
  ]);
  final String url;
  final String body;
  final int statusCode;
  final String contentType;
}

/// 从 `Set-Cookie` 头里取 `k=v` 片段（多个 Cookie 可能被逗号拼在一起）。
///
/// 只做同站重试用的会话 Cookie：忽略 `Expires` 等属性，不处理 Domain/Path。
@visibleForTesting
String parseSetCookieHeader(String raw) {
  final out = <String>[];
  for (final line in raw.split(RegExp(r',\s*(?=[A-Za-z0-9_\-]+=)'))) {
    final seg = line.split(';').first.trim();
    if (seg.isEmpty || !seg.contains('=')) continue;
    if (seg.toLowerCase().startsWith('expires=')) continue;
    out.add(seg);
  }
  return out.join('; ');
}

class AppHttp {
  AppHttp({http.Client? client}) : _client = client ?? http.Client();

  /// 请求观察者（蜘蛛调试用）：设置后每次发出请求前回调一次。
  ///
  /// 只覆盖走 [AppHttp] 的请求；JS 蜘蛛的 curl 子进程、jar 蜘蛛的 OkHttp
  /// 不经过这里，调试面板不会列出它们 —— 这是刻意的限制，不要假装能看全。
  static void Function(String method, String url)? observer;

  final http.Client _client;
  http.Client? _dohClient;

  /// host → `a=b; c=d`，只用于订阅重试，不持久化。
  final Map<String, String> _cookies = {};

  static const _defaultHeaders = <String, String>{
    'User-Agent': 'okhttp/4.12.0',
    'Accept': '*/*',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
  };

  /// 浏览器 UA：部分资源站对 okhttp UA 直接回 403，浏览器 UA 正常
  /// （深查：极速资源）。只在 403 重试时用，不作默认 UA。
  static const browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    final normalized = normalizeHostUrl(url);
    final mirrors = githubMirrorUrls(normalized);
    // GitHub 直连被墙时通常会卡满超时，先给一个短截止，尽快切到 jsDelivr。
    final firstTimeout =
        mirrors.isEmpty || timeout <= const Duration(seconds: 8)
        ? timeout
        : const Duration(seconds: 8);
    try {
      return await _getTextOnce(
        normalized,
        headers: headers,
        timeout: firstTimeout,
        useDoh: useDoh,
      );
    } catch (e) {
      if (mirrors.isEmpty) rethrow;
      for (final mirror in mirrors) {
        try {
          final res = await _getTextOnce(
            mirror,
            headers: headers,
            timeout: timeout,
            useDoh: useDoh,
          );
          AppLog.i('http', 'GitHub 镜像回退 ${redactUrl(mirror)}');
          return res;
        } catch (_) {
          // 换下一个镜像
        }
      }
      rethrow;
    }
  }

  /// 订阅代理规则：命中的地址改走本机中继的通用代理口（TVBox `rules[].hosts`）。
  ///
  /// 只覆盖走 AppHttp 的请求（CMS / 蜘蛛的 Dart 侧 / 封面 / 字幕接口等）；
  /// JVM 里的 jar 蜘蛛自带 OkHttp，走的是应用设置里的系统代理。
  String _proxyRouted(String url, {Map<String, String>? headers}) {
    final rules = ProxyRules.current;
    if (rules.isEmpty || !rules.matches(url)) return url;
    return rules.rewrite(url, headers: headers);
  }

  Future<HttpResponseText> _getTextOnce(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async {
    final normalized = _proxyRouted(normalizeHostUrl(url), headers: headers);
    final uri = Uri.tryParse(normalized);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw AppHttpException('无效的地址：$url');
    }
    final client = useDoh ? (_dohClient ??= createDohClient()) : _client;
    observer?.call('GET', normalized);
    try {
      final res = await client
          .get(
            uri,
            headers: {..._defaultHeaders, ...?headers, ...authHeadersOf(uri)},
          )
          .timeout(timeout);
      // 403/503 也可能带 Set-Cookie（反爬先种 Cookie），要赶在抛错前收下。
      final setCookie = res.headers['set-cookie'];
      if (setCookie != null) _captureCookies(uri, setCookie);
      if (res.statusCode >= 400) {
        AppLog.w('http', 'GET ${redactUrl(normalized)} HTTP ${res.statusCode}');
        throw AppHttpException(
          _describeStatus(res.statusCode, uri),
          statusCode: res.statusCode,
        );
      }
      final body = _decodeBody(res.bodyBytes, res.headers['content-type']);
      return HttpResponseText(
        normalized,
        body,
        res.statusCode,
        res.headers['content-type'] ?? '',
      );
    } on AppHttpException {
      rethrow;
    } catch (e) {
      // 异常文本里可能带完整 URL（含 ?api_key=…），落盘前先给 query 值打码。
      final detail = redactQueryValues(e.toString());
      AppLog.w('http', 'GET ${redactUrl(normalized)} 失败', detail);
      throw AppHttpException(describeAppError(e).message);
    }
  }

  /// 401 / 403 时给出「这是凭据问题」的提示，而不是干巴巴的状态码。
  ///
  /// WebDAV / 坚果云订阅把账号密码写在地址里，输错、过期或被网盘改了密码都表现
  /// 为 401；用户看到「站点返回 HTTP 401」完全不知道该改什么。
  static String _describeStatus(int status, Uri uri) {
    if (status == 401) {
      return uri.userInfo.isEmpty
          ? '站点返回 HTTP 401（需要登录）。如果这是 WebDAV / 坚果云订阅，'
                '地址里要带上账号密码：https://用户名:密码@主机/路径'
          : '站点返回 HTTP 401（账号或密码不对）。请检查地址里内嵌的 WebDAV 账号密码';
    }
    if (status == 403 && uri.userInfo.isNotEmpty) {
      return '站点返回 HTTP 403（凭据被拒绝）。请确认该 WebDAV 账号有权限读取此路径';
    }
    return '站点返回 HTTP $status';
  }

  /// 地址里内嵌的账号密码 → `Authorization: Basic …`。
  ///
  /// `https://user:pass@dav.jianguoyun.com/dav/x.json` 是 WebDAV / 坚果云订阅的
  /// 常见写法，TVBox 生态普遍支持。但 Dart 的 `HttpClient` **不会**把
  /// `Uri.userInfo` 自动转成请求头：不加这一步，服务端直接回 401，
  /// 表现为「订阅导入失败：站点返回 HTTP 401」。
  ///
  /// 订阅正文、jar 下载、封面直链都走同一个订阅地址的凭据，所以做成公开方法，
  /// 供那些自建 `HttpClient` 的下载器（jar 蜘蛛）复用。
  ///
  /// 用户名里的 `%40`（`@` 的转义）要先解码，否则拼出来的 Basic 串是错的。
  static Map<String, String> authHeadersOf(Uri uri) {
    final info = uri.userInfo;
    if (info.isEmpty || !info.contains(':')) return const {};
    final colon = info.indexOf(':');
    final rawUser = info.substring(0, colon);
    final rawPass = info.substring(colon + 1);
    String decode(String value) {
      try {
        return Uri.decodeComponent(value);
      } catch (_) {
        return value;
      }
    }

    final token = base64Encode(
      utf8.encode('${decode(rawUser)}:${decode(rawPass)}'),
    );
    return {'authorization': 'Basic $token'};
  }

  /// 只读响应体开头的 [maxBytes] 字节，用于先鉴定响应形态再决定怎么处理。
  ///
  /// 有的响应体很大，整份下完再判断会让用户等几十秒；只要开头是
  /// `#EXTM3U` / `#genre#` 之类标记，就足以认定形态。
  ///
  /// 失败 / 超时返回 null，由调用方回落到整份下载。
  Future<HttpResponseText?> probeText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    int maxBytes = 32 << 10,
    bool useDoh = false,
    bool skipBinaryMedia = false,
  }) async {
    final normalized = _proxyRouted(normalizeHostUrl(url), headers: headers);
    final uri = Uri.tryParse(normalized);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }
    StreamSubscription<List<int>>? sub;
    try {
      final request = http.Request('GET', uri)
        ..headers.addAll({
          ..._defaultHeaders,
          ...?headers,
          ...authHeadersOf(uri),
        })
        ..followRedirects = true;
      final client = useDoh ? (_dohClient ??= createDohClient()) : _client;
      observer?.call('GET', normalized);
      final res = await client.send(request).timeout(timeout);
      final setCookie = res.headers['set-cookie'];
      if (setCookie != null) _captureCookies(uri, setCookie);
      if (res.statusCode >= 400) {
        await res.stream.listen((_) {}).cancel();
        return null;
      }
      final ct = (res.headers['content-type'] ?? '').toLowerCase();
      if (skipBinaryMedia &&
          (ct.startsWith('video/') ||
              ct.startsWith('audio/') ||
              ct.contains('octet-stream') ||
              (res.contentLength != null &&
                  res.contentLength! > 2 * 1024 * 1024))) {
        await res.stream.listen((_) {}).cancel();
        return HttpResponseText(
          normalized,
          '',
          res.statusCode,
          res.headers['content-type'] ?? '',
        );
      }
      final buf = <int>[];
      final done = Completer<void>();
      sub = res.stream.listen(
        (chunk) {
          final remain = maxBytes - buf.length;
          if (remain > 0) {
            buf.addAll(
              chunk.length <= remain ? chunk : chunk.sublist(0, remain),
            );
          }
          if (buf.length >= maxBytes && !done.isCompleted) {
            sub?.pause();
            done.complete();
          }
        },
        onError: (Object _) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future.timeout(timeout, onTimeout: () {});
      final body = _decodeBody(
        Uint8List.fromList(buf),
        res.headers['content-type'],
      );
      return HttpResponseText(
        normalized,
        body,
        res.statusCode,
        res.headers['content-type'] ?? '',
      );
    } catch (e) {
      AppLog.w('http', '探测 ${redactUrl(normalized)} 失败', e);
      return null;
    } finally {
      await sub?.cancel();
    }
  }

  /// 只读响应开头的少量字节，判断一个播放地址是不是真的媒体。
  ///
  /// 用 `Range: bytes=0-1023` 只取 1KB 就断开，不下载整份文件；
  /// 403 时改用浏览器 UA 重试一次（部分资源站只拦 okhttp UA）。
  /// 超时 / 网络异常 / 本机中继地址返回 [MediaProbeStatus.unknown]，
  /// 调用方应原样放行，不能因为探测失败就把本来能播的地址拦掉。
  Future<MediaProbe> probeMedia(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final uri = Uri.tryParse(normalizeHostUrl(url));
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return const MediaProbe(MediaProbeStatus.unknown);
    }
    // 本机中继（JAR/PY 蜘蛛取流口）不探测：它在播放时才启动，
    // 探测 GET 会提前触发取流，且结果说明不了地址本身是否可播。
    if (uri.host == '127.0.0.1' ||
        uri.host == 'localhost' ||
        uri.host == '::1') {
      return const MediaProbe(MediaProbeStatus.unknown);
    }

    Future<MediaProbe> attempt({required bool browserUa}) async {
      final normalized = _proxyRouted(normalizeHostUrl(url), headers: headers);
      final attemptUri = Uri.tryParse(normalized);
      if (attemptUri == null ||
          !(attemptUri.scheme == 'http' || attemptUri.scheme == 'https')) {
        return const MediaProbe(MediaProbeStatus.unknown);
      }
      StreamSubscription<List<int>>? sub;
      try {
        final request = http.Request('GET', attemptUri)
          ..headers.addAll({
            ..._defaultHeaders,
            ...?headers,
            ...authHeadersOf(attemptUri),
            'Range': 'bytes=0-1023',
            if (browserUa) 'User-Agent': browserUserAgent,
          })
          ..followRedirects = true;
        observer?.call('GET', normalized);
        final res = await _client.send(request).timeout(timeout);
        final setCookie = res.headers['set-cookie'];
        if (setCookie != null) _captureCookies(attemptUri, setCookie);
        final status = res.statusCode;
        final ct = (res.headers['content-type'] ?? '').toLowerCase();
        // 416 是服务器不接受 Range，不是地址失效；其它 4xx 也先放过，
        // 只有明确「找不到 / 被禁 / 已删除」才判失效。
        if (status == 404 || status == 403 || status == 410) {
          await res.stream.listen((_) {}).cancel();
          return MediaProbe(
            MediaProbeStatus.notFound,
            statusCode: status,
            contentType: ct,
          );
        }
        if (status >= 400) {
          await res.stream.listen((_) {}).cancel();
          return MediaProbe(
            MediaProbeStatus.unknown,
            statusCode: status,
            contentType: ct,
          );
        }
        if (ct.contains('html')) {
          await res.stream.listen((_) {}).cancel();
          return MediaProbe(
            MediaProbeStatus.htmlPage,
            statusCode: status,
            contentType: ct,
          );
        }
        final buf = <int>[];
        final done = Completer<void>();
        sub = res.stream.listen(
          (chunk) {
            final remain = 2048 - buf.length;
            if (remain > 0) {
              buf.addAll(
                chunk.length <= remain ? chunk : chunk.sublist(0, remain),
              );
            }
            if (buf.length >= 2048 && !done.isCompleted) {
              sub?.pause();
              done.complete();
            }
          },
          onError: (Object _) {
            if (!done.isCompleted) done.complete();
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
        await done.future.timeout(timeout, onTimeout: () {});
        final head = _decodeBody(
          Uint8List.fromList(buf),
          res.headers['content-type'],
        );
        final trimmed = head.trimLeft();
        if (trimmed.startsWith('#EXTM3U')) {
          return MediaProbe(
            MediaProbeStatus.ok,
            statusCode: status,
            contentType: ct,
          );
        }
        if (trimmed.startsWith('<')) {
          return MediaProbe(
            MediaProbeStatus.htmlPage,
            statusCode: status,
            contentType: ct,
          );
        }
        return MediaProbe(
          MediaProbeStatus.ok,
          statusCode: status,
          contentType: ct,
        );
      } catch (e) {
        AppLog.w('http', '播放地址探测失败 ${redactUrl(url)}', e);
        return const MediaProbe(MediaProbeStatus.unknown);
      } finally {
        await sub?.cancel();
      }
    }

    final first = await attempt(browserUa: false);
    if (first.status == MediaProbeStatus.notFound && first.statusCode == 403) {
      // 403 可能是 UA 被拦（极速资源对 okhttp UA 回 403、浏览器 UA 回 200）：
      // 用浏览器 UA 再试一次，成功就放行。
      final retry = await attempt(browserUa: true);
      AppLog.i('http', '播放地址 403，浏览器 UA 重试 → ${retry.status}');
      return retry;
    }
    return first;
  }

  /// 表单 POST（解析接口常见的 `url=` 形式）。
  Future<HttpResponseText> postForm(
    String url, {
    required Map<String, String> body,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final normalized = _proxyRouted(normalizeHostUrl(url), headers: headers);
    final uri = Uri.tryParse(normalized);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw AppHttpException('无效的地址：$url');
    }
    try {
      observer?.call('POST', normalized);
      final res = await _client
          .post(
            uri,
            headers: {
              ..._defaultHeaders,
              'Content-Type': 'application/x-www-form-urlencoded',
              ...?headers,
            },
            body: Uri(queryParameters: body).query,
          )
          .timeout(timeout);
      final setCookie = res.headers['set-cookie'];
      if (setCookie != null) _captureCookies(uri, setCookie);
      if (res.statusCode >= 400) {
        AppLog.w(
          'http',
          'POST ${redactUrl(normalized)} HTTP ${res.statusCode}',
        );
        throw AppHttpException(
          '站点返回 HTTP ${res.statusCode}',
          statusCode: res.statusCode,
        );
      }
      final text = _decodeBody(res.bodyBytes, res.headers['content-type']);
      return HttpResponseText(
        normalized,
        text,
        res.statusCode,
        res.headers['content-type'] ?? '',
      );
    } on AppHttpException {
      rethrow;
    } catch (e) {
      final detail = redactQueryValues(e.toString());
      AppLog.w('http', 'POST ${redactUrl(normalized)} 失败', detail);
      throw AppHttpException(describeAppError(e).message);
    }
  }

  /// JSON POST（Hhplayer 等解析接口按 `application/json` 收参数）。
  Future<HttpResponseText> postJson(
    String url, {
    required Map<String, dynamic> body,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final normalized = _proxyRouted(normalizeHostUrl(url), headers: headers);
    final uri = Uri.tryParse(normalized);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw AppHttpException('无效的地址：$url');
    }
    try {
      observer?.call('POST', normalized);
      final res = await _client
          .post(
            uri,
            headers: {
              ..._defaultHeaders,
              'Content-Type': 'application/json',
              ...?headers,
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
      final setCookie = res.headers['set-cookie'];
      if (setCookie != null) _captureCookies(uri, setCookie);
      if (res.statusCode >= 400) {
        AppLog.w(
          'http',
          'POST ${redactUrl(normalized)} HTTP ${res.statusCode}',
        );
        throw AppHttpException(
          '站点返回 HTTP ${res.statusCode}',
          statusCode: res.statusCode,
        );
      }
      final text = _decodeBody(res.bodyBytes, res.headers['content-type']);
      return HttpResponseText(
        normalized,
        text,
        res.statusCode,
        res.headers['content-type'] ?? '',
      );
    } on AppHttpException {
      rethrow;
    } catch (e) {
      final detail = redactQueryValues(e.toString());
      AppLog.w('http', 'POST ${redactUrl(normalized)} 失败', detail);
      throw AppHttpException(describeAppError(e).message);
    }
  }

  /// 本次会话从该 URL 所在站点捕获的 Cookie（没有则为空串）。
  String cookiesFor(String url) {
    final uri = Uri.tryParse(normalizeHostUrl(url));
    if (uri == null) return '';
    return _cookies[uri.host] ?? '';
  }

  void _captureCookies(Uri uri, String raw) {
    final fresh = parseSetCookieHeader(raw);
    if (fresh.isEmpty) return;
    final values = <String, String>{};
    void absorb(String source) {
      for (final part in source.split(';')) {
        final idx = part.indexOf('=');
        if (idx > 0) {
          values[part.substring(0, idx).trim()] = part
              .substring(idx + 1)
              .trim();
        }
      }
    }

    absorb(_cookies[uri.host] ?? '');
    absorb(fresh);
    if (values.isEmpty) return;
    _cookies[uri.host] = values.entries
        .map((e) => '${e.key}=${e.value}')
        .join('; ');
  }

  String _decodeBody(Uint8List bytes, String? contentType) {
    if (bytes.isEmpty) return '';
    var charset = _charsetOf(contentType);
    if (charset.isEmpty) {
      final head = latin1.decode(bytes.take(2048).toList(), allowInvalid: true);
      final m = RegExp(
        r'''charset\s*=\s*["']?([\w-]+)''',
        caseSensitive: false,
      ).firstMatch(head);
      charset = m?.group(1)?.toLowerCase() ?? '';
    }
    if (charset == 'gbk' || charset == 'gb2312' || charset == 'gb18030') {
      try {
        return gbk.decode(bytes);
      } catch (_) {
        // 落到 UTF-8 兜底
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  String _charsetOf(String? contentType) {
    if (contentType == null) return '';
    final m = RegExp(
      r'charset\s*=\s*([\w-]+)',
      caseSensitive: false,
    ).firstMatch(contentType);
    return m?.group(1)?.toLowerCase() ?? '';
  }

  void close() {
    _client.close();
    _dohClient?.close();
  }
}
