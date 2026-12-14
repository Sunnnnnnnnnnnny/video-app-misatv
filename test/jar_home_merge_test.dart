import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/jar_spider/jar_spider.dart';

VodItem item(String name, {String action = '', String id = ''}) =>
    VodItem(id: id.isEmpty ? name : id, name: name, action: action);

void main() {
  group('mergeHomeItems', () {
    test('按「名字 + action」去重合并，不丢项', () {
      final base = [item('电影'), item('网盘配置', action: 'config')];
      final extra = [
        item('网盘配置', action: 'config'), // 与 base 重复
        item('夸克扫码登录', action: 'quark'), // 配置入口只在 homeVideoContent
        item('电视剧'),
      ];
      final merged = mergeHomeItems(base, extra);
      expect(merged.map((e) => e.name), ['电影', '网盘配置', '夸克扫码登录', '电视剧']);
    });

    test('同名不同 action 都保留', () {
      final merged = mergeHomeItems(
        [item('配置中心', action: 'web')],
        [item('配置中心', action: 'panorder')],
      );
      expect(merged.length, 2);
      expect(merged.map((e) => e.action), ['web', 'panorder']);
    });

    test('保持 base 顺序，新增按 extra 顺序追加', () {
      final merged = mergeHomeItems(
        [item('B'), item('A')],
        [item('D'), item('A'), item('C')],
      );
      expect(merged.map((e) => e.name), ['B', 'A', 'D', 'C']);
    });

    test('extra 为空原样返回，base 为空取 extra', () {
      expect(mergeHomeItems([item('A')], const []).length, 1);
      expect(mergeHomeItems(const [], [item('A'), item('B')]).length, 2);
      expect(mergeHomeItems(const [], const []), isEmpty);
    });

    test('extra 内部重复也去重', () {
      final merged = mergeHomeItems(const [], [
        item('A'),
        item('A'),
        item('B'),
      ]);
      expect(merged.map((e) => e.name), ['A', 'B']);
    });
  });
}
