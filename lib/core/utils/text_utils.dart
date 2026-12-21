final _inlineUrlHeader = RegExp(
  r'@(referer|referrer|user-agent|ua|cookie)=',
  caseSensitive: false,
);

Iterable<RegExpMatch> _urlHeaderMatches(String url) {
  final authority = RegExp(
    r'^https?://[^/?#]+',
    caseSensitive: false,
  ).firstMatch(url);
  if (authority == null) return const [];
  // TVBox 的后缀只按受支持的请求头名称拆分，且不得从用户名、密码
  // 或域名中间截断。普通 URL 查询参数里的 @token= 等字样需要原样保留。
  return _inlineUrlHeader.allMatches(url, authority.end);
}

String splitUrlHeadersClean(String raw) {
  final s = raw.trim();
  final matches = _urlHeaderMatches(s);
  return matches.isEmpty ? s : s.substring(0, matches.first.start);
}

Map<String, String> splitUrlHeaders(String raw) {
  final s = raw.trim();
  final out = <String, String>{};
  final matches = _urlHeaderMatches(s).toList();
  for (var i = 0; i < matches.length; i++) {
    final kv = matches[i];
    final key = kv.group(1)!.toLowerCase();
    final end = i + 1 == matches.length ? s.length : matches[i + 1].start;
    final value = s.substring(kv.end, end).trim();
    if (value.isEmpty) continue;
    if (key == 'referer' || key == 'referrer') {
      out.putIfAbsent('Referer', () => value);
    } else if (key == 'user-agent' || key == 'ua') {
      out.putIfAbsent('User-Agent', () => value);
    } else if (key == 'cookie') {
      out.putIfAbsent('Cookie', () => value);
    }
  }
  return out;
}

/// TVBox 用 # 分集 / 分线路，但井号键帽（可省略 VS16）是一个完整字符。
final _playlistSeparator = RegExp(r'#(?!\uFE0F?\u20E3)');
final _keycapHash = RegExp(r'#(?=\uFE0F?\u20E3)');

Iterable<String> splitPlaylistEntries(String text) =>
    text.split(_playlistSeparator);

/// HTTP URL 中的裸 # 会被当成 fragment；蜘蛛的非 URL 参数保持原样。
String escapeKeycapHash(String value) =>
    value.contains('#') &&
        RegExp(r'^https?://', caseSensitive: false).hasMatch(value)
    ? value.replaceAll(_keycapHash, '%23')
    : value;
