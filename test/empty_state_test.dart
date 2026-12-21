import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/ui/widgets/empty_state.dart';

/// v3.0.4：EmptyState 在矮屏下自适应（v3.0.3 遗留：横屏手机高约 390px 时
/// 搜索页无数据态溢出）。修在 EmptyState 本身，所有用法一起受益：
/// 可用高度不足 200px 时自动用紧凑样式，再矮就内部滚动，保证任何高度
/// 都不溢出；高度够时观感与原来一样。
/// 实现注意：不能用 LayoutBuilder 测可用高度——EmptyState 常是
/// SliverFillRemaining 的直接子级，而它布局时会向子级查询内在高度，
/// LayoutBuilder 在 debug 下会因此抛异常；改成布局后量一次约束高度。
void main() {
  testWidgets('75px 高的盒子里放完整空状态不溢出，且自动紧凑', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 75,
            child: EmptyState(
              icon: Icons.search_off_rounded,
              title: '没有找到内容',
              message: '换一个站点或分类看看',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 紧凑样式：图标 24（完整是 30）。
    final icon = tester.widget<Icon>(find.byType(Icon).first);
    expect(icon.size, 24);
    // 内容在框内滚动而不是溢出：能找到滚动区。
    expect(find.byType(SingleChildScrollView), findsOneWidget);
  });

  testWidgets('SliverFillRemaining 剩余 75px 时不溢出（横屏 390×360 复现）', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 285)),
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.movie_filter_outlined,
                  title: '这个站点暂时没有内容',
                  message: '换一个站点或分类看看',
                  action: FilledButton.tonalIcon(
                    onPressed: () {},
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重试'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('高度够时用完整样式（64 图标、48 上下 padding）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: EmptyState(
              icon: Icons.search_off_rounded,
              title: '没有找到内容',
              message: '换一个站点或分类看看',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final icon = tester.widget<Icon>(find.byType(Icon).first);
    expect(icon.size, 30);
    final iconBox = tester.getSize(
      find.ancestor(
        of: find.byIcon(Icons.search_off_rounded),
        matching: find.byType(Container),
      ),
    );
    expect(iconBox, const Size(64, 64));
  });
}
