import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/cms_source.dart';

const _cmsSearchJson = '''
{
  "list": [
    {"vod_id":"1","vod_name":"测试片","vod_pic":"","vod_year":"2026","vod_remarks":"HD"}
  ],
  "page": 1, "pagecount": 1, "limit": 20, "total": 1
}
''';

SourceBean _site(String key) => SourceBean(
  key: key,
  name: key,
  // type 1 = CMS JSON（type 0 是 CMS XML，会按 XML 解析 JSON 而得到 0 条）。
  type: 1,
  api: 'https://example.com/api.php',
);

String _ua(http.Request request) => request.headers.entries
    .firstWhere(
      (e) => e.key.toLowerCase() == 'user-agent',
      orElse: () => const MapEntry('', ''),
    )
    .value;

void main() {
  group('CmsSource.search', () {
    test('返回「暂不支持搜索」时抛专用异常', () async {
      final cms = CmsSource(
        AppHttp(
          client: MockClient(
            (_) async => http.Response(
              '暂不支持搜索',
              200,
              // 注意：http.Response 的 String 体默认按 content-type 的
              // charset 编码，无 charset 时默认 latin1，中文会抛
              // "Contains invalid characters"；必须写明 charset=utf-8。
              headers: {'content-type': 'text/plain; charset=utf-8'},
            ),
          ),
        ),
      );
      await expectLater(
        () => cms.search(_site('sony'), '测试'),
        throwsA(
          isA<SearchUnsupportedException>().having(
            (e) => e.siteKey,
            'siteKey',
            'sony',
          ),
        ),
      );
    });

    test('403 时用浏览器 UA 重试，成功则返回结果', () async {
      var calls = 0;
      final cms = CmsSource(
        AppHttp(
          client: MockClient((request) async {
            calls++;
            if (_ua(request).contains('okhttp')) {
              return http.Response('forbidden', 403);
            }
            return http.Response(
              _cmsSearchJson,
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      );
      final items = await cms.search(_site('jisu'), '测试');
      expect(items.length, 1);
      expect(items.first.name, '测试片');
      expect(calls, 2);
    });

    test('非 403 的错误不重试，直接抛源站异常', () async {
      var calls = 0;
      final cms = CmsSource(
        AppHttp(
          client: MockClient((_) async {
            calls++;
            return http.Response('server error', 500);
          }),
        ),
      );
      // expect(..., throwsA(...)) 不等待 Future：必须用 expectLater 等
      // 搜索跑完再断言调用次数，否则 calls 还是 0。
      await expectLater(
        () => cms.search(_site('bad'), '测试'),
        throwsA(isA<SourceException>()),
      );
      expect(calls, 1);
    });
  });
}
