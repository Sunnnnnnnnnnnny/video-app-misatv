import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/jar_spider/catalog_fallback.dart';

void main() {
  const classes = [
    SortClass(id: 'rec', name: '推荐'),
    SortClass(id: 'rec', name: '推荐重复'),
    SortClass(id: ' ', name: '空 id'),
    SortClass(id: 'movie', name: '电影'),
    SortClass(id: 'tv', name: '电视剧'),
    SortClass(id: 'variety', name: '综艺'),
  ];
  VodItem item(String id) => VodItem(id: id, name: id);

  test('跳过空分类与重复 id，取第一个有条目的分类并带回全部分类', () async {
    final tried = <String>[];
    final result = await firstAvailableCategory(classes, (id) async {
      tried.add(id);
      return CmsResult(items: id == 'movie' ? [item('1')] : const []);
    });
    expect(tried, ['rec', 'movie']);
    expect(result?.items.single.id, '1');
    expect(result?.classes, classes);
    expect(result?.homeFallback, isTrue);
    expect(result?.pagecount, 1);
    expect(result?.total, 1);
  });

  test('最多尝试三个分类', () async {
    final tried = <String>[];
    final result = await firstAvailableCategory(classes, (id) async {
      tried.add(id);
      return const CmsResult();
    });
    expect(tried, ['rec', 'movie', 'tv']);
    expect(result, isNull);
  });

  test('分类请求异常时停止，不继续试后面的分类', () async {
    final tried = <String>[];
    final result = await firstAvailableCategory(classes, (id) async {
      tried.add(id);
      throw StateError('boom');
    });
    expect(tried, ['rec']);
    expect(result, isNull);
  });
}
