// B1 安全网补强（v3.4.1）：settings/dialogs.dart（2,212 行 part 文件）
// 高频对话框 smoke。审计点名：十几个对话框除 boss_key_settings 外大多
// 没被 pump 过。它们是 settings 库的私有符号，只能经设置页真实入口点开
// ——这也正是 B3 把 dialogs 独立成库前最需要的回归网：入口→对话框→关闭
// 全链路走通、内容渲染、无异常。
//
// 本文件覆盖：网络代理、弹幕样式、弹幕接口（均在「播放与外观」分页）。
// 未覆盖（需文件选择器/扫码/WebView 通道，靠真机）：备份导出/导入的
// 落盘、网盘扫码登录、DAV 编辑保存。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/services/cms_source.dart';
import 'package:juju/services/jar_spider_service.dart';
import 'package:juju/services/js_spider_service.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/py_spider_service.dart';
import 'package:juju/services/search_service.dart';
import 'package:juju/services/source_service.dart';
import 'package:juju/state/app_state.dart';
import 'package:juju/ui/pages/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in settings smoke: $url');

  @override
  Future<HttpResponseText?> probeText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    int maxBytes = 32 << 10,
    bool skipBinaryMedia = false,
    useDoh = false,
  }) async => null;
}

Future<AppState> _newApp() async {
  final http = _FakeHttp();
  final tokens = <String, String>{};
  final source = SourceService(
    CmsSource(http),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    JarSpiderService(
      driveTokens: () => tokens,
      driveSeed: () => {},
      http: http,
    ),
  );
  return AppState(
    store: await LocalStore.create(),
    http: http,
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-smoke-settings-');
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

  /// 泵设置页并切到「播放与外观」分页（网络/字幕与弹幕都在这一页）。
  Future<void> pumpSettings(WidgetTester tester) async {
    final app = await _newApp();
    await app.acceptEula();
    // 平板宽：四分页条在 390 宽下横向滚动、末项在屏外点不到。
    await tester.binding.setSurfaceSize(const Size(834, 1112));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          // SettingsPage 本身不带 Scaffold（外壳提供），测试里补上，
          // 否则 InkWell 找不到 Material 祖先。
          home: const Scaffold(body: SettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放与外观'));
    await tester.pumpAndSettle();
  }

  Finder verticalScrollable() => find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .first;

  /// 展开折叠分组 → 点行 → 对话框出现；点「取消」关闭。
  Future<void> openAndCloseDialog(
    WidgetTester tester, {
    required String section,
    required String row,
    required String dialogTitle,
  }) async {
    final sectionFinder = find.text(section).first;
    await tester.scrollUntilVisible(
      sectionFinder,
      300,
      scrollable: verticalScrollable(),
    );
    await tester.pumpAndSettle();
    await tester.tap(sectionFinder);
    await tester.pumpAndSettle();

    final rowFinder = find.text(row).first;
    await tester.scrollUntilVisible(
      rowFinder,
      200,
      scrollable: verticalScrollable(),
    );
    await tester.pumpAndSettle();
    await tester.tap(rowFinder);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(dialogTitle),
      ),
      findsWidgets,
    );

    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('取消')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  }

  testWidgets('设置页整页装配：四分页可切换', (tester) async {
    await pumpSettings(tester);
    expect(tester.takeException(), isNull);
    for (final label in ['内容与订阅', '播放与外观', '网盘与数据', '安全与关于']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('安全与关于'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('检查更新'), findsWidgets);
  });

  testWidgets('dialogs smoke：网络代理对话框打开/取消', (tester) async {
    await pumpSettings(tester);
    await openAndCloseDialog(
      tester,
      section: '网络',
      row: '网络代理',
      dialogTitle: '网络代理',
    );
  });

  testWidgets('dialogs smoke：弹幕样式对话框打开/取消', (tester) async {
    await pumpSettings(tester);
    await openAndCloseDialog(
      tester,
      section: '字幕与弹幕',
      row: '弹幕样式',
      dialogTitle: '弹幕样式',
    );
  });

  testWidgets('dialogs smoke：弹幕接口对话框打开/取消', (tester) async {
    await pumpSettings(tester);
    await openAndCloseDialog(
      tester,
      section: '字幕与弹幕',
      row: '弹幕接口',
      dialogTitle: '弹幕接口',
    );
  });
}
