import 'package:flutter_test/flutter_test.dart';
import 'package:kniephos/models/site_config.dart';
import 'package:kniephos/models/vod.dart';
import 'package:kniephos/services/player/player_window_session.dart';

void main() {
  test('点播独立窗口载荷往返保留详情、线路、选集与首播地址', () {
    const detail = VodDetail(
      id: 'v1',
      name: '示例影片',
      pic: 'http://img/p.jpg',
      flags: ['线路一', '线路二'],
      episodes: {
        '线路一': [
          Episode(name: '第1集', url: 'http://a/1.m3u8'),
          Episode(name: '第2集', url: 'http://a/2.m3u8'),
        ],
      },
      sourceKey: 's1',
    );
    const site = SourceBean(key: 's1', name: '示例源', type: 1, api: 'http://api');
    final payload = PlayerWindowPayload.vod(
      VodWindowSession(
        detail: detail,
        site: site,
        flag: '线路一',
        episodeIndex: 1,
        episodes: detail.episodeList('线路一'),
        initialPlay: const PlayResult(
          url: 'http://127.0.0.1:9978/play?url=x',
          flag: '线路一',
          headers: {'Referer': 'http://a/'},
        ),
        startPositionMs: 1234,
        ephemeral: true,
        loadFullDetail: true,
      ),
    );

    final decoded = PlayerWindowPayload.decode(payload.encode());
    expect(decoded, isNotNull);
    expect(decoded!.kind, 'vod');
    final vod = decoded.vod!;
    expect(vod.detail.name, '示例影片');
    expect(vod.detail.flags, ['线路一', '线路二']);
    expect(vod.detail.episodes['线路一']!.length, 2);
    expect(vod.detail.episodes['线路一']![1].name, '第2集');
    expect(vod.site.api, 'http://api');
    expect(vod.site.type, 1);
    expect(vod.flag, '线路一');
    expect(vod.episodeIndex, 1);
    expect(vod.episodes.length, 2);
    expect(vod.initialPlay!.url, 'http://127.0.0.1:9978/play?url=x');
    expect(vod.initialPlay!.headers['Referer'], 'http://a/');
    expect(vod.startPositionMs, 1234);
    expect(vod.ephemeral, isTrue);
    expect(vod.loadFullDetail, isTrue);
  });

  test('窗口参数里的载荷路径：必须解掉 misa-player: 前缀', () {
    // 子窗口是 `multi_window <id> <argument>` 重跑同一入口的，参数带前缀；
    // 不解前缀就会拿它当文件路径，子窗口只会显示「播放会话已失效」。
    expect(
      standalonePlayerPayloadPath(
        'misa-player:E:\\data\\player-windows\\session-1.json',
      ),
      r'E:\data\player-windows\session-1.json',
    );
    expect(
      standalonePlayerPayloadPath('  misa-player:C:/tmp/s.json  '),
      'C:/tmp/s.json',
    );
    expect(standalonePlayerPayloadPath(null), isNull);
    expect(standalonePlayerPayloadPath(''), isNull);
    expect(standalonePlayerPayloadPath('misa-player:   '), isNull);
    expect(
      standalonePlayerPayloadPath(r'C:\Users\x\session.json'),
      isNull,
      reason: '主窗口没有前缀参数，不能误判成子窗口',
    );
  });
}
