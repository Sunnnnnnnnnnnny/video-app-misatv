import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'ui/flow_receiver.dart';
import 'core/logging/app_log.dart';
import 'core/net/app_http.dart';
import 'core/net/proxy_runtime.dart';
import 'core/platform/player_engine.dart';
import 'core/platform/player_window.dart';
import 'core/platform/portable_app_data.dart';
import 'core/platform/window_service.dart';
import 'player_window.dart';
import 'models/site_config.dart';
import 'models/vod.dart';
import 'services/boss_key/boss_key_service.dart';
import 'services/legacy_live_cleanup.dart';
import 'services/cms_source.dart';
import 'services/fonts/hero_fonts.dart';
import 'services/jar_spider_service.dart';
import 'services/js_spider_service.dart';
import 'services/js_spider/node_cat_vod.dart';
import 'services/local_store.dart';
import 'services/mpv_extension.dart';
import 'services/player/external_playlist.dart';
import 'services/player/player_window_session.dart';
import 'services/py_spider_service.dart';
import 'services/relay/local_relay.dart';
import 'services/relay/proxy_rules.dart';
import 'services/search_service.dart';
import 'services/source_service.dart';
import 'services/torrent/torrent_play.dart';
import 'state/app_state.dart';
import 'services/subtitle/subtitle_package_store.dart';
import 'ui/widgets/drive_web_login_dialog.dart';

/// Crashlytics 是否已就绪（Firebase 已初始化）。
///
/// 未配置 Firebase 时保持 false：上报静默关闭，绝不影响启动与使用。
bool _crashReportingReady = false;

/// 向 Crashlytics 记一条异常；未就绪或调用失败时静默忽略。
///
/// 上报本身绝不能反过来影响应用，所以这里不抛任何异常。
void _reportCrash(
  Object error,
  StackTrace? stack, {
  String reason = 'uncaught',
}) {
  if (!_crashReportingReady) return;
  try {
    unawaited(
      FirebaseCrashlytics.instance.recordError(error, stack, reason: reason),
    );
  } catch (_) {}
}

/// 初始化 Firebase Crashlytics（Android / iOS / macOS）。
///
/// 没有 google-services.json / GoogleService-Info.plist 时
/// Firebase.initializeApp() 会抛异常，这里捕获后只记一条日志，
/// 应用继续正常运行（崩溃上报保持关闭）。Windows 不支持
/// Crashlytics，崩溃只记本地日志。启用步骤见 README「崩溃上报」。
Future<void> _initCrashReporting() async {
  if (kIsWeb) return;
  final platform = defaultTargetPlatform;
  if (platform != TargetPlatform.android &&
      platform != TargetPlatform.iOS &&
      platform != TargetPlatform.macOS) {
    return;
  }
  try {
    await Firebase.initializeApp();
    _crashReportingReady = true;
    // 在已有的 AppLog 处理之外，把三类未捕获异常也交给 Crashlytics。
    final prevFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      prevFlutterError?.call(details);
      _reportCrash(details.exception, details.stack, reason: 'flutter');
    };
    final prevPlatformError =
        WidgetsBinding.instance.platformDispatcher.onError;
    WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
      _reportCrash(error, stack, reason: 'platform');
      return prevPlatformError?.call(error, stack) ?? true;
    };
    AppLog.i('crash', '崩溃上报已启用（Firebase Crashlytics）');
  } catch (e) {
    AppLog.w('crash', '崩溃上报未配置或初始化失败（已跳过）：$e');
  }
}

void main(List<String> args) {
  runZonedGuarded(() => _bootstrap(args), (error, stack) {
    AppLog.e('zone', '未捕获异常', error, stack);
    _reportCrash(error, stack, reason: 'zone');
  });
}

