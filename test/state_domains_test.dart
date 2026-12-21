import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/net/app_http.dart';
import 'package:juju/models/media_server.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/sync_settings.dart';
import 'package:juju/models/user_data.dart';
import 'package:juju/services/lan/flow_payload.dart';
import 'package:juju/services/lan/lan_discovery.dart';
import 'package:juju/services/lan/lan_server.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/media/local_media_service.dart';
import 'package:juju/services/media/media_server_service.dart';
import 'package:juju/services/player/skip_segments.dart';
import 'package:juju/services/sync/history_sync.dart';
import 'package:juju/services/sync/sync_bundle.dart';
import 'package:juju/services/webdav/dav_service.dart';
import 'package:juju/state/app_exception.dart';
import 'package:juju/state/flow_domain.dart';
import 'package:juju/state/media_library_domain.dart';
import 'package:juju/state/sync_domain.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// B5 AppState 门面外包：同步 / 流转 / 媒体库三域的直达单测。
///
/// 重点钉住抽取前后的等价性：写回宿主字段、落盘、notifyListeners
/// 的时机与次数（无变化不通知、有变化只通知一次）。
class _FakeSyncHost implements SyncDomainHost {
  @override
  String get syncDeviceName => '测试设备';
  @override
  List<HistoryItem> history = [];
  @override
  HistoryTombstones historyTombstones = HistoryTombstones.empty;
  @override
  List<FavoriteItem> favorites = [];
  @override
  Map<String, SkipRecord> skipSegments = {};
  @override
  List<ConfigProfile> profiles = [];
  @override
  SyncSettings syncSettings = const SyncSettings();
  int notifyCount = 0;
  int persistProfilesCount = 0;

  @override
  Future<int> mergeExternalHistory(Iterable<HistorySyncEvent> events) async =>
      events.length;

  @override
  Future<void> persistProfiles() async => persistProfilesCount++;

  @override
  void notifyListeners() => notifyCount++;
}

class _FakeFlowHost implements FlowDomainHost {
  @override
  String get flowDevicePlatform => 'test';
  int notifyCount = 0;
  @override
  void notifyListeners() => notifyCount++;
}

class _FakeMediaHost implements MediaLibraryDomainHost {
  int notifyCount = 0;
  @override
  void notifyListeners() => notifyCount++;
}

LanServer _lanServer() => LanServer(
  deviceName: () => '测试设备',
  token: () => 'token',
  snapshot: () => const SyncBundle(exportedAt: 0, deviceName: '测试设备'),
  apply: (_) async => const SyncMergeReport(),
  onFlow: (_, _) async => const FlowAck(accepted: true),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await LocalStore.create();
  });

  group('SyncDomain', () {
    SyncDomain domain(_FakeSyncHost host) => SyncDomain(
      host,
      store: store,
      davService: DavService(store),
      lanServer: _lanServer(),
    );

    test('saveSyncSettings 归一路径、补配对码、落盘且只通知一次', () async {
      final host = _FakeSyncHost();
      await domain(host).saveSyncSettings(
        const SyncSettings(remotePath: 'sync.json', lanToken: '  '),
      );
      expect(host.syncSettings.remotePath, '/sync.json');
      expect(host.syncSettings.lanToken.trim(), isNotEmpty);
      expect(store.loadSyncSettings().remotePath, '/sync.json');
      expect(host.notifyCount, 1);
    });

    test('buildSyncBundle 带上宿主的收藏与设备名', () {
      final host = _FakeSyncHost()
        ..favorites = [
          const FavoriteItem(key: 'k1', name: '剧A', createdAt: 1, updatedAt: 2),
        ];
      final bundle = domain(host).buildSyncBundle();
      expect(bundle.deviceName, '测试设备');
      expect(bundle.favorites.single.key, 'k1');
    });

    test('applySyncBundle 合并新收藏：写回宿主、落盘、只通知一次', () async {
      final host = _FakeSyncHost();
      final report = await domain(host).applySyncBundle(
        const SyncBundle(
          exportedAt: 10,
          deviceName: '对端',
          favorites: [
            FavoriteItem(key: 'k1', name: '剧A', createdAt: 1, updatedAt: 2),
          ],
        ),
      );
      expect(report.favoritesChanged, 1);
      expect(host.favorites.single.key, 'k1');
      expect(store.loadFavorites().single.key, 'k1');
      expect(host.notifyCount, 1);
    });

    test('applySyncBundle 无变化时不通知', () async {
      final host = _FakeSyncHost();
      final report = await domain(host)
          .applySyncBundle(const SyncBundle(exportedAt: 10, deviceName: '对端'));
      expect(report.favoritesChanged, 0);
      expect(host.notifyCount, 0);
      expect(host.persistProfilesCount, 0);
    });

    test('syncViaWebDav 未选服务器抛 AppException 且不通知', () async {
      final host = _FakeSyncHost();
      await expectLater(
        domain(host).syncViaWebDav(serverId: 'missing'),
        throwsA(isA<AppException>()),
      );
      expect(host.notifyCount, 0);
    });

    test('syncHistoryAfterFlow 未配置 WebDAV 时跳过返回 false', () async {
      final host = _FakeSyncHost();
      expect(await domain(host).syncHistoryAfterFlow(), isFalse);
      expect(host.notifyCount, 0);
    });
  });

  group('FlowDomain', () {
    FlowDomain domain(_FakeFlowHost host) => FlowDomain(
      host,
      store: store,
      lanServer: _lanServer(),
      lanDiscovery: LanDiscovery(deviceId: 'dev-1', deviceName: () => '测试设备'),
    );

    test('初始未接收、未就绪；重复关闭是无操作不通知', () async {
      final host = _FakeFlowHost();
      final flow = domain(host);
      expect(flow.flowReceiveEnabled, isFalse);
      expect(flow.flowReady, isFalse);
      expect(flow.flowReceiveWanted, isFalse);
      await flow.setFlowReceiveEnabled(false);
      expect(host.notifyCount, 0);
    });

    test('flowReceiveWanted 可由启动恢复写入', () {
      final flow = domain(_FakeFlowHost());
      flow.flowReceiveWanted = true;
      expect(flow.flowReceiveWanted, isTrue);
      // 偏好为开但服务未拉起时，接收状态仍为关（main 据偏好拉起）。
      expect(flow.flowReceiveEnabled, isFalse);
    });
  });

  group('MediaLibraryDomain', () {
    test('媒体服务器与本地目录增删各通知一次', () async {
      final host = _FakeMediaHost();
      final media = MediaLibraryDomain(
        host,
        mediaServers: MediaServerService(store, AppHttp()),
        localMedia: LocalMediaService(store),
      );
      final saved = await media.saveMediaServer(
        const MediaServer(
          id: 's1',
          kind: MediaServerKind.jellyfin,
          name: '家里',
          baseUrl: 'http://192.168.1.10:8096',
        ),
      );
      expect(saved.id, 's1');
      await media.removeMediaServer('s1');
      final dir = await Directory.systemTemp.createTemp('liuguang-media-');
      addTearDown(() => dir.delete(recursive: true));
      await media.addLocalMediaDir(dir.path);
      await media.removeLocalMediaDir(dir.path);
      expect(host.notifyCount, 4);
    });
  });
}
