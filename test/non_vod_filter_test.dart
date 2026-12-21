import 'package:flutter_test/flutter_test.dart';
import 'package:juju/services/config_parser.dart';

void main() {
  group('ConfigParser.isNonVodSite', () {
    test('直播类 api 被过滤', () {
      for (final api in [
        'csp_Alllive',
        'csp_AllLive',
        'csp_JustLive',
        'csp_LiveLm',
        'csp_KsLive',
        'csp_LiveGzGuard',
        'csp_DouYu',
        './lib/lf_live_min.js',
      ]) {
        expect(
          ConfigParser.isNonVodSite(api: api, name: '测试'),
          isTrue,
          reason: api,
        );
      }
    });

    test('音乐 / 有声类 api 被过滤', () {
      for (final api in [
        'csp_Music',
        'csp_Kugou',
        'csp_Buguyy',
        'csp_MusicAi',
        'csp_YueTing',
        'csp_TingBook',
      ]) {
        expect(
          ConfigParser.isNonVodSite(api: api, name: '测试'),
          isTrue,
          reason: api,
        );
      }
    });

    test('网盘 / 云盘 / 推送 / 应用市场类 api 被过滤', () {
      for (final api in [
        'csp_Duopan',
        'csp_PanSearch',
        'csp_MIPanSo',
        'csp_AList',
        'csp_WebDAV',
        'csp_Push',
        'csp_PushGuard',
        'csp_Market',
        'csp_FishConfig',
        'csp_Wallpaper',
      ]) {
        expect(
          ConfigParser.isNonVodSite(api: api, name: '测试'),
          isTrue,
          reason: api,
        );
      }
    });

    test('体育 / 央视类被过滤', () {
      expect(ConfigParser.isNonVodSite(api: 'csp_Kanqiu', name: '看球'), isTrue);
      expect(ConfigParser.isNonVodSite(api: 'csp_CCTV', name: '央视'), isTrue);
      expect(ConfigParser.isNonVodSite(api: 'py_cctv', name: '央视'), isTrue);
      expect(ConfigParser.isNonVodSite(api: 'py_qie', name: '切'), isTrue);
    });

    test('名称关键词被过滤', () {
      for (final name in ['高清直播', '音乐台', '我的网盘', '有声书', '壁纸精选']) {
        expect(
          ConfigParser.isNonVodSite(api: 'csp_X', name: name),
          isTrue,
          reason: name,
        );
      }
    });

    test('点播站保留：CMS / drpy / js / py 通用蜘蛛与磁力站', () {
      for (final (api, name) in [
        ('http://a/api.php', 'A 站'),
        ('csp_Bili', '哔哩'),
        ('csp_Emby', 'Emby'),
        ('csp_Xb6v', '新视觉'),
        ('drpy2', '影视'),
        ('py_文才影视', '文才影视'),
        ('csp_AppYs', '影视点播'),
        ('csp_Cms', '电视┃点播'),
      ]) {
        expect(
          ConfigParser.isNonVodSite(api: api, name: name),
          isFalse,
          reason: '$api / $name',
        );
      }
    });

    test('本地托管脚本保留：local_js/local_py 路径不被 local 片段误杀', () {
      expect(
        ConfigParser.isNonVodSite(
          api: 'file:///data/support/local_js/abc_123.js',
          name: '自建脚本',
        ),
        isFalse,
      );
      expect(
        ConfigParser.isNonVodSite(
          api: 'file:///data/support/local_py/abc_123.py',
          name: '自建脚本',
        ),
        isFalse,
      );
      // 站名关键词仍生效：名含「直播」的本地脚本照样过滤。
      expect(
        ConfigParser.isNonVodSite(
          api: 'file:///data/support/local_js/abc_123.js',
          name: 'XX直播',
        ),
        isTrue,
      );
    });

    test('「电视」不是过滤词：电视点播站保留', () {
      expect(
        ConfigParser.isNonVodSite(api: 'http://a/api.php', name: '电视┃点播'),
        isFalse,
      );
    });
  });

  group('ConfigParser.parse 非点播过滤', () {
    test('非点播站跳过：直播站以 LIVE、其余以 NON_VOD，可搜索点播站保留', () {
      const json = '''
      {
        "sites": [
          {"key": "vod", "name": "点播站", "type": 0, "api": "http://a/api.php", "searchable": 1},
          {"key": "live", "name": "直播台", "type": 1, "api": "csp_Alllive"},
          {"key": "music", "name": "音乐", "type": 1, "api": "csp_Music"},
          {"key": "pan", "name": "网盘搜索", "type": 1, "api": "csp_Duopan"},
          {"key": "magnet", "name": "磁力站", "type": 1, "api": "csp_Xb6v", "searchable": 1}
        ]
      }
      ''';
      final parsed = ConfigParser.parse(json);
      final keys = parsed.config.sites.map((s) => s.key).toList();
      expect(keys, containsAll(['vod', 'magnet']));
      expect(keys, isNot(contains('live')));
      expect(keys, isNot(contains('music')));
      expect(keys, isNot(contains('pan')));
      // v3.0.7：直播站先判 isLiveSite，报告 reason 是 LIVE 而不是 NON_VOD。
      final skippedLive = parsed.report.items
          .where((i) => i.status == 'SKIP' && i.reason == 'LIVE')
          .map((i) => i.key)
          .toList();
      expect(skippedLive, ['live']);
      final skippedNonVod = parsed.report.items
          .where((i) => i.status == 'SKIP' && i.reason == 'NON_VOD')
          .map((i) => i.key)
          .toList();
      expect(skippedNonVod, containsAll(['music', 'pan']));
    });
  });
}
