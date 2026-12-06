import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/source_health.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/state/app_state.dart';

void main() {
  group('AppState.nextContentfulCandidate（自动跳转候选选择）', () {
    const keys = ['a', 'b', 'c', 'd'];

    test('跳过已缓存无内容的，返回第一个未缓存的', () {
      expect(
        AppState.nextContentfulCandidate(
          keys: keys,
          cachedOk: {'b': false},
          afterKey: 'a',
        ),
        'c',
      );
    });

    test('已缓存有内容的直接返回，不再探测', () {
      expect(
        AppState.nextContentfulCandidate(
          keys: keys,
          cachedOk: {'b': false, 'c': true},
          afterKey: 'a',
        ),
        'c',
      );
    });

    test('从 afterKey 之后开始，不回头', () {
      expect(
        AppState.nextContentfulCandidate(
          keys: keys,
          cachedOk: {'a': true},
          afterKey: 'b',
        ),
        'c',
      );
    });

    test('afterKey 不在列表里时从头开始', () {
      expect(
        AppState.nextContentfulCandidate(
          keys: keys,
          cachedOk: const {},
          afterKey: 'missing',
        ),
        'a',
      );
    });

    test('全部已缓存无内容时返回 null', () {
      expect(
        AppState.nextContentfulCandidate(
          keys: keys,
          cachedOk: {'b': false, 'c': false, 'd': false},
          afterKey: 'a',
        ),
        isNull,
      );
    });

    test('afterKey 是最后一个时返回 null', () {
      expect(
        AppState.nextContentfulCandidate(
          keys: keys,
          cachedOk: const {},
          afterKey: 'd',
        ),
        isNull,
      );
    });
  });

  group('SourceHealth.fromHome（探测结果分类）', () {
    const site = SourceBean(
      key: 'k',
      name: '测试站',
      type: 0,
      api: 'http://a/api.php',
    );

    test('有推荐条目 → ok-content', () {
      final health = SourceHealth.fromHome(
        site,
        CmsResult(
          items: [VodItem(id: '1', name: '片名')],
        ),
      );
      expect(health.status, 'ok-content');
      expect(health.ok, isTrue);
    });

    test('无条目但有分类 → ok-classes', () {
      final health = SourceHealth.fromHome(
        site,
        CmsResult(
          classes: [SortClass(id: 'c', name: '电影')],
        ),
      );
      expect(health.status, 'ok-classes');
      expect(health.ok, isTrue);
    });

    test('既无条目又无分类 → empty', () {
      final health = SourceHealth.fromHome(site, const CmsResult());
      expect(health.status, 'empty');
      expect(health.ok, isFalse);
    });
  });

  group('ConfigProfile.loadError（多仓加载失败状态）', () {
    ConfigProfile profile({String loadError = ''}) => ConfigProfile(
      id: 'p1',
      name: '测试订阅',
      url: 'http://example.com/a.json',
      rawJson: '{}',
      importedAt: DateTime(2026, 12, 6),
      loadError: loadError,
    );

    test('默认无失败', () {
      expect(profile().loadError, isEmpty);
    });

    test('copyWith 可写失败、也可清空', () {
      final failed = profile().copyWith(loadError: '加载失败：404');
      expect(failed.loadError, '加载失败：404');
      expect(failed.copyWith(loadError: '').loadError, isEmpty);
      // copyWith 不动其它字段。
      expect(failed.name, '测试订阅');
      expect(failed.id, 'p1');
    });

    test('toJson/fromJson 往返', () {
      final failed = profile(loadError: '加载失败：超时');
      final restored = ConfigProfile.fromJson(failed.toJson());
      expect(restored.loadError, '加载失败：超时');
      expect(restored.id, 'p1');
      expect(restored.name, '测试订阅');
    });

    test('无失败时 toJson 不写 loadError 键', () {
      expect(profile().toJson().containsKey('loadError'), isFalse);
    });
  });
}
