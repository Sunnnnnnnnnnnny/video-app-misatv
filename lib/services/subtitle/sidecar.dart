import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../models/subtitle_sidecar.dart';
import 'subtitle_models.dart';
import 'subtitle_text.dart';

const _limit = 4 * 1024 * 1024;

Future<Uint8List> _bounded(Stream<List<int>> input) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in input) {
    if (bytes.length + chunk.length > _limit) {
      throw const FormatException('文件过大');
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

Future<T> _request<T>(Future<T> Function(HttpClient) run) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    return await run(client).timeout(const Duration(seconds: 10));
  } finally {
    client.close(force: true);
  }
}

Future<Uint8List> _download(SubtitleSidecar track, HttpClient client) async {
  var uri = track.uri;
  var authenticated = true;
  for (var attempt = 0; attempt < 5; attempt++) {
    if (!['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      break;
    }
    if (track.allowed?.call() == false) break;
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    if (authenticated) track.headers.forEach(request.headers.set);
    final response = await request.close();
    if (response.isRedirect) {
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location == null) break;
      final next = uri.resolve(location);
      if (next.origin != uri.origin) authenticated = false;
      uri = next;
      continue;
    }
    if (response.statusCode != 200 || response.contentLength > _limit) break;
    return _bounded(response);
  }
  throw const FormatException('无法读取字幕');
}

Future<SubtitleFile> loadSidecar(SubtitleSidecar track) async {
  if (track.allowed?.call() == false) throw const FormatException('资源已失效');
  // 流光只接 Emby/Jellyfin 随片轨（http/https）；本地目录/小雅发现不取。
  final data = await _request((client) => _download(track, client));
  if (track.allowed?.call() == false) throw const FormatException('资源已失效');
  final text = SubtitleText.decode(data);
  if (!RegExp(r'\d{1,2}:\d{2}(?:[.,]\d+)?\s*-->').hasMatch(text) &&
      !RegExp(
        r'^\s*Dialogue\s*:',
        caseSensitive: false,
        multiLine: true,
      ).hasMatch(text)) {
    throw const FormatException('没有字幕时间轴');
  }
  return SubtitleFile(
    name: track.name,
    format: p.extension(track.name).substring(1).toLowerCase(),
    text: text,
  );
}
