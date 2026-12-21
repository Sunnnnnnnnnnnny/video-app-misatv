import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/app.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/vod.dart';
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
  }) async => throw Exception('no network in jar test: $url');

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

/// 可控的 JAR 服务：转换状态与首页结果都由测试定，不跑真 JVM / 真转换。
class _FakeJarSpiderService extends JarSpiderService {
  _FakeJarSpiderService({
    this.converted = false,
    this.converting = false,
    this.homeImpl,
  });

  final bool converted;
  final bool converting;
  Future<CmsResult> Function(SourceBean site)? homeImpl;

  @override
  Future<bool> isJarConverted(SourceBean site) async => converted;

  @override
  bool isJarConverting(SourceBean site) => converting;

  @override
  Future<bool> warmUpSite(
    SourceBean site, {
    required bool runtimeReady,
    Duration? timeout,
  }) async => false;

  @override
  Future<CmsResult> home(SourceBean site) async {
    final impl = homeImpl;
    if (impl != null) return impl(site);
    return const CmsResult();
  }
}

Future<AppState> _newApp({JarSpiderService? jar}) async {
  final tokens = <String, String>{};
  final source = SourceService(
    CmsSource(_FakeHttp()),
    JsSpiderService(driveTokens: () => tokens, localSeed: () => {}),
    PySpiderService(driveTokens: () => tokens),
    jar ?? _FakeJarSpiderService(),
  );
  final app = AppState(
    store: await LocalStore.create(),
    http: _FakeHttp(),
    sourceService: source,
    searchService: SearchService(source),
    driveTokens: tokens,
  );
  // JAR 站只有 jarReady 时才可用（isSiteUsable），否则首页直接显示
  // 「当前站点暂不支持」，到不了 _loadHome。
  app.jarReady = true;
  return app;
}

List<SourceBean> _jarSites() => const [
  SourceBean(
    key: 'jar-a',
    name: 'JAR甲',
    type: 3,
    api: 'csp_TestA',
    jar: 'https://example.com/a.jar',
  ),
  SourceBean(
    key: 'jar-b',
    name: 'JAR乙',
    type: 3,
    api: 'csp_TestB',
    jar: 'https://example.com/b.jar',
  ),
];

Future<void> _setJarProfile(AppState app) async {
  app.profiles = [
    ConfigProfile(
      id: 'p1',
      name: '测试源',
      url: '',
      rawJson: jsonEncode(SiteConfig(sites: _jarSites()).toJson()),
      importedAt: DateTime.now(),
      siteCount: 2,
    ),
  ];
  await app.activateProfile('p1');
}

