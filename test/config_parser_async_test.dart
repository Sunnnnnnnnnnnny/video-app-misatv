import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/services/config_parser.dart';

/// ConfigParser.parseAsync：与同步 parse 同结果，只是换到后台 isolate 跑，
/// 大订阅不再卡主线程。本地 fixture，不发网络。
void main() {
  String bigConfig(int count) => jsonEncode({
    'sites': [
      for (var i = 0; i < count; i++)
        {
          'key': 's$i',
          'name': '源$i',
          'type': i % 2,
          'api': 'https://example.com/$i',
        },
    ],
    'parses': [
      {'name': 'p1', 'url': 'https://jx.example/', 'type': 1},
    ],
  });

  test('parseAsync 与 parse 结果一致（200 源 + 解析接口）', () async {
    final text = bigConfig(200);
    final sync = ConfigParser.parse(text);
    final async = await ConfigParser.parseAsync(text);
    expect(async.config.sites.length, sync.config.sites.length);
    expect(async.config.sites.length, 200);
    expect(
      async.config.sites.map((e) => e.key).toList(),
      sync.config.sites.map((e) => e.key).toList(),
    );
    expect(async.config.parses.length, 1);
    expect(async.report.ok, sync.report.ok);
    expect(async.warnings, sync.warnings);
  });

  test('parseAsync 识别多仓，不抛错', () async {
    final text = jsonEncode({
      'urls': [
        {'name': 'A', 'url': 'https://a.example/config.json'},
        {'name': 'B', 'url': 'https://b.example/config.json'},
      ],
    });
    final parsed = await ConfigParser.parseAsync(text);
    expect(parsed.multiUrls.length, 2);
    expect(parsed.multiUrls.first.name, 'A');
  });

  test('parseAsync 非法配置原样抛 FormatException', () async {
    await expectLater(
      ConfigParser.parseAsync('{"foo": 1}'),
      throwsFormatException,
    );
  });

  test('parseAsync 空配置给警告不抛错', () async {
    final parsed = await ConfigParser.parseAsync('{}');
    expect(parsed.config.sites, isEmpty);
    expect(parsed.warnings, isNotEmpty);
  });
}
