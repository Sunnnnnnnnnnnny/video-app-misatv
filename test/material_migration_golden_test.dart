// #88 material_ui 迁移的视觉零变化基线（v3.4.0，2026-12-21 审计批 0）。
//
// 迁移前在旧 `package:flutter/material.dart` 下生成基准图，迁移后同测试比对，
// 专打审计报告点名的风险面：弹窗/底栏遮罩（material_ui 1.12 默认 54%→32%，
// 靠 app_theme 钉回 black54）、TabBar 指示器、Switch、搜索框、分组列表、毛玻璃底栏色。
// 以后每次 material_ui 升级、每次上游合并都应重跑本测试。
//
// golden 对平台字体渲染敏感，CI 在 Windows 跑 flutter test、基准图在 Linux 生成，
// 故 CI 环境跳过；本地更新基准：flutter test --update-goldens test/material_migration_golden_test.dart
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/theme/app_theme.dart';
import 'package:juju/core/theme/apple_tokens.dart';

final bool _skipOnCi = Platform.environment['CI'] == 'true';

const _seed = Color(0xFF007AFF);

/// 同一场景浅色在上、深色在下，一张图覆盖双色。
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
  group('material 迁移视觉基线', () {
    testWidgets('设置分组列表', (tester) async {
      await _pumpScene(
        tester,
        (b) => Scaffold(
          backgroundColor: AppleTokens.groupedBackground(b),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                decoration: BoxDecoration(
                  color: AppleTokens.card(b),
                  borderRadius: BorderRadius.circular(AppleTokens.radiusGroup),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.subscriptions_outlined),
                        title: const Text('订阅与站点'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {},
                      ),
                      const Divider(height: 1, indent: 56),
                      ListTile(
                        leading: const Icon(Icons.cloud_outlined),
                        title: const Text('网盘账户'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {},
                      ),
                      const Divider(height: 1, indent: 56),
                      SwitchListTile(
                        title: const Text('启动时检查更新'),
                        value: true,
                        onChanged: (_) {},
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/material_grouped_list.png'),
      );
    }, skip: _skipOnCi);

    testWidgets('毛玻璃底栏色与 tab 图标', (tester) async {
      await _pumpScene(
        tester,
        (b) => Scaffold(
          backgroundColor: AppleTokens.groupedBackground(b),
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              height: 64,
              color: AppleTokens.navBar(b),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Icon(Icons.search, color: AppleTokens.accent(b)),
                  Icon(
                    Icons.favorite_border,
                    color: AppleTokens.secondaryText(b),
                  ),
                  Icon(
                    Icons.settings_outlined,
                    color: AppleTokens.secondaryText(b),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/material_nav_bar.png'),
      );
    }, skip: _skipOnCi);

    testWidgets('搜索框与 Switch', (tester) async {
      await _pumpScene(
        tester,
        (b) => Scaffold(
          backgroundColor: AppleTokens.groupedBackground(b),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: '搜索剧集、电影、综艺',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: AppleTokens.searchField(b),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Switch(value: true, onChanged: (_) {}),
                    const SizedBox(width: 16),
                    Switch(value: false, onChanged: (_) {}),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/material_search_switch.png'),
      );
    }, skip: _skipOnCi);

    testWidgets('TabBar 指示器', (tester) async {
      await _pumpScene(
        tester,
        (b) => DefaultTabController(
          length: 3,
          child: Scaffold(
            backgroundColor: AppleTokens.card(b),
            body: const Column(
              children: [
                TabBar(
                  tabs: [
                    Tab(text: '剧集'),
                    Tab(text: '电影'),
                    Tab(text: '综艺'),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/material_tab_bar.png'),
      );
    }, skip: _skipOnCi);

    testWidgets('AlertDialog 遮罩', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(_seed, Brightness.light),
          home: Builder(
            builder: (context) => Scaffold(
              backgroundColor: AppleTokens.groupedBackground(Brightness.light),
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('删除订阅'),
                      content: const Text('删除后需要重新导入，确定吗？'),
                      actions: [
                        TextButton(onPressed: () {}, child: const Text('取消')),
                        TextButton(onPressed: () {}, child: const Text('删除')),
                      ],
                    ),
                  ),
                  child: const Text('打开弹窗'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/material_dialog_barrier.png'),
      );
    }, skip: _skipOnCi);

    testWidgets('modal bottom sheet 遮罩与拖拽柄', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(_seed, Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              backgroundColor: AppleTokens.groupedBackground(Brightness.dark),
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    showDragHandle: true,
                    builder: (_) => const SizedBox(
                      height: 220,
                      child: Center(child: Text('字幕菜单')),
                    ),
                  ),
                  child: const Text('打开底栏'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开底栏'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/material_bottom_sheet_barrier.png'),
      );
    }, skip: _skipOnCi);
  });
}
