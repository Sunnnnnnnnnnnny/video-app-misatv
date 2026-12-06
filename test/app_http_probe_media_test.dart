import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juju/core/net/app_http.dart';

/// probeMedia：只读响应开头 1KB，判断播放地址是不是真的媒体。
///
/// 用 MockClient 覆盖四种判定：可播 / 已失效 / 是网页 / 未知，
/// 以及 403 时的浏览器 UA 重试。
void main() {
  AppHttp httpFor(Map<String, http.Response Function(http.Request)> routes) {
    return AppHttp(
      client: MockClient((request) async {
        final route = routes[request.url.path];
        if (route == null) return http.Response('not found', 404);
        return route(request);
      }),
    );
  }

  http.Response okMedia(String body, String contentType) =>
      http.Response(body, 200, headers: {'content-type': contentType});

  test('m3u8 清单与 mp4 直链判定为可播', () async {
    final api = httpFor({
      '/list.m3u8': (_) => okMedia(
        '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:10,\nhttp://x/1.ts\n',
        'application/vnd.apple.mpegurl',
      ),
      '/v.mp4': (_) => okMedia('xxxx', 'video/mp4'),
      // 有的站把 m3u8 当 text/plain 下发：看内容，不看 content-type。
      '/plain.m3u8': (_) => okMedia('#EXTM3U\n', 'text/plain'),
    });
    expect(
      (await api.probeMedia('https://example.com/list.m3u8')).status,
      MediaProbeStatus.ok,
    );
    expect(
      (await api.probeMedia('https://example.com/v.mp4')).status,
      MediaProbeStatus.ok,
    );
    expect(
      (await api.probeMedia('https://example.com/plain.m3u8')).status,
      MediaProbeStatus.ok,
    );
  });

  test('返回 HTML 页面的地址判定为网页', () async {
    final api = httpFor({
      '/play/abc': (_) => okMedia(
        '<html><head><title>播放页</title></head><body>没有直链</body></html>',
        'text/html; charset=utf-8',
      ),
    });
    final probe = await api.probeMedia('https://example.com/play/abc');
    expect(probe.status, MediaProbeStatus.htmlPage);
  });

  test('404 / 410 判定为已失效', () async {
    final api = httpFor({'/gone.m3u8': (_) => http.Response('gone', 410)});
    final missing = await api.probeMedia('https://example.com/nope.m3u8');
    expect(missing.status, MediaProbeStatus.notFound);
    expect(missing.statusCode, 404);
    final gone = await api.probeMedia('https://example.com/gone.m3u8');
    expect(gone.status, MediaProbeStatus.notFound);
    expect(gone.statusCode, 410);
  });

  test('403 时用浏览器 UA 重试，成功则放行', () async {
    var calls = 0;
    final api = AppHttp(
      client: MockClient((request) async {
        calls++;
        final ua = request.headers.entries
            .firstWhere(
              (e) => e.key.toLowerCase() == 'user-agent',
              orElse: () => const MapEntry('', ''),
            )
            .value;
        if (ua.contains('okhttp')) {
          return http.Response('forbidden', 403);
        }
        return okMedia('#EXTM3U\n', 'application/vnd.apple.mpegurl');
      }),
    );
    final probe = await api.probeMedia('https://example.com/list.m3u8');
    expect(probe.status, MediaProbeStatus.ok);
    expect(calls, 2);
  });

  test('403 两次都失败才判已失效', () async {
    final api = httpFor({'/x.m3u8': (_) => http.Response('forbidden', 403)});
    final probe = await api.probeMedia('https://example.com/x.m3u8');
    expect(probe.status, MediaProbeStatus.notFound);
    expect(probe.statusCode, 403);
  });

  test('超时返回未知（调用方原样放行），不抛错', () async {
    final api = AppHttp(
      client: MockClient((_) async {
        await Future<void>.delayed(const Duration(seconds: 2));
        return http.Response('#EXTM3U\n', 200);
      }),
    );
    final probe = await api.probeMedia(
      'https://example.com/slow.m3u8',
      timeout: const Duration(milliseconds: 200),
    );
    expect(probe.status, MediaProbeStatus.unknown);
  });

  test('本机中继地址不探测，直接返回未知', () async {
    final api = AppHttp(
      client: MockClient((_) async => http.Response('', 200)),
    );
    final probe = await api.probeMedia('http://127.0.0.1:9978/proxy?do=play');
    expect(probe.status, MediaProbeStatus.unknown);
  });
}
