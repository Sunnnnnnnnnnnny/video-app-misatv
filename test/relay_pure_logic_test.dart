import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/services/relay/relay_pure_logic.dart';

/// B6a：relay 纯逻辑外抽的行为钉子。期望值按抽取前 local_relay_io.dart
/// 内原实现逐条核对，抽取后必须一字不变。
void main() {
  group('relayShouldClampRange', () {
    test('网盘 provider 直接夹', () {
      expect(relayShouldClampRange('quark', 'https://x.example/a'), isTrue);
      expect(relayShouldClampRange(' UC ', 'https://x.example/a'), isTrue);
      expect(relayShouldClampRange('baidu', ''), isTrue);
    });
    test('provider 缺失按 host 兜底', () {
      expect(relayShouldClampRange('', 'https://dl.quark.cn/a.mp4'), isTrue);
      expect(relayShouldClampRange('', 'https://cdn.baidupcs.com/a'), isTrue);
      expect(relayShouldClampRange('', 'https://example.com/a'), isFalse);
      expect(relayShouldClampRange('', 'not a url'), isFalse);
    });
  });

  group('relayClampRange / relayCacheableContentType', () {
    const mb = 1024 * 1024;
    test('首段 8MB、续段 32MB、已知总长不越界', () {
      expect(relayClampRange('bytes=0-'), 'bytes=0-${8 * mb - 1}');
      expect(
        relayClampRange('bytes=${100 * mb}-'),
        'bytes=${100 * mb}-${132 * mb - 1}',
      );
      expect(relayClampRange('bytes=0-', totalLength: 1000), 'bytes=0-999');
      expect(relayClampRange('bytes=0-1023'), 'bytes=0-1023');
      expect(relayClampRange(null), isNull);
      expect(relayClampRange('bytes=-500'), 'bytes=-500');
      expect(relayClampRange('bytes=0-1,5-9'), 'bytes=0-1,5-9');
    });
    test('可缓存内容类型', () {
      expect(relayCacheableContentType(''), isTrue);
      expect(relayCacheableContentType('Video/MP4'), isTrue);
      expect(relayCacheableContentType('application/octet-stream'), isTrue);
      expect(relayCacheableContentType('text/html'), isFalse);
    });
  });

  group('pan 描述符拼装', () {
    Map<String, dynamic> decodeDesc(String text) {
      final payload = text.split('@').last;
      final padded = payload.padRight(
        payload.length + (4 - payload.length % 4) % 4,
        '=',
      );
      return jsonDecode(utf8.decode(base64Url.decode(padded)))
          as Map<String, dynamic>;
    }

    test('relayPanDescriptorText 只带非空字段', () {
      final text = relayPanDescriptorText(
        'quark',
        shareId: 's1',
        fileId: '',
        fileToken: 'tok',
        passcode: '',
        name: '片名',
      );
      expect(text.startsWith('quark@'), isTrue);
      expect(decodeDesc(text), {
        'shareId': 's1',
        'share_fid_token': 'tok',
        'name': '片名',
      });
    });

    test('relayPanShareText：直链带 pwd、百度 shareId、夸克描述符、fsid、desc', () {
      expect(
        relayPanShareText({
          'url': 'https://pan.quark.cn/s/abc',
          'pwd': '1234',
        }, ''),
        'https://pan.quark.cn/s/abc?pwd=1234',
      );
      expect(
        relayPanShareText({'shareId': '1abc', 'pwd': 'xy'}, 'baidu'),
        'https://pan.baidu.com/s/1abc?pwd=xy',
      );
      final quark = relayPanShareText({
        'shareId': 's9',
        'fileId': 'f9',
        'fileToken': 't9',
      }, 'quark');
      expect(decodeDesc(quark)['shareId'], 's9');
      expect(
        relayPanShareText({'fsid': '777'}, ''),
        'do=pan&site=baidu&fileId=777',
      );
      expect(relayPanShareText({'desc': '片名[1GB]__42'}, ''), '片名[1GB]__42');
      expect(relayPanShareText({}, ''), '');
    });

    test('relayUcTextFromPan：已是 uc 文本原样、无 shareId 返回空', () {
      expect(relayUcTextFromPan({}, 'uc@abc'), 'uc@abc');
      expect(relayUcTextFromPan({}, 'quark@abc'), '');
      final uc = relayUcTextFromPan({'shareId': 'su', 'fileId': 'fu'}, 'x');
      expect(uc.startsWith('uc@'), isTrue);
      expect(decodeDesc(uc)['fileId'], 'fu');
    });

    test('relayBaiduContextDescriptor：字段齐全才拼、缺一返回空', () {
      final ok = relayBaiduContextDescriptor({
        'share_id': '123',
        'uk': '456',
        'fs_id': '789',
        'seKey': 'k',
      }, name: 'n');
      expect(ok.startsWith('baidu@'), isTrue);
      expect(decodeDesc(ok)['seKey'], 'k');
      expect(
        relayBaiduContextDescriptor({
          'share_id': 'x',
          'uk': '456',
          'fs_id': '789',
          'seKey': 'k',
        }, name: ''),
        '',
      );
      expect(
        relayBaiduContextDescriptor({
          'share_id': '123',
          'uk': '456',
          'fs_id': '789',
          'seKey': ' ',
        }, name: ''),
        '',
      );
    });
  });

  group('头与 Cookie', () {
    test('relayHeaderValue / relaySetHeader 大小写不敏感', () {
      final headers = {'cookie': 'a=1', 'Referer': 'r'};
      expect(relayHeaderValue(headers, 'Cookie'), 'a=1');
      expect(relayHeaderValue(headers, 'X-None'), '');
      relaySetHeader(headers, 'Cookie', 'b=2');
      expect(headers, {'Referer': 'r', 'Cookie': 'b=2'});
    });

    test('relayCookiePairOf / relayCookieNameOf', () {
      expect(relayCookiePairOf('a=1; Path=/; HttpOnly'), 'a=1');
      expect(relayCookiePairOf('  '), isNull);
      expect(relayCookiePairOf('=v'), isNull);
      expect(relayCookieNameOf(' sess =x'), 'sess');
    });

    test('relayMergeCookieJar：会话新值覆盖同名、空 jar 原样', () {
      expect(relayMergeCookieJar(null, 'a=1'), 'a=1');
      expect(relayMergeCookieJar({}, 'a=1'), 'a=1');
      expect(
        relayMergeCookieJar({'a': 'a=new', 'c': 'c=3'}, 'a=old; b=2'),
        'a=new; b=2; c=3',
      );
    });

    test('同源与敏感头', () {
      expect(
        relayIsSameOrigin(
          Uri.parse('https://a.example:8443/x'),
          Uri.parse('https://a.example:8443/y'),
        ),
        isTrue,
      );
      expect(
        relayIsSameOrigin(
          Uri.parse('https://a.example/x'),
          Uri.parse('http://a.example/x'),
        ),
        isFalse,
      );
      expect(relayIsSensitiveHeaderOnRedirect('Authorization'), isTrue);
      expect(relayIsSensitiveHeaderOnRedirect('Referer'), isFalse);
      expect(
        relayFindProxyDirectLoopback(Uri.parse('http://127.0.0.1:9978/play')),
        'DIRECT',
      );
    });
  });

  group('清单改写与引用解析', () {
    String wrap(String abs) => 'relay://$abs';

    test('relayRewritePlaylist：分片行与 URI 属性改写、注释与相对外链保留口径', () {
      const text =
          '#EXTM3U\n'
          '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
          'seg1.ts\n'
          'https://cdn.example/seg2.ts\n';
      final out = relayRewritePlaylist(
        text,
        'https://cdn.example/v/list.m3u8',
        wrapUrl: wrap,
      );
      expect(out, contains('URI="relay://https://cdn.example/v/key.bin"'));
      expect(out, contains('relay://https://cdn.example/v/seg1.ts'));
      expect(out, contains('relay://https://cdn.example/seg2.ts'));
      expect(out.startsWith('#EXTM3U\n'), isTrue);
    });

    test('relayRewriteMpd：只动绝对 URL 形态', () {
      const text =
          '<MPD><BaseURL>https://cdn.example/d/</BaseURL>'
          '<SegmentTemplate media="https://cdn.example/s-\$Number\$.m4s" '
          'initialization="init.m4s"/></MPD>';
      final out = relayRewriteMpd(
        text,
        'https://cdn.example/d/manifest.mpd',
        wrapUrl: wrap,
      );
      expect(
        out,
        contains('<BaseURL>relay://https://cdn.example/d/</BaseURL>'),
      );
      expect(out, contains('media="relay://https://cdn.example/s-'));
      // 相对 initialization 解析后是绝对地址，同样经 wrap（与抽取前一致）
      expect(
        out,
        contains('initialization="relay://https://cdn.example/d/init.m4s"'),
      );
    });

    test('relayResolveRef / relayDecodeRel / relayContentTypeOf / relayImgCacheKey', () {
      expect(
        relayResolveRef('https://a.example/v/list.m3u8', '../seg.ts'),
        'https://a.example/seg.ts',
      );
      expect(
        relayResolveRef('https://a.example/', 'data:text/plain,x'),
        'data:text/plain,x',
      );
      expect(relayResolveRef('https://a.example/', '  '), '');
      expect(relayDecodeRel('a%20b.mp4'), 'a b.mp4');
      expect(relayDecodeRel('%zz'), '%zz');
      expect(
        relayContentTypeOf('/x/list.M3U8'),
        'application/vnd.apple.mpegurl',
      );
      expect(relayContentTypeOf('/x/movie.mkv'), 'video/x-matroska');
      expect(relayContentTypeOf('/x/unknown.bin'), 'application/octet-stream');
      expect(
        relayImgCacheKey('https://a.example/i.jpg', 'https://a.example/'),
        relayImgCacheKey('https://a.example/i.jpg', 'https://a.example/'),
      );
      expect(
        relayImgCacheKey('https://a.example/i.jpg', ''),
        isNot(relayImgCacheKey('https://a.example/i.jpg', 'r')),
      );
    });
  });
}
