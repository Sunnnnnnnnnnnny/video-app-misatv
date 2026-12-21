import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/core/theme/apple_tokens.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/shell/app_shell.dart';
import 'package:juju/ui/widgets/accordion_row.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in a11y test: $url');

  @override
  Future<HttpResponseText?> probeText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    int maxBytes = 32 << 10,
    bool skipBinaryMedia = false,
    bool useDoh = false,
  }) async => null;
}

Future<AppState> _newApp() async {
  final tokens = <String, String>{};
  final source = SourceService(
    CmsSource(_FakeHttp()),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    JarSpiderService(
      driveTokens: () => tokens,
      driveSeed: () => {},
      http: _FakeHttp(),
    ),
  );
  return AppState(
    store: await LocalStore.create(),
    http: _FakeHttp(),
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
}

/// Apple Native Experience 检查单（2026-12-06，见
/// workspace/goals/misatv-fork/hidden_files/apple-style-audit-2026-12-06.md）
/// 的实现层自查：热区、语义、焦点、减弱动效 / 减弱透明度、Dynamic Type。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-a11y-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => supportDir.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    if (await supportDir.exists()) {
      await supportDir.delete(recursive: true);
    }
  });

  Future<void> pumpPhoneShell(
    WidgetTester tester,
    AppState app, {
    bool disableAnimations = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: MediaQuery(
            // 注意：这里显式给了 MediaQueryData（模拟刘海屏的 padding），
            // 它会盖住 WidgetsApp 从平台读到的那份；减弱动效也要从这里传，
            // 否则 AppShell 里的 MediaQuery.disableAnimationsOf 读不到。
            data: MediaQueryData(
              size: const Size(390, 844),
              padding: const EdgeInsets.only(top: 47, bottom: 34),
              disableAnimations: disableAnimations,
            ),
            child: const AppShell(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget accordion({bool expanded = false, Widget? body}) => MaterialApp(
    theme: ThemeData.light(useMaterial3: true),
    home: Scaffold(
      body: AccordionRow(
        title: '老刘备 · 电视',
        subtitleLines: const ['源：老刘备（13 个订阅） / 站点：电视 · 197 个可用'],
        expanded: expanded,
        onTap: () {},
        body: body,
      ),
    ),
  );

  testWidgets('手风琴头热区 ≥44pt，且是语义按钮并暴露展开态', (tester) async {
    await tester.pumpWidget(accordion());
    await tester.pumpAndSettle();

    final row = find.byType(AccordionRow);
    expect(row, findsOneWidget);
    expect(tester.getSize(row).height, greaterThanOrEqualTo(44));

    // 注意：不能用 getSemantics(find.byType(AccordionRow))——AccordionRow
    // 外层包了 Opacity（没有语义节点），find 会一路走到祖先节点。
    // 直接找 AccordionRow 自己的 Semantics 控件（button: true 的那个）。
    Finder accordionSemantics() => find.byWidgetPredicate(
      (w) => w is Semantics && (w.properties.button ?? false),
    );
    final semantics = tester.getSemantics(accordionSemantics());
    expect(semantics.flagsCollection.isButton, isTrue);
    expect(semantics.flagsCollection.isExpanded.toBoolOrNull(), isFalse);

    await tester.pumpWidget(accordion(expanded: true, body: const Text('站')));
    await tester.pumpAndSettle();
    expect(
      tester
          .getSemantics(accordionSemantics())
          .flagsCollection
          .isExpanded
          .toBoolOrNull(),
      isTrue,
    );

    final inkWell = tester.widget<InkWell>(
      find.descendant(of: row, matching: find.byType(InkWell)).first,
    );
    expect(inkWell.canRequestFocus, isTrue);
    expect(inkWell.focusColor, AppleTokens.focusHighlight(Brightness.light));
  });

  testWidgets('Dynamic Type 放到 2 倍字号不断版', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: accordion(expanded: true, body: const Text('站')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 字号放大后行高跟着长，不裁切。
    expect(tester.getSize(find.byType(AccordionRow)).height, greaterThan(44));
  });

  testWidgets('类型 chip 的点击热区 ≥44px', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    final chip = find.byType(ChoiceChip).first;
    expect(chip, findsOneWidget);
    // ChoiceChip 的视觉约 32px，但 materialTapTargetSize 默认 padded，
    // 渲染尺寸按 kMinInteractiveDimension（48）兜底。
    expect(tester.getSize(chip).height, greaterThanOrEqualTo(44));
  });

  testWidgets('搜索栏点击热区 ≥44px', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    final field = find.byType(TextField).first;
    expect(field, findsOneWidget);
    expect(tester.getSize(field).height, greaterThanOrEqualTo(44));
  });

  testWidgets('减弱动效开着时底栏去掉毛玻璃模糊，变实色', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app, disableAnimations: true);

    // Flutter 不暴露系统的减弱透明度开关，用同一组减弱视觉效果信号兜底。
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('减弱动效关着时底栏保留毛玻璃模糊', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpPhoneShell(tester, app);

    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  test('警告文字颜色：浅色深橙过 4.5:1，深色亮橙', () {
    expect(AppleTokens.warningText(Brightness.light), const Color(0xFFA85400));
    expect(AppleTokens.warningText(Brightness.dark), const Color(0xFFFF9F0A));
    // 次要文字与强调蓝保持苹果原值，不擅自加深（已知偏差）。
    expect(AppleTokens.secondaryLight, const Color(0xFF8E8E93));
    expect(AppleTokens.accentLight, const Color(0xFF007AFF));
  });
}
