import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juju/services/danmaku/danmaku_models.dart';
import 'package:juju/services/danmaku/danmaku_service.dart';
import 'package:juju/services/danmaku/danmaku_settings.dart';
import 'package:juju/ui/pages/player/danmaku_search_dialog.dart';

void main() {
  testWidgets('手动搜索：搜作品 → 选集 → 取到弹幕才返回选择', (tester) async {
    final settings = DanmakuSettings.defaults().copyWith(
      endpoints: const [DanmakuEndpoint(name: '甲', url: 'https://ok.test')],
    );
    final service = DanmakuService(
      settingsJson: () => {'danmaku': settings.toJsonString()},
      client: MockClient((req) async {
        final data = switch (req.url.path) {
          '/api/v2/search/anime' => {
            'animes': [
              {'animeId': 1, 'bangumiId': 101, 'animeTitle': '影'},
            ],
          },
          '/api/v2/bangumi/101' => {
            'bangumi': {
              'episodes': [
                {'episodeId': 11, 'episodeNumber': '1'},
                {'episodeId': 22, 'episodeNumber': '2'},
              ],
            },
          },
          '/api/v2/comment/22' => {
            'comments': [
              {'p': '1,1,16777215', 'm': '选中的弹幕'},
            ],
          },
          _ => throw StateError('请求了其他条目：${req.url}'),
        };
        return http.Response(
          jsonEncode(data),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(service.close);

    DanmakuSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selection = await showDialog<DanmakuSelection>(
                  context: context,
                  builder: (_) => DanmakuSearchDialog(
                    service: service,
                    keyword: '影',
                    episode: '2',
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    // 作品列表（标题 + 来源副标题），点进去看剧集。
    expect(find.text('影'), findsWidgets);
    await tester.tap(find.widgetWithText(ListTile, '影'));
    await tester.pumpAndSettle();

    expect(find.text('第1集'), findsOneWidget);
    expect(find.text('第2集'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, '第2集'));
    await tester.pumpAndSettle();

    expect(selection?.candidate.episodeId, 22);
    expect(selection?.items.single.text, '选中的弹幕');
  });
}