/// 用户 2026-12-06 15:33 反馈：「首次使用该 JAR……」每次都有。
/// 根因：文案按站点静态属性 `isJarSpider` 显示，加载超 6 秒就出；且首页
/// 没有缓存，冷进程每次重拉。改成：文案按真·首次显示（产物不存在 / 正在
/// 转换才显示「首次使用……」，已转换过只显示通用慢提示）；首页按站点 key
/// 缓存上次结果，切回先渲染旧内容、后台刷新。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('juju-jar-first-use-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => supportDir.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    // Windows CI 上临时目录里可能还有文件被占用（日志/缓存句柄未释放），
    // 删除失败不该让测试本身判负：尽力删，删不掉交给系统临时目录回收。
    try {
      if (await supportDir.exists()) {
        await supportDir.delete(recursive: true);
      }
    } on FileSystemException {
      // 忽略：清理失败不影响断言结果。
    }
  });

  Future<void> pumpPhoneShell(WidgetTester tester, AppState app) async {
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
    // 注意：不要用 pumpAndSettle——它每轮 pump 推进 100ms 假时间；
    // 首页加载挂起时加载横幅里的 CircularProgressIndicator 一直调度新
    // 帧，settle 循环会把假时间一路推到 5 分钟加载超时，加载横幅被超时
    // 错误态换掉，后面的慢提示断言永远找不到。只 pump 两帧：post-frame
    // 回调里 _loadHome 已启动、横幅已建成，够了。
    await tester.pump();
    await tester.pump();
  }

  group('isJarConverted（真服务 + 落盘产物）', () {
    const md5 = '0123456789abcdef0123456789abcdef';
    const site = SourceBean(
      key: 'jar-a',
      name: 'JAR甲',
      type: 3,
      api: 'csp_TestA',
      jar: 'https://example.com/spider.jar;md5;$md5',
    );

    Future<File> artifactFile() async {
      final dir = Directory('${supportDir.path}/jvm_cache/converted')
        ..createSync(recursive: true);
      // 产物名带转换修订号（jar_spider.dart 的 _convertedRev，现为 2；
      // 修订号变更时这里要跟着改）。
      return File('${dir.path}/$md5.v2.jar');
    }

    test('产物不存在时 false，存在且 >1KB 时 true，<=1KB 不算', () async {
      final service = JarSpiderService();
      expect(await service.isJarConverted(site), isFalse);
      expect(service.isJarConverting(site), isFalse);

      final file = await artifactFile();
      await file.writeAsBytes(List.filled(512, 0));
      expect(await service.isJarConverted(site), isFalse);

      await file.writeAsBytes(List.filled(2048, 0));
      expect(await service.isJarConverted(site), isTrue);
    });
  });

  group('首页慢提示文案', () {
    Future<AppState> pumpJarHome(
      WidgetTester tester, {
      bool converted = false,
      bool converting = false,
    }) async {
      final app = await _newApp(
        jar: _FakeJarSpiderService(
          converted: converted,
          converting: converting,
          // 首页 10 分钟不回来：模拟冷进程下 JAR 加载很慢。10 分钟后
          // 返回一条内容（不是空结果）。
          // 注意：5 分钟加载超时只出错误态（v3.0.7 不再自动跳转），
          // 10 分钟的首页结果回来又盖回内容；11 分钟的排空足够。
          homeImpl: (site) {
            if (site.key != 'jar-a') {
              return Future.value(
                CmsResult(
                  items: [VodItem(id: 'jar-b-1', name: '影片B1')],
                ),
              );
            }
            return Future<CmsResult>.delayed(
              const Duration(minutes: 10),
              () => CmsResult(
                items: [VodItem(id: 'jar-a-1', name: '影片A1')],
              ),
            );
          },
        ),
      );
      await app.acceptEula();
      await _setJarProfile(app);
      await app.setActiveSite('jar-a');
      await pumpPhoneShell(tester, app);
      // 6 秒慢提示已触发（再 pump 一帧，把 _refreshJarConverted 的写回刷出来）。
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
      return app;
    }

    /// 测试结束时排空挂起的加载定时器：首页的 5 分钟加载超时 + 10 分钟
    /// 挂起的首页结果，否则 widget 树 dispose 后框架会报
    /// "A Timer is still pending"。断言已做完，后面的状态变化不影响
    /// 用例（超时先出错误态，10 分钟时首页回来又盖回内容）。
    /// 注意：11 分钟 pump 是先推时间再 pump 一帧，首页结果在最后一帧
    /// 才渲染出来；那一帧里海报卡片会启动封面查询（全局单例
    /// CoverImages.instance，CoverResolver 间隔 120ms），新建的
    /// 120ms 定时器在 11 分钟处挂起、还没跑完。再推 1 秒让它跑完
    /// （查询走豆瓣兜底，测试里 HTTP 返回 400，失败即 null，不会再挂
    /// 新定时器），最后 pump 一帧渲染，dispose 才干净。
    Future<void> drainPendingLoad(WidgetTester tester) async {
      await tester.pump(const Duration(minutes: 11));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    testWidgets('未转换的 JAR 站超 6 秒显示「首次使用……」', (tester) async {
      await pumpJarHome(tester, converted: false);
      expect(find.textContaining('首次使用该 JAR'), findsOneWidget);
      expect(find.textContaining('网络较慢'), findsNothing);
      await drainPendingLoad(tester);
    });

    testWidgets('已转换的 JAR 站超 6 秒显示通用慢提示', (tester) async {
      await pumpJarHome(tester, converted: true);
      expect(find.textContaining('首次使用该 JAR'), findsNothing);
      expect(find.textContaining('网络较慢'), findsOneWidget);
      await drainPendingLoad(tester);
    });

    testWidgets('正在转换的 JAR 站超 6 秒显示「首次使用……」', (tester) async {
      await pumpJarHome(tester, converted: false, converting: true);
      expect(find.textContaining('首次使用该 JAR'), findsOneWidget);
      expect(find.textContaining('网络较慢'), findsNothing);
      await drainPendingLoad(tester);
    });
  });

  group('首页内容缓存（stale-while-revalidate）', () {
    testWidgets('切回已加载过的站点先显示旧内容、不出加载横幅', (tester) async {
      final calls = <String, int>{};
      final app = await _newApp(
        jar: _FakeJarSpiderService(
          homeImpl: (site) {
            calls[site.key] = (calls[site.key] ?? 0) + 1;
            if (site.key == 'jar-a' && calls[site.key]! > 1) {
              // 切回时后台刷新还没回来：挂 10 分钟。
              return Future<CmsResult>.delayed(
                const Duration(minutes: 10),
                () => const CmsResult(),
              );
            }
            return Future.value(
              CmsResult(
                items: [
                  VodItem(
                    id: '${site.key}-1',
                    name: site.key == 'jar-a' ? '影片A1' : '影片B1',
                  ),
                ],
              ),
            );
          },
        ),
      );
      await app.acceptEula();
      await _setJarProfile(app);
      await app.setActiveSite('jar-a');
      await pumpPhoneShell(tester, app);
      expect(find.text('影片A1'), findsOneWidget);

      await app.setActiveSite('jar-b');
      await tester.pumpAndSettle();
      expect(find.text('影片B1'), findsOneWidget);

      await app.setActiveSite('jar-a');
      await tester.pumpAndSettle();
      // 旧内容先出来，后台刷新挂起也不出加载横幅。
      expect(find.text('影片A1'), findsOneWidget);
      expect(find.textContaining('正在加载'), findsNothing);
      expect(calls['jar-a'], 2);
      // 排空挂起的后台刷新定时器（5 分钟加载超时 + 10 分钟挂起的首页
      // 结果），否则 widget 树 dispose 后框架会报 "A Timer is still
      // pending"。10 分钟时空结果回来只刷新空态，不挂新定时器，断言
      // 已做完，不影响用例。
      await tester.pump(const Duration(minutes: 11));
      await tester.pump();
    });
  });
}
