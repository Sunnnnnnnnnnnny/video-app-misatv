import 'dart:convert';

import '../core/logging/app_log.dart';
import '../models/dav.dart';
import '../models/site_config.dart';
import '../models/sync_settings.dart';
import '../models/user_data.dart';
import '../services/lan/lan_server.dart';
import '../services/local_store.dart';
import '../services/player/skip_segments.dart';
import '../services/sync/history_sync.dart';
import '../services/sync/profile_name_sync.dart';
import '../services/sync/sync_bundle.dart';
import '../services/webdav/dav_service.dart';
import 'app_exception.dart';

/// [SyncDomain] 需要从宿主（AppState）读写的核心状态。
///
/// B5 门面外包：同步域实现抽到本文件，AppState 只持有并转发，公开 API
/// 与 notifyListeners 的时机 / 次数不变。宿主成员本来就是 AppState 的
/// 公开字段 / 方法，所以 AppState 实现本接口不需要新增代码。
abstract interface class SyncDomainHost {
  String get syncDeviceName;
  List<HistoryItem> get history;
  HistoryTombstones get historyTombstones;
  List<FavoriteItem> get favorites;
  set favorites(List<FavoriteItem> value);
  Map<String, SkipRecord> get skipSegments;
  set skipSegments(Map<String, SkipRecord> value);
  List<ConfigProfile> get profiles;
  set profiles(List<ConfigProfile> value);
  SyncSettings get syncSettings;
  set syncSettings(SyncSettings value);
  Future<int> mergeExternalHistory(Iterable<HistorySyncEvent> events);
  Future<void> persistProfiles();
  void notifyListeners();
}

/// 多端同步域：WebDAV 服务器管理、同步包打包 / 合并、WebDAV 与局域网
/// 双向同步。原 AppState 尾段，B5 抽出；行为与通知语义保持不变。
class SyncDomain {
  SyncDomain(
    this._host, {
    required this.store,
    required this.davService,
    required this.lanServer,
  });

  final SyncDomainHost _host;
  final LocalStore store;
  final DavService davService;
  final LanServer lanServer;

  /// 新增 / 编辑 WebDAV 服务器（保存后刷新设置页与列表）。
  Future<DavServer> saveDavServer(DavServer server) async {
    final saved = await davService.save(server);
    _host.notifyListeners();
    return saved;
  }

  Future<void> removeDavServer(String id) async {
    await davService.remove(id);
    _host.notifyListeners();
  }

  // ---- 多端同步 ----

  /// 打包当前的历史 / 收藏 / 片头片尾 / 订阅自定义名称（WebDAV 与局域网共用）。
  SyncBundle buildSyncBundle() => SyncBundle(
    exportedAt: DateTime.now().millisecondsSinceEpoch,
    deviceName: _host.syncDeviceName,
    history: HistorySyncSnapshot.fromItems(
      _host.history,
      deletedVersions: _host.historyTombstones.deletedVersions,
      clearVersion: _host.historyTombstones.clearVersion,
    ),
    favorites: _host.favorites,
    skips: _host.skipSegments,
    profileNames: profileNameRecordsOf(_host.profiles),
  );

  /// 合并另一台设备的数据包。
  Future<SyncMergeReport> applySyncBundle(SyncBundle bundle) async {
    final historyAccepted = await _host.mergeExternalHistory(
      historyEventsOf(bundle.history),
    );
    final mergedFavorites = mergeSyncFavorites(
      _host.favorites,
      bundle.favorites,
    );
    final mergedSkips = mergeSyncSkips(_host.skipSegments, bundle.skips);
    // 只改订阅名称，不重新拉取 / 解析订阅内容；对端独有的订阅不会在这里导入。
    final mergedNames = applyProfileNames(_host.profiles, bundle.profileNames);
    var wrote = false;
    if (mergedFavorites.changed > 0) {
      _host.favorites = mergedFavorites.items;
      await store.saveFavorites(_host.favorites);
      wrote = true;
    }
    if (mergedSkips.changed > 0) {
      _host.skipSegments = mergedSkips.items;
      await store.saveSkipSegments(_host.skipSegments);
      wrote = true;
    }
    if (mergedNames.touched > 0) {
      _host.profiles = mergedNames.items;
      await _host.persistProfiles();
      wrote = true;
    }
    if (wrote) _host.notifyListeners();
    AppLog.i(
      'sync',
      '合并同步包「${bundle.deviceName}」：历史 $historyAccepted · '
          '收藏 ${mergedFavorites.changed} · 片头片尾 ${mergedSkips.changed} · '
          '订阅名称 ${mergedNames.renamed}',
    );
    return SyncMergeReport(
      historyAccepted: historyAccepted,
      favoritesChanged: mergedFavorites.changed,
      skipsChanged: mergedSkips.changed,
      profileNamesChanged: mergedNames.renamed,
      remoteDevice: bundle.deviceName,
    );
  }

