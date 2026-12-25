import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/services/relay/local_relay.dart';

/// 上游 f633acf 的 _manifestChild 流光适配单测：guest 清单的子请求
/// 保留 ng=1，同源分片带原 headers，跨源分片剥离敏感头。
void main() {
  final relay = LocalRelay.instance;
  late Directory root;
  late HttpServer origin;
  late HttpServer cross;
  final originSeen = <String, Map<String, String?>>{};
  final crossSeen = <String, Map<String, String?>>{};

  Map<String, String?> record(HttpRequest request) => {
    'cookie': request.headers.value('cookie'),
    'authorization': request.headers.value('authorization'),
    'referer': request.headers.value('referer'),
  };

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('juju-relay-guest-');
    await relay.start(
      fileRoot: root.path,
      driveTokens: () => const {},
      rules: () => const [],
      purifyEnabled: () => false,
      cacheDir: () => '${root.path}/cache',
      cacheEnabled: () => false,
    );
    cross = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    cross.listen((request) async {
      crossSeen[request.uri.path] = record(request);
      request.response.headers.contentType = ContentType('video', 'mp2t');
      request.response.add(utf8.encode('cross'));
      await request.response.close();
    });
    origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin.listen((request) async {
      originSeen[request.uri.path] = record(request);
      if (request.uri.path == '/list.m3u8') {
        request.response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
        request.response.write(
          '#EXTM3U\n'
          '#EXTINF:4,\n'
          'http://127.0.0.1:${origin.port}/same.ts\n'
          '#EXTINF:4,\n'
          'http://127.0.0.1:${cross.port}/cross.ts\n'
          '#EXT-X-ENDLIST\n',
        );
      } else {
        request.response.headers.contentType = ContentType('video', 'mp2t');
        request.response.add(utf8.encode('same'));
      }
      await request.response.close();
    });
  });

  tearDownAll(() async {
    await relay.stop();
    await origin.close(force: true);
    await cross.close(force: true);
    await root.delete(recursive: true);
  });

  Future<String> fetch(String url) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      return utf8.decode(await response.fold(<int>[], (a, b) => a..addAll(b)));
    } finally {
      client.close(force: true);
    }
  }

  test('guest 清单改写保留 ng=1，跨源分片剥离敏感头', () async {
    final target = 'http://127.0.0.1:${origin.port}/list.m3u8';
    final playlist = await fetch(
      relay.playUrl(
        target,
        guest: true,
        headers: const {
          'Cookie': 'session=secret',
          'Authorization': 'Bearer secret',
          'Referer': 'https://example.com/',
        },
      ),
    );
    final segments = playlist
        .split('\n')
        .where((line) => line.startsWith('http'))
        .toList();
    expect(segments, hasLength(2));
    for (final segment in segments) {
      expect(Uri.parse(segment).queryParameters['ng'], '1');
    }
    await fetch(segments[0]);
    await fetch(segments[1]);
    expect(originSeen['/same.ts']?['cookie'], 'session=secret');
    expect(originSeen['/same.ts']?['authorization'], 'Bearer secret');
    expect(crossSeen['/cross.ts']?['cookie'], isNull);
    expect(crossSeen['/cross.ts']?['authorization'], isNull);
  });
}
