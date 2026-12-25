// 随片字幕下载（上游 9fbfdd6 选择性合并，仅 Emby/Jellyfin 链路）：
// 裁剪版——同目录/AList/WebDAV/蜘蛛组不取，只留 loadSidecar 链用例。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/subtitle_sidecar.dart';
import 'package:juju/services/subtitle/sidecar.dart';

const sample = '1\n00:00:01,000 --> 00:00:02,000\n测试字幕\n';

void main() {
  Future<HttpServer> server() async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => s.close(force: true));
    return s;
  }

  test('拒绝登录页与超限响应', () async {
    final api = await server();
    api.listen((req) async {
      if (req.uri.path == '/large') {
        req.response.add(List.filled(4 * 1024 * 1024 + 1, 0));
      } else {
        req.response.write('<html>登录</html>');
      }
      try {
        await req.response.close();
      } catch (_) {}
    });
    for (final name in ['html', 'large']) {
      final track = SubtitleSidecar(
        'a.srt',
        Uri.parse('http://127.0.0.1:${api.port}/$name'),
      );
      await expectLater(loadSidecar(track), throwsFormatException);
    }
  });

  test('跨域跳转剥离认证头，服务器被移除后随片轨失效', () async {
    final api = await server();
    final files = await server();
    api.listen((req) async {
      expect(req.headers.value('authorization'), 'Bearer fixture');
      await req.response.redirect(
        Uri.parse('http://127.0.0.1:${files.port}/file'),
      );
    });
    files.listen((req) async {
      expect(req.headers.value('authorization'), isNull);
      req.response.add(utf8.encode(sample));
      await req.response.close();
    });
    var allowed = true;
    final track = SubtitleSidecar(
      'zh · 1.srt',
      Uri.parse('http://127.0.0.1:${api.port}/sub'),
      headers: const {'Authorization': 'Bearer fixture'},
      allowed: () => allowed,
    );
    expect((await loadSidecar(track)).text, contains('测试字幕'));
    allowed = false;
    await expectLater(loadSidecar(track), throwsFormatException);
  });
}
