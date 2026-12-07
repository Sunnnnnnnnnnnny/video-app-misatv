import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/source_health.dart';
import 'package:juju/models/vod.dart';

void main() {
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