Future<void> _bootstrap(
  List<String> args, {
  Widget Function()? rootBuilder,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  // 必须在任何 HttpClient 创建之前安装：之后 Dart / package:http 的网络请求
  // 都会按当前代理配置自动走本机 HTTP 代理桥（未启用时返回 DIRECT）。
  ProxyRuntime.installHttpOverrides();

  // desktop_multi_window 的子窗口会带着 `multi_window <id> <argument>` 参数
  // 重跑同一入口；参数里是带 `juju-player:` 前缀的载荷路径，两条入口都要先解前缀，
  // 否则子窗口会读一个不存在的文件、直接落到「播放会话已失效」。
  if (!kIsWeb) {
    final rawArgument = args.length >= 3 && args.first == 'multi_window'
        ? args[2]
        : await standalonePlayerWindowArgument();
    final playerPayload = standalonePlayerPayloadPath(rawArgument);
    if (playerPayload != null) {
      await runStandalonePlayerWindow(playerPayload);
      return;
    }
  }
  // 图片缓存默认 100MB / 1000 张，对桌面浏览来说过大；海报按卡片尺寸解码，
  // 48MB 足够覆盖几屏，避免长时间浏览后常驻内存不断攀升。
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSizeBytes = 48 << 20;
  imageCache.maximumSize = 220;

  // 关窗清理在下面补齐（服务初始化后接入）。
  Future<void> Function()? appShutdown;
  registerAppShutdown(() async {
    AppLog.i('app', '开始退出清理');
    try {
      await appShutdown?.call();
    } finally {
      // 无论清理是否超时都要落盘，否则日志里看不到最后一步。
      await AppLog.flush().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      AppLog.i('app', '退出清理完成');
      await AppLog.flush().timeout(
        const Duration(seconds: 1),
        onTimeout: () {},
      );
    }
  });

  // 数据与运行时默认放在软件安装目录（<exe>/userdata），实现便携/绿色版；
  // 安装目录不可写（Program Files 等）时回落到系统默认目录。
  // v2.0.0 起不迁移旧版数据：包名与应用名已变，旧版是一只独立应用，
  // 用户需卸载旧版、全新安装本版，订阅请重新导入默认源。
  String? supportPath;
  if (!kIsWeb) {
    supportPath = await enablePortableAppData();
    supportPath ??= (await getApplicationSupportDirectory()).path;
    // 字幕包缓存落盘目录：解过的 RAR/ZIP 记下来，重启后同一个字幕包
    // 不用重新下载（一次 100KB~1MB，来回重下很浪费）。
    configurePackageStore(supportPath);
  }
  await AppLog.init(supportDir: supportPath);
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    AppLog.e('flutter', '未捕获的 Flutter 异常', details.exception, details.stack);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    AppLog.e('platform', '平台层异常', error, stack);
    return true;
  };
  // 崩溃上报：未配置 Firebase 时静默关闭，不阻塞启动。
  await _initCrashReporting();
  AppLog.i('app', '日志目录: ${AppLog.directory}');
  // 构建标记：排查「改了没生效」时，用它确认 APK 到底是不是含最新改动的这一版。
  AppLog.i('app', '构建标记: aowu-bridge-2026-12-10g');
  AppLog.i('app', '构建特性: 网盘免登录直链 + 安卓SurfaceView + Windows全屏瞬切');

  // 沉浸 Hero 的可选字体包：后台恢复已安装字体，不阻塞首屏。
  unawaited(HeroFontService.instance.init());

  // LocalStore 失败（偏好存储不可用）时重试一次：瞬时失败可恢复；
  // 两次都失败说明偏好存储本身不可用，没有可用的 store 就无法构建
  // AppState，此时让异常继续抛出（由 Crashlytics 上报），而不是用
  // 一个无法落盘的内存 store 静默跑下去。
  late final LocalStore store;
  try {
    store = await LocalStore.create();
  } catch (e) {
    AppLog.w('app', 'LocalStore 首次创建失败，重试一次', e);
    store = await LocalStore.create();
  }
  // Windows 渲染偏好在注册引擎时一次性生效，必须等 LocalStore 就绪。
  setupPlayerEngine(store.loadPlayerSettings().windowsRender);
  // 窗口尺寸记忆存在便携目录的偏好里，必须等 LocalStore 就绪后再建窗口。
  await setupDesktopWindow(size: store.loadWindowSize());
  final http = AppHttp();
  final cms = CmsSource(http);
  final driveTokens = <String, String>{};
  final driveSeed = <String, String>{};
  final sourceService = SourceService(
    cms,
    JsSpiderService(driveTokens: () => driveTokens, localSeed: () => driveSeed),
    PySpiderService(driveTokens: () => driveTokens),
    createJarSpiderService(
      driveTokens: () => driveTokens,
      driveSeed: () => driveSeed,
      http: http,
    ),
  );
  final state = AppState(
    store: store,
    http: http,
    sourceService: sourceService,
    searchService: SearchService(sourceService),
    driveTokens: driveTokens,
  );
  // 播放失败时由 AppState 按需刷新网盘会话（夸克 `/member` 补发新 `__puus`）。
  sourceService.jar.refreshDriveSession = state.refreshDriveSession;
  // 网盘「免登录直链」开关（设置页）：开启后未绑账号时走游客取链。
  sourceService.jar.guestDriveEnabled = () =>
      state.playerSettings.driveGuestLinks;
  // init() 内部每一步已有独立兜底；这里再兜一层：即使 init() 中途抛错，
  // 也要降级启动（空订阅、直连播放），而不是卡在开屏。
  try {
    await state.init();
  } catch (e) {
    state.markDegradedStartup(e);
  }
  // v2.0.0 起启动不再自动导入任何源：内置源改为用户在设置页手动点
  // 「导入默认源」（见 services/builtin_sources.dart 的
  // importDefaultSources）；旧的自动导入已删除。
  // 启动迁移：删掉 v1.x 残留的旧直播订阅（无点播站点的档案；
  // 混合配置、多仓子仓、内置点播源一律保留，见 legacy_live_cleanup）。
  // 只做本地判断与删档案，不发网络请求；失败只记日志，不阻塞启动。
  try {
    await removeLegacyLiveSubscriptions(state);
  } catch (e) {
    AppLog.w('builtin', '启动清理旧直播订阅失败（忽略）', e);
  }
  // v3.0.7：清掉 v3.0.0 之前导入的旧档案 rawJson 里的直播站条目
  //（新导入已由 parseSite 过滤；只做本地判断与改档案，不发网络请求；
  // 失败只记日志，不阻塞启动）。
  try {
    await removeLiveSitesFromImportedProfiles(state);
  } catch (e) {
    AppLog.w('builtin', '启动清理已导入直播站失败（忽略）', e);
  }
  // 设备流转接收端：别的设备推过来时用它打开播放器。
  // 没有 context，靠全局 navigatorKey；未初始化时回调里会拒收并给出提示。
  //
  // 流转是一次性的（像投屏）：不在这里常驻开启 UDP 发现，也不持久化开关。
  // 发现只在用户点「流转」时临时启动、用完收起。
  FlowReceiver.install(state, navigatorKey: appNavigatorKey);
  // 常驻「被动就绪」：只在本机监听 HTTP 端点并应答别人的流转探测，
  // **不广播**。这样即使本机从没点过流转，别的设备也能在列表里找到它；
  // 反过来，本机点流转前不会有任何外发流量。
  //
  // 开关持久化在 `juju.flowReceiveEnabled`（默认关闭；功能页已随 v2.0.1
  // 精简移除，开关暂无界面入口，已开启的仍按存档生效）；关闭状态下不占用 9979/9981。
  //
  // 失败（端口被占用等）只记日志：流转不可用不该影响正常启动。
  if (state.flowReceiveWanted) {
    unawaited(
      state.startLanSyncServer().catchError((Object e) {
        AppLog.w('lan', '局域网接收端点启动失败（不影响启动）：$e');
        return 0;
      }),
    );
  }
  // 老板键 / 托盘：桌面端初始化；热键被占用等情况只记日志，不影响启动。
  //
  // 注意：托盘图标**不能**在这里同步创建。Windows 上原生托盘需要窗口与消息
  // 循环已经存在，而 runApp 在下面几十行之后才调用；更早创建会让
  // `native_tray_icon_set_visible` 在引擎就绪前触碰 win32 shell，表现为
  // 「日志停在『托盘菜单已创建』然后进程直接消失」（1.0.0 的崩溃现场）。
  // 因此推迟到首帧之后，见下方 addPostFrameCallback。
  final bossKey = kIsWeb ? null : BossKeyService.instance;
  driveSeed.addAll(state.driveLocalSeed);
  state.addListener(
    () => driveSeed
      ..clear()
      ..addAll(state.driveLocalSeed),
  );

  if (!kIsWeb) {
    final support =
        supportPath ?? (await getApplicationSupportDirectory()).path;
    final torrentPlay = TorrentPlay(
      supportDir: support,
      downloadDir: state.playerSettings.magnetDownloadDir,
      customPlayers: () => state.customExternalPlayers,
      xunleiCloud: state.xunleiCloudService,
      logger: (message) => AppLog.i('bt', message),
    );
    state.torrentPlay = torrentPlay;
    // 下载管理器与磁力播放共用同一个 aria2 进程。
    state.downloadManager.attach(() => torrentPlay.engine);
    // 第三方播放器的选集列表：M3U 里的每一项都回指本机中继，切集时按需解析。
    final externalPlaylist = ExternalPlaylistService(
      sourceService: sourceService,
      parseService: state.parseService,
      config: () => state.config,
      jarReady: () => state.jarReady,
      preparePlay: state.preparePlay,
      unwrapPlayPage: state.unwrapPlayPage,
      warmUp: sourceService.jar.warmUpLocalPlayUrl,
      holdExternal: sourceService.jar.holdPlaybackForExternal,
      supportDir: support,
      relayBaseUrl: () => LocalRelay.instance.baseUrl,
    );
    state.externalPlaylist = externalPlaylist;
    // 中继启动失败（端口占用等）只记日志、不阻塞启动，播放回退直连；
    // 启动期抛未捕获异常可能直接闪退。
    try {
      await LocalRelay.instance.start(
        fileRoot: support,
        driveTokens: () => state.driveTokens,
        rules: () => state.config?.rules ?? const [],
        purifyEnabled: () => state.playerSettings.m3u8Purify,
        davAuth: (id) => state.davService.authHeader(id),
        btSource: () => state.torrentPlay,
        jvmProxyPort: () => sourceService.jar.activeHostProxyPort,
        // 猫源 Node 进程端口：按 id 取（进程没起来时顺手拉起，不联网）。
        catVodPort: (id) => NodeCatVodService.shared.ensurePort(id),
        // 边播边缓存：目录固定放在应用数据下，开关与容量上限跟着设置实时走。
        cacheDir: () => p.join(support, 'cache', 'stream'),
        cacheEnabled: () => state.playerSettings.streamCache,
        cacheLimitMb: () => state.playerSettings.streamCacheMb,
        guestDriveEnabled: () => state.playerSettings.driveGuestLinks,
        externalEpisodeResolver: externalPlaylist.resolveEpisode,
      );
    } catch (e) {
      AppLog.w('relay', '本地中继启动失败（回退直连）', e);
    }
    // 蜘蛛调试口默认关闭：只有 `--dart-define=JUJU_SPIDER_DEBUG=true` 的构建
    // 才会注册（这个路由能执行任意蜘蛛脚本，不能默认敞开）。
    const spiderDebugEnabled = bool.fromEnvironment('JUJU_SPIDER_DEBUG');
    if (spiderDebugEnabled) {
      state.spiderDebug.enabled = true;
      LocalRelay.instance.debugService = state.spiderDebug;
      LocalRelay.instance.spiderDebugRunner = state.spiderDebugRunner;
      AppLog.i(
        'debug',
        '蜘蛛调试已开启：http://127.0.0.1:${LocalRelay.instance.port}/debug/spider',
      );
    }
    // 订阅里的代理规则（`rules[].hosts`）命中的请求走中继的通用代理口。
    ProxyRules.relayBase = () => LocalRelay.instance.baseUrl;
    // 猫源 bundle 返回的自指地址（封面 / 播放代理）改写成中继的稳定路由。
    NodeCatVodService.shared.relayBaseUrl = () => LocalRelay.instance.baseUrl;
    appShutdown = () async {
      // 每一步都独立限时：任何一步卡住（JVM 不退、管道挂住、中继 close 等待
      // 活跃连接）都不能拖住整个退出。以前 `sourceService.shutdown()` 里的
      // 流取消没有超时，表现为「日志停在『开始退出清理』然后窗口假死」。
      Future<void> step(String name, Future<void> Function() action) async {
        try {
          await action().timeout(const Duration(seconds: 3));
        } catch (e) {
          AppLog.w('app', '退出清理步骤失败（$name，忽略）：$e');
        }
      }

      // 先撤托盘图标：进程退出后 Windows 不会自动清掉通知区域里的残留图标，
      // 而且外层关窗收尾只有 3 秒总预算，必须排在最前面。
      if (bossKey != null) await step('tray', bossKey.shutdown);
      await step('yaozhi-mpv', MpvExtension.instance.shutdown);
      // 再关独立播放器窗口：它有自己的 JVM/中继，必须在进程退出前收尾。
      await step('close-player-windows', closeAllStandalonePlayerWindows);
      await step('spiders', sourceService.shutdown);
      try {
        await state.lanServer.stop();
      } catch (_) {}
      try {
        state.downloadManager.dispose();
      } catch (_) {}
      try {
        torrentPlay.dispose();
      } catch (_) {}
      try {
        state.xunleiCloudService.dispose();
      } catch (_) {}
      await step('relay', LocalRelay.instance.stop);
    };
  } else {
    appShutdown = sourceService.shutdown;
  }

  // 子窗口关闭后把历史/设置同步回主窗口（两个引擎不共享内存对象）。
  await registerMainPlayerWindowBridge(
    onSync: state.reloadUserDataFromStore,
    onSearch: (keyword) async => state.requestSearch(keyword),
    onClosed: state.reloadUserDataFromStore,
  );

  if (rootBuilder == null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.windows) {
    installSpiderDriveLogin();
  }
  runApp(JuJuApp(state: state, rootBuilder: rootBuilder));
  // 首帧之后才初始化托盘 / 老板键：此时窗口与消息循环都已就绪，
  // 原生托盘 API 才能安全调用（原因见上面 `bossKey` 处的注释）。
  if (bossKey != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(bossKey.init(state));
    });
  }
  // 开发用冒烟钩子：`--dart-define=JUJU_TEST_POPOUT=<视频地址>` 启动后自动弹一个
  // 独立播放器窗口，用来验证多窗口链路（正式构建不带这个 define，等于空操作）。
  const testPopoutUrl = String.fromEnvironment('JUJU_TEST_POPOUT');
  if (testPopoutUrl.isNotEmpty) {
    unawaited(
      Future<void>.delayed(const Duration(seconds: 2), () async {
        final episodes = <Episode>[Episode(name: '第1集', url: testPopoutUrl)];
        await openStandalonePlayerWindow(
          payload: PlayerWindowPayload.vod(
            VodWindowSession(
              detail: VodDetail(
                id: 'test',
                name: '独立窗口测试',
                flags: ['测试线路'],
                episodes: {'测试线路': episodes},
                sourceKey: 'test',
              ),
              site: const SourceBean(
                key: 'test',
                name: '测试源',
                type: 0,
                api: '',
              ),
              flag: '测试线路',
              episodeIndex: 0,
              episodes: episodes,
              initialPlay: PlayResult(url: testPopoutUrl),
            ),
          ),
        );
      }),
    );
  }
  // 启动后在后台静默回源一次订阅；不阻塞首屏，失败继续用本地配置。
  state.startBackgroundTasks();
}
