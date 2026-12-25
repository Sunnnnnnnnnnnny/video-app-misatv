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
          // startDragging 内部先问 isFullScreen，maximize 前问
          // isMaximized：bool 方法一律回 false，null 会 TypeError。
          return call.method.startsWith('is') ? false : null;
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
      expect(find.byIcon(Icons.remove_rounded), findsNothing);
      expect(find.byIcon(Icons.close_rounded), findsNothing);
      return;
    }
    // _CaptionButton 自带悬停标签（无 Tooltip widget），按图标找。
    expect(find.byIcon(Icons.remove_rounded), findsOneWidget);
    expect(find.byIcon(Icons.crop_square_rounded), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    await tester.drag(find.text('多端同步'), const Offset(40, 0));
    await tester.pump();
    expect(calls, contains('startDragging'));
    await tester.tap(find.byIcon(Icons.remove_rounded));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.crop_square_rounded));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.close_rounded));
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
    expect(find.byIcon(Icons.remove_rounded), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.text('多端同步'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