  Future<void> saveSyncSettings(SyncSettings next) async {
    final token = next.lanToken.trim();
    _host.syncSettings = next.copyWith(
      remotePath: SyncSettings.normalizeRemotePath(next.remotePath),
      lanToken: token.isEmpty ? newSyncPairingToken() : token,
    );
    await store.saveSyncSettings(_host.syncSettings);
    _host.notifyListeners();
  }

  /// WebDAV 双向同步：拉取远端 → 合并到本地 → 把合并结果写回远端。
  Future<SyncMergeReport> syncViaWebDav({
    required String serverId,
    String? remotePath,
  }) async {
    final server = davService.byId(serverId);
    if (server == null) {
      throw AppException('请选择 WebDAV 服务器');
    }
    final path = SyncSettings.normalizeRemotePath(
      remotePath ?? _host.syncSettings.remotePath,
    );
    // 记下实际请求的服务器与路径，用户反馈「同步失败」时日志能直接定位。
    AppLog.i('sync', 'WebDAV 同步开始：${server.url} → $path');
    try {
      var report = const SyncMergeReport();
      final remoteText = await davService.getText(serverId, path);
      if (remoteText != null && remoteText.trim().isNotEmpty) {
        Map<String, dynamic>? decoded;
        try {
          final raw = jsonDecode(remoteText);
          if (raw is Map) decoded = Map<String, dynamic>.from(raw);
        } catch (_) {
          decoded = null;
        }
        if (decoded == null) {
          throw AppException('远端同步文件不是合法 JSON（$path）');
        }
        report = await applySyncBundle(SyncBundle.fromJson(decoded));
      }
      final merged = buildSyncBundle();
      await davService.putText(serverId, path, jsonEncode(merged.toJson()));
      final now = DateTime.now().millisecondsSinceEpoch;
      _host.syncSettings = _host.syncSettings.copyWith(
        davServerId: serverId,
        remotePath: path,
        lastSyncAt: now,
      );
      await store.saveSyncSettings(_host.syncSettings);
      _host.notifyListeners();
      AppLog.i('sync', 'WebDAV 同步完成：$path');
      return report.copyWith(pushed: true);
    } catch (e) {
      AppLog.w('sync', 'WebDAV 同步失败（${server.url} → $path）：$e');
      rethrow;
    }
  }

  /// 局域网双向同步：拉取对端 → 合并 → 把合并结果推回对端。
  Future<SyncMergeReport> syncViaLan({
    required String baseUrl,
    required String token,
  }) async {
    final base = normalizeLanBase(baseUrl);
    if (base.isEmpty) throw AppException('请填写对方设备地址');
    final code = token.trim();
    if (code.isEmpty) throw AppException('请填写配对码');
    final query = 'token=${Uri.encodeQueryComponent(code)}';
    final remote = await LanClient.getJson(
      '$base/sync?$query',
      timeout: const Duration(seconds: 15),
    );
    final bundle = SyncBundle.fromJson(remote);
    final report = await applySyncBundle(bundle);
    final merged = buildSyncBundle();
    final reply = await LanClient.postJson(
      '$base/sync?$query',
      merged.toJson(),
      timeout: const Duration(seconds: 25),
    );
    // 对端在收到我们的数据后可能又合并出新结果，再应用一次即可两端一致。
    final replyBundle = reply['bundle'];
    if (replyBundle is Map) {
      await applySyncBundle(
        SyncBundle.fromJson(Map<String, dynamic>.from(replyBundle)),
      );
    }
    _host.syncSettings = _host.syncSettings.copyWith(
      lastSyncAt: DateTime.now().millisecondsSinceEpoch,
    );
    await store.saveSyncSettings(_host.syncSettings);
    _host.notifyListeners();
    AppLog.i('sync', '局域网同步完成：$base');
    return report.copyWith(remoteDevice: bundle.deviceName);
  }

  Future<List<String>> lanSyncAddresses() => lanServer.lanAddresses();

  /// 被推送的设备播完 / 退出播放后触发一次同步。
  ///
  /// 只在用户已配置 WebDAV 同步时执行：否则没有远端可写，调了也是白跑，
  /// 而且会在没配同步的设备上刷出失败日志。
  Future<bool> syncHistoryAfterFlow() async {
    if (_host.syncSettings.davServerId.trim().isEmpty) {
      AppLog.i('lan', '未配置 WebDAV 同步，跳过流转后的历史同步');
      return false;
    }
    try {
      await syncViaWebDav(serverId: _host.syncSettings.davServerId);
      AppLog.i('lan', '流转结束，历史已同步一次');
      return true;
    } catch (e) {
      // 同步失败不能影响播放结束流程。
      AppLog.w('lan', '流转后的历史同步失败（不影响本地记录）', e);
      return false;
    }
  }
}
