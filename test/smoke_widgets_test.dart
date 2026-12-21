// B1 安全网补强（v3.4.1）：ui/widgets 未触达区的 smoke widget test。
//
// 审计口径 ui/widgets 仅 36% 被 test 直接 import。本文件挑关键且可测的
// 纯展示/受控组件：Apple 分组行、追片分段条、音量 HUD、睡眠定时弹层、
// 海报卡、玻璃面板、播放器按键提示、移动站点对话框。
// 测不了的（不在本文件硬凑）：drive_web_login_dialog / hyms_captcha_dialog /
// web_sniffer / xunlei_* / uc_tv_login_dialog 等依赖 InAppWebView 平台视图，
// widget test 环境无平台实现，靠真机清单；import_sheet 依赖文件选择器通道。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/player/sleep_timer.dart';
import 'package:juju/ui/widgets/apple_widgets.dart';
import 'package:juju/ui/widgets/glass.dart';
import 'package:juju/ui/widgets/library_tabs.dart';
import 'package:juju/ui/widgets/name_input_dialog.dart';
import 'package:juju/ui/widgets/player_key_help.dart';
import 'package:juju/ui/widgets/poster_card.dart';
import 'package:juju/ui/widgets/sleep_timer_sheet.dart';
import 'package:juju/ui/widgets/volume_hud.dart';

Widget _host(Widget child, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: ThemeData(brightness: brightness, useMaterial3: true),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  testWidgets('AppleGroup/AppleGroupRow/ApplePill 渲染与点按', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppleSectionHeader('订阅'),
            AppleGroup(
              children: [
                AppleGroupRow(
                  icon: Icons.subscriptions_outlined,
                  title: '订阅与站点',
                  subtitle: '14 个内置源',
                  onTap: () => taps++,
                ),
                const AppleGroupRow(title: '网盘账户', value: '夸克'),
              ],
            ),
            ApplePill(label: '全部', onTap: () => taps++),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('订阅与站点'), findsOneWidget);
    expect(find.text('夸克'), findsOneWidget);
    await tester.tap(find.text('订阅与站点'));
    await tester.tap(find.text('全部'));
    expect(taps, 2);
  });

  testWidgets('LibrarySegmentedTabs：在追/收藏切换回调与计数', (tester) async {
    LibraryTab? picked;
    await tester.pumpWidget(
      _host(
        LibrarySegmentedTabs(
          value: LibraryTab.history,
          counts: const {LibraryTab.history: 3, LibraryTab.favorites: 0},
          onChanged: (t) => picked = t,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('在追'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.text('收藏'));
    expect(picked, LibraryTab.favorites);
  });

  testWidgets('VolumeHud：静音/半量/满量图标与百分比，隐藏时透明', (tester) async {
    for (final (volume, icon, label) in [
      (0.0, Icons.volume_off_rounded, '0%'),
      (0.3, Icons.volume_down_rounded, '30%'),
      (1.0, Icons.volume_up_rounded, '100%'),
    ]) {
      await tester.pumpWidget(_host(VolumeHud(volume: volume, visible: true)));
      await tester.pumpAndSettle();
      expect(find.byIcon(icon), findsOneWidget, reason: 'volume=$volume');
      expect(find.text(label), findsOneWidget);
    }
    await tester.pumpWidget(
      _host(const VolumeHud(volume: 0.5, visible: false)),
    );
    await tester.pumpAndSettle();
    final opacity = tester.widget<AnimatedOpacity>(
      find.byType(AnimatedOpacity),
    );
    expect(opacity.opacity, 0);
  });

  testWidgets('SleepTimerSheet：选预设时长回传 choice', (tester) async {
    SleepTimerChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showSleepTimerSheet(
                  context: context,
                  current: SleepTimerState.off,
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
    expect(find.text('睡眠定时'), findsOneWidget);
    await tester.tap(find.text('30 分钟'));
    await tester.pumpAndSettle();
    expect(result?.duration, const Duration(minutes: 30));
  });

  testWidgets('SleepTimerSheet：已启用时可关闭', (tester) async {
    SleepTimerChoice? result;
    const now = 1000000;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showSleepTimerSheet(
                  context: context,
                  current: const SleepTimerState(
                    mode: SleepTimerMode.duration,
                    deadlineMs: now + 10 * 60 * 1000,
                    totalMs: 30 * 60 * 1000,
                  ),
                  nowMs: now,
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
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(result?.cancel, isTrue);
  });

  testWidgets('PosterCard：无图占位+年份/备注/徽标，点按回调', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 140,
          height: 260,
          child: PosterCard(
            item: const VodItem(
              id: '1',
              name: '冒烟测试剧',
              year: '2026',
              remarks: '更新至第2集',
            ),
            badge: '有更新',
            onTap: () => taps++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('冒烟测试剧'), findsWidgets);
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('有更新'), findsOneWidget);
    await tester.tap(find.byType(PosterCard));
    expect(taps, 1);
    // PosterImage 封面解析留 120ms 延迟 Timer，推进时钟排空。
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('GlassPanel/SectionHeader 浅深双色渲染', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        _host(
          const GlassPanel(
            child: SectionHeader(title: '继续观看', subtitle: '最近播放'),
          ),
          brightness: brightness,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('继续观看'), findsOneWidget);
    }
  });

  testWidgets('showPlayerKeyHelp：点播按键表打开与关闭', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showPlayerKeyHelp(context, live: false),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('播放器按键'), findsOneWidget);
    expect(find.text('播放 / 暂停'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('播放器按键'), findsNothing);
  });

  testWidgets('showMoveSitesTargetDialog：选目标订阅回传 id', (tester) async {
    String? result;
    final profiles = [
      ConfigProfile(
        id: 'p1',
        name: '源A',
        url: 'https://p1.example/config.json',
        rawJson: '{}',
        importedAt: DateTime(2026),
      ),
      ConfigProfile(
        id: 'p2',
        name: '源B',
        url: 'https://p2.example/config.json',
        rawJson: '{}',
        importedAt: DateTime(2026),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showMoveSitesTargetDialog(
                  context,
                  profiles: profiles,
                  count: 2,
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
    expect(find.text('移动站点'), findsOneWidget);
    expect(find.textContaining('2 个站点'), findsOneWidget);
    // 默认选中第一个订阅，直接确认回传 p1（按钮文案以实际 UI 为准，
    // 找不到确定类按钮时退回点对话框外取消——但 smoke 必须有确定路径）。
    final confirm = find.text('移动');
    if (confirm.evaluate().isNotEmpty) {
      await tester.tap(confirm.last);
    } else {
      await tester.tap(find.text('确定'));
    }
    await tester.pumpAndSettle();
    expect(result, 'p1');
  });
}
