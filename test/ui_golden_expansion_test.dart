// B1 安全网补强（v3.4.1）：golden 试点扩围。
//
// v3.4.0 已有 6 组 material 迁移基线（material_migration_golden_test，
// 手搭场景）。本文件扩到真实业务 widget：海报卡网格、Apple 分组列表、
// 追片分段条+空状态、玻璃面板+音量 HUD、睡眠定时弹层（浅/深各一）。
// 每张图浅色在上、深色在下（弹层除外，整屏一张）。
//
// 与既有机制一致：golden 对平台字体渲染敏感，CI 在 Windows 跑
// flutter test、基准图在 Linux 本地生成，故 CI 环境跳过、本地作回归
// 防线。本地更新基准：
//   flutter test --update-goldens test/ui_golden_expansion_test.dart
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/theme/app_theme.dart';
import 'package:juju/core/theme/apple_tokens.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/player/sleep_timer.dart';
import 'package:juju/ui/widgets/apple_widgets.dart';
import 'package:juju/ui/widgets/empty_state.dart';
import 'package:juju/ui/widgets/glass.dart';
import 'package:juju/ui/widgets/library_tabs.dart';
import 'package:juju/ui/widgets/poster_card.dart';
import 'package:juju/ui/widgets/sleep_timer_sheet.dart';
import 'package:juju/ui/widgets/volume_hud.dart';

final bool _skipOnCi = Platform.environment['CI'] == 'true';

const _seed = Color(0xFF007AFF);

Widget _bothBrightness(Widget Function(Brightness) scene) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.build(_seed, Brightness.light),
    home: Column(
      children: [
        Expanded(
          child: Theme(
            data: AppTheme.build(_seed, Brightness.light),
            child: scene(Brightness.light),
          ),
        ),
        Expanded(
          child: Theme(
            data: AppTheme.build(_seed, Brightness.dark),
            child: scene(Brightness.dark),
          ),
        ),
      ],
    ),
  );
}

Future<void> _pumpScene(
  WidgetTester tester,
  Widget Function(Brightness) scene,
) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_bothBrightness(scene));
  await tester.pumpAndSettle();
}

void main() {
  group('B1 golden 扩围（真实 widget）', () {
    testWidgets('海报卡网格（无图占位/年份/备注/徽标）', (tester) async {
      await _pumpScene(
        tester,
        (b) => Scaffold(
          backgroundColor: AppleTokens.groupedBackground(b),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in const [
                  VodItem(
                    id: '1',
                    name: '冒烟测试剧',
                    year: '2026',
                    remarks: '更新至第2集',
                  ),
                  VodItem(id: '2', name: '另一部电影', year: '2025', remarks: 'HD'),
                  VodItem(id: '3', name: '综艺节目', remarks: '第3期'),
                ])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: SizedBox(
                        height: 240,
                        child: PosterCard(
                          item: item,
                          badge: item.id == '1' ? '有更新' : '',
                          onTap: () {},
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/ui_poster_grid.png'),
      );
      // PosterImage 封面解析留 120ms 延迟 Timer，推进时钟排空，
      // 否则测试结束报 Timer still pending（同 smoke_widgets 处理）。
      await tester.pump(const Duration(milliseconds: 200));
    }, skip: _skipOnCi);

    testWidgets('Apple 分组列表（真实 AppleGroup/Row）', (tester) async {
      await _pumpScene(
        tester,
        (b) => Scaffold(
          backgroundColor: AppleTokens.groupedBackground(b),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const AppleSectionHeader('订阅'),
              AppleGroup(
                children: [
                  AppleGroupRow(
                    icon: Icons.subscriptions_outlined,
                    title: '订阅与站点',
                    subtitle: '14 个内置源',
                    showChevron: true,
                    onTap: () {},
                  ),
                  AppleGroupRow(
                    icon: Icons.cloud_outlined,
                    title: '网盘账户',
                    value: '夸克',
                    showChevron: true,
                    onTap: () {},
                  ),
                  AppleGroupRow(
                    icon: Icons.update_outlined,
                    title: '启动时检查更新',
                    trailing: Switch(value: true, onChanged: (_) {}),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/ui_apple_group.png'),
      );
    }, skip: _skipOnCi);

    testWidgets('追片分段条 + 收藏空状态', (tester) async {
      await _pumpScene(
        tester,
        (b) => Scaffold(
          backgroundColor: AppleTokens.groupedBackground(b),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: LibrarySegmentedTabs(
                  value: LibraryTab.favorites,
                  counts: const {
                    LibraryTab.history: 3,
                    LibraryTab.favorites: 12,
                  },
                  onChanged: (_) {},
                ),
              ),
              const Expanded(
                child: EmptyState(
                  icon: Icons.favorite_border_rounded,
                  title: '还没有收藏',
                  message: '在详情页点击心形按钮，把想看的留在这里',
                ),
              ),
            ],
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/ui_library_tabs_empty.png'),
      );
    }, skip: _skipOnCi);

    testWidgets('玻璃面板 + 音量 HUD', (tester) async {
      await _pumpScene(
        tester,
        (b) => Scaffold(
          backgroundColor: AppleTokens.groupedBackground(b),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const GlassPanel(
                  child: SectionHeader(title: '继续观看', subtitle: '最近播放'),
                ),
                const SizedBox(height: 24),
                const VolumeHud(volume: 0.65, visible: true),
              ],
            ),
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/ui_glass_volume.png'),
      );
    }, skip: _skipOnCi);

    for (final brightness in Brightness.values) {
      testWidgets('睡眠定时弹层（${brightness.name}）', (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.build(_seed, brightness),
            home: Builder(
              builder: (context) => Scaffold(
                backgroundColor: AppleTokens.groupedBackground(brightness),
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showSleepTimerSheet(
                      context: context,
                      current: SleepTimerState.off,
                    ),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/ui_sleep_sheet_${brightness.name}.png'),
        );
      }, skip: _skipOnCi);
    }
  });
}
