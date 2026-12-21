import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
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
  }) async => throw Exception('no network in action-buttons test: $url');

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

String _siteConfig(String key) => jsonEncode({
  'sites': [
    {
      'key': key,
      'name': key.toUpperCase(),
      'type': 0,
      'api': 'https://$key.example/api',
    },
  ],
});

ConfigProfile _profile({
  required String id,
  required String name,
  required String url,
}) => ConfigProfile(
  id: id,
  name: name,
  url: url,
  rawJson: _siteConfig(id),
  importedAt: DateTime(2026),
  siteCount: 1,
);

/// 用户 2026-12-06 15:41 反馈「列要左对齐」「字体也别这么大」：原来六个
/// 本地操作按钮放在 Wrap 里流式排布，每行第二个按钮的 x 起点各不相同；
/// 改成 Table 两列左对齐（第一列按最长文案定宽，第二列每行同一起点），
/// 字体 12→11、图标 17→15、按钮 padding 与行距收紧，只改这三行，
/// 下面的订阅手风琴不动。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-action-btn-');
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

  /// 直接 pump「订阅与站点」分组（设置页里同一份 widget），点标题展开。
  Future<void> pumpSection(WidgetTester tester, AppState app) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: Scaffold(
            body: ListView(
              children: [
                Builder(
                  builder: (context) => subscriptionSection(context, app),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅与站点'));
    await tester.pumpAndSettle();
  }

  testWidgets('本地操作按钮两列左对齐、行距收紧、字体图标更小', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    app.profiles = [
      _profile(id: 'a', name: 'A', url: 'https://a.example/config.json'),
    ];
    await pumpSection(tester, app);

    const col1 = ['本地配置目录', '本地 JS（可多选）', '本地包 ZIP', '合并导出'];
    const col2 = ['本地 PY（可多选）', '本地包', '订阅历史（0）'];
    for (final label in [...col1, ...col2]) {
      expect(find.text(label), findsOneWidget);
    }

    // 两列各自左边缘一致，第二列起点在第一列右侧。
    final x1 = col1
        .map((l) => tester.getTopLeft(find.widgetWithText(TextButton, l)).dx)
        .toSet();
    expect(x1, hasLength(1), reason: '第一列左边缘一致');
    final x2 = col2
        .map((l) => tester.getTopLeft(find.widgetWithText(TextButton, l)).dx)
        .toSet();
    expect(x2, hasLength(1), reason: '第二列左边缘一致');
    expect(x2.single, greaterThan(x1.single));

    // 行距：第一行底边到第二行顶边 < 改前的 4。
    final gap =
        tester.getTopLeft(find.widgetWithText(TextButton, '本地 JS（可多选）')).dy -
        tester.getBottomLeft(find.widgetWithText(TextButton, '本地配置目录')).dy;
    expect(gap, lessThan(4.0));

    // 字体与图标都比改前小一档。
    expect(tester.widget<Text>(find.text('本地配置目录')).style?.fontSize, 11);
    expect(tester.widget<Icon>(find.byIcon(Icons.file_open_outlined)).size, 15);
  });
}
