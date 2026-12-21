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
import 'package:juju/ui/shell/app_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttp extends AppHttp {
  @override
  Future<HttpResponseText> getText(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
    bool useDoh = false,
  }) async => throw Exception('no network in settings-import test: $url');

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
  String depotId = '',
  String depotName = '',
  int depotOrder = 0,
}) => ConfigProfile(
  id: id,
  name: name,
  url: url,
  rawJson: depotId.isEmpty ? _siteConfig(id) : '',
  importedAt: DateTime(2026),
  siteCount: 1,
  depotId: depotId,
  depotName: depotName,
  depotOrder: depotOrder,
);

/// v3.0.1：导入入口太隐秘（埋在「订阅与站点」分组里），用户装完半天找
/// 不到。改成设置页内容分页第一组、单独成组「导入」、默认展开，标题行
/// 右侧显示状态（未导入 / 已导入 N 个源）。入口仍只有一个、只在设置里。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-import-test-');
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

  /// 打开设置页内容分页（默认就是内容分页）。
  Future<void> pumpSettings(WidgetTester tester, AppState app) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          theme: ThemeData.light(useMaterial3: true),
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 47, bottom: 34),
            ),
            child: AppShell(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final settingsTab = find.ancestor(
      of: find.text('设置'),
      matching: find.byType(InkWell),
    );
    expect(settingsTab, findsOneWidget);
    await tester.tap(settingsTab);
    await tester.pumpAndSettle();
  }

  testWidgets('导入组是内容分页第一组，未导入显示「未导入」', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpSettings(tester, app);

    // 导入组标题在「内置源」组标题之上。
    final importTitle = find.text('导入');
    expect(importTitle, findsOneWidget);
    final builtinTitle = find.text('内置源');
    expect(builtinTitle, findsOneWidget);
    expect(
      tester.getTopLeft(importTitle).dy,
      lessThan(tester.getTopLeft(builtinTitle).dy),
    );
    expect(find.text('未导入'), findsOneWidget);
  });

  testWidgets('导入行全应用只有一个：导入默认源与导入订阅各一行', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    await pumpSettings(tester, app);

    expect(find.text('导入默认源'), findsOneWidget);
    expect(find.text('导入订阅'), findsOneWidget);
  });

  testWidgets('导入后状态计数：独立订阅 + 多仓分组，多仓只算一个', (tester) async {
    final app = await _newApp();
    await app.acceptEula();
    app.profiles = [
      _profile(id: 'a', name: 'A', url: 'https://a.example/config.json'),
      _profile(id: 'b', name: 'B', url: 'https://b.example/config.json'),
      _profile(
        id: 'd1',
        name: '子仓一',
        url: 'https://d1.example/config.json',
        depotId: 'https://depot.example/dc.txt',
        depotName: '测试多仓',
        depotOrder: 0,
      ),
      _profile(
        id: 'd2',
        name: '子仓二',
        url: 'https://d2.example/config.json',
        depotId: 'https://depot.example/dc.txt',
        depotName: '测试多仓',
        depotOrder: 1,
      ),
    ];
    await pumpSettings(tester, app);

    expect(find.text('已导入 3 个源'), findsOneWidget);
    expect(find.text('未导入'), findsNothing);
  });
}
