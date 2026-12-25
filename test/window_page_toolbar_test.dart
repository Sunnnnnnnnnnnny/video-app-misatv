import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/platform/window_service.dart';
import 'package:juju/ui/widgets/app_title_bar.dart';
import 'package:material_ui/material_ui.dart';

/// 上游 9b9bd21/cd5a11d checkBar 的流光适配：二级页顶栏在 Windows
/// 自绘 chrome 时带三按钮且可拖拽；非 Windows 返回原样 AppBar。
/// hasCustomWindowChrome 由真实宿主决定（CI Windows 为 true，
/// 本机 Linux 为 false），两种口径都断言。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  final calls = <String>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return call.method == 'isMaximized' ? false : null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('二级页顶栏窗口控制', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: windowPageToolbar(title: const Text('多端同步')),
          body: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pump();
    if (!hasCustomWindowChrome) {
      expect(find.byTooltip('最小化'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);
      return;
    }
    expect(find.byTooltip('最小化'), findsOneWidget);
    expect(find.byTooltip('最大化'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);
    await tester.drag(find.text('多端同步'), const Offset(40, 0));
    await tester.pump();
    expect(calls, contains('startDragging'));
    await tester.tap(find.byTooltip('最小化'));
    await tester.pump();
    await tester.tap(find.byTooltip('最大化'));
    await tester.pump();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    expect(calls, containsAll(['minimize', 'maximize', 'close']));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('安卓二级页顶栏无窗口按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: windowPageToolbar(title: const Text('多端同步')),
          body: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pump();
    expect(find.byTooltip('最小化'), findsNothing);
    expect(find.byTooltip('关闭'), findsNothing);
    expect(find.text('多端同步'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
