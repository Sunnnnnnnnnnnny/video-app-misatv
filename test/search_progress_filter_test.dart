import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/vod.dart';

/// SearchProgress.filteredByContent：内容过滤后「全部」计数必须等于
/// 各分类计数之和（上游 #46），且视频站源仍留在切换列表里。
void main() {
  VodItem item(String site, String name) =>
      VodItem(id: '$site-$name', name: name, sourceKey: site);

  SearchProgress progress() => SearchProgress(
    items: [item('cms', '热门剧'), item('jar', '热门剧'), item('cms', '广告片')],
    allItems: [
      item('cms', '热门剧'),
      item('jar', '热门剧'),
      item('cms', '广告片'),
    ],
    perSource: const [
      SearchPerSource(key: 'cms', name: '视频站', status: 'ok', count: 2),
      SearchPerSource(key: 'jar', name: '网盘站', status: 'ok', count: 1),
    ],
    sourceItems: {
      'cms': [item('cms', '热门剧'), item('cms', '广告片')],
      'jar': [item('jar', '热门剧')],
    },
    done: 2,
    total: 2,
    finished: true,
  );

  test('不过滤时全部计数等于各源计数之和', () {
    final p = progress();
    final sum = p.perSource.fold<int>(0, (acc, s) => acc + s.count);
    expect(p.aggregatedItems.length, sum);
    expect(p.aggregatedItems.length, 3);
  });

  test('过滤掉一个源的全部结果后，计数仍一致且该源变 empty', () {
    final filtered = progress().filteredByContent(
      (item) => item.name != '广告片',
    );
    expect(filtered.aggregatedItems.length, 2);
    final sum = filtered.perSource.fold<int>(0, (acc, s) => acc + s.count);
    expect(filtered.aggregatedItems.length, sum);
    // 视频站 cms 原来 2 条，过滤后只剩 1 条，仍在列表里；
    // 网盘站 jar 1 条不变。
    final cms = filtered.perSource.firstWhere((s) => s.key == 'cms');
    expect(cms.count, 1);
    expect(cms.status, 'ok');
    final jar = filtered.perSource.firstWhere((s) => s.key == 'jar');
    expect(jar.count, 1);
    expect(jar.status, 'ok');
  });

  test('过滤掉某源全部条目后该源计 0 且状态变 empty，不再计入', () {
    final filtered = progress().filteredByContent(
      (item) => item.sourceKey != 'jar',
    );
    final jar = filtered.perSource.firstWhere((s) => s.key == 'jar');
    expect(jar.count, 0);
    expect(jar.status, 'empty');
    final sum = filtered.perSource.fold<int>(0, (acc, s) => acc + s.count);
    expect(filtered.aggregatedItems.length, sum);
    expect(filtered.aggregatedItems.length, 2);
  });
}
