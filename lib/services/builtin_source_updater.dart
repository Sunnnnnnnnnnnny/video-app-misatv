import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/logging/app_log.dart';

/// Fork 内置源自动更新。
///
/// 上游已有「启动后台静默回源」：`AppState.startBackgroundTasks` 里
/// `_autoRefreshIfDue` 只刷新当前激活订阅。本 fork 在此基础上，
/// 对全部「内置源订阅」（URL 命中 [kBuiltinSubscriptionUrls] 的档案）
/// 按 6 小时节流逐个调用已有的 `refreshProfile`，失败的记入报告，
/// 有镜像地址的再走已有的 `importFromUrl` 以「<源名>（镜像）」另建一份
/// 订阅兜底（上游没有「改订阅地址」的 API，见 FORK-NOTES.md）。
///
/// 本文件不 import AppState（避免与 app_state.dart 循环依赖）：
/// 调用方在 `startBackgroundTasks` 里把档案列表与两个已验证的方法传进来。

/// 传给更新器的一条订阅档案快照（只取更新需要的三个字段）。
class BuiltinProfileRef {
  const BuiltinProfileRef({
    required this.id,
    required this.name,
    required this.url,
    this.lastRefreshAt,
  });

  final String id;

  /// 订阅名：镜像补建时用“<原名>（镜像）”命名，避免每次都叫“镜像”。
  final String name;
  final String url;
  final DateTime? lastRefreshAt;
}

class BuiltinUpdateReport {
  const BuiltinUpdateReport({
    this.checked = 0,
    this.refreshed = 0,
    this.skipped = 0,
    this.failed = const [],
    this.mirrorImported = const [],
  });

  /// 本轮命中 6 小时节流、实际尝试刷新的条数。
  final int checked;

  /// 刷新成功的条数。
  final int refreshed;

  /// 未到 6 小时而跳过的条数。
  final int skipped;

  /// 刷新失败的订阅名（附镜像提示的见 [mirrorImported]）。
  final List<String> failed;

  /// 失败后走镜像另建订阅的源名。
  final List<String> mirrorImported;

  @override
  String toString() {
    return '内置源更新：刷新 $refreshed / 失败 ${failed.length} / '
        '镜像补建 ${mirrorImported.length} / 跳过 $skipped';
  }
}

class BuiltinSourceUpdater extends ChangeNotifier {
  BuiltinSourceUpdater._();

  static final BuiltinSourceUpdater instance = BuiltinSourceUpdater._();

  /// 两次自动更新之间的最小间隔（与 Lightconer / vbskycn 上游的
  /// 6 小时自动更新节奏对齐）。
  static const updateInterval = Duration(hours: 6);

  /// 判定「内置源订阅」的 URL 集合：与
  /// assets/builtin-sources.json 的 tvbox_import_urls 保持一致。
  /// 档案的 url 命中其中之一即视为内置源订阅。
  static const kBuiltinSubscriptionUrls = <String>{
    'https://cdn.jsdelivr.net/gh/Lightconer/TVBox-Sources@main/output/tvbox.json',
    'https://raw.githubusercontent.com/Basic-yao/TVBox/refs/heads/main/yao.json',
    'https://raw.githubusercontent.com/ccdyd/CatVod/main/0707.json',
    'https://raw.githubusercontent.com/ccdyd/CatVod/main/0821.json',
    'https://raw.githubusercontent.com/ccdyd/CatVod/main/0825.json',
    'https://raw.githubusercontent.com/ccdyd/CatVod/main/0826.json',
    'https://raw.githubusercontent.com/ccdyd/CatVod/main/0827.json',
    'https://raw.githubusercontent.com/ccdyd/CatVod/main/js.json',
    'https://6.180189.com/?source=json',
    'https://freed.yuanhsing.cf/tvbox/meowcf.json',
    'https://ghproxy.net/https://raw.githubusercontent.com/Greatwallcorner/CatVodSpider/master/json/config.json',
    'http://www.饭太硬.net/tv',
    'http://肥猫.net/',
    'http://www.y456y.com',
    'http://new.王二小放牛娃.top',
    'http://xhztv.top/dc',
    'http://xhztv.top/4k.json',
    'http://xmbjm.fh4u.org/dc.txt',
    'http://ztha.top/TVBox/GYCK.json',
    'https://ys.cxkjg.cn/api/provide/tvbox',
    'https://raw.liucn.cc/box/m.json',
    'https://szyyds.cn/tv/x.json',
  };

  /// 刷新失败时可尝试的镜像（原地址 → 镜像地址）。
  ///
  /// 注意：这里只记录「可尝试的镜像」，自动换源走的是另建订阅
  /// （importFromUrl），不是原地改地址。
  static const kBuiltinMirrors = <String, String>{
    'https://cdn.jsdelivr.net/gh/Lightconer/TVBox-Sources@main/output/tvbox.json': 'https://raw.githubusercontent.com/Lightconer/TVBox-Sources/main/output/tvbox.json',
    'https://ghproxy.net/https://raw.githubusercontent.com/Greatwallcorner/CatVodSpider/master/json/config.json': 'https://raw.githubusercontent.com/Greatwallcorner/CatVodSpider/master/json/config.json',
  };

  bool get isChecking => _checking;
  bool _checking = false;

  DateTime? get lastCheckAt => _lastCheckAt;
  DateTime? _lastCheckAt;

  String get lastResult => _lastResult;
  String _lastResult = '尚未检查';

  /// 启动时调用一次（由 AppState.startBackgroundTasks 接入）。
  ///
  /// [enabled] 来自 LocalStore 的内置源自动更新开关（默认开）；
  /// 关掉时直接返回，不做任何网络请求。
  /// 节流按各档案的 lastRefreshAt 判断：未满 6 小时跳过。
  Future<BuiltinUpdateReport> maybeUpdate({
    required bool enabled,
    required List<BuiltinProfileRef> profiles,
    required Future<void> Function(String id) refresh,
    required Future<void> Function(String url, {String? name}) importMirror,
  }) async {
    if (!enabled) {
      _lastResult = '自动更新已关闭';
      notifyListeners();
      return const BuiltinUpdateReport();
    }
    return checkNow(
      profiles: profiles,
      refresh: refresh,
      importMirror: importMirror,
    );
  }

  /// 设置页「立即检查更新」按钮调用：忽略 6 小时节流，全部重刷。
  Future<BuiltinUpdateReport> checkNow({
    required List<BuiltinProfileRef> profiles,
    required Future<void> Function(String id) refresh,
    required Future<void> Function(String url, {String? name}) importMirror,
    bool force = false,
  }) async {
    if (_checking) return const BuiltinUpdateReport();
    _checking = true;
    notifyListeners();
    var refreshed = 0;
    var skipped = 0;
    final failed = <String>[];
    final mirrorImported = <String>[];
    final now = DateTime.now();
    try {
      for (final profile in profiles) {
        if (!kBuiltinSubscriptionUrls.contains(profile.url.trim())) {
          continue;
        }
        final last = profile.lastRefreshAt;
        if (!force && last != null && now.difference(last) < updateInterval) {
          skipped++;
          continue;
        }
        try {
          await refresh(profile.id);
          refreshed++;
        } catch (e) {
          failed.add(profile.url);
          AppLog.w('builtin', '内置源刷新失败 ${profile.url}', e);
          final mirror = kBuiltinMirrors[profile.url.trim()];
          if (mirror != null) {
            // 去重：同个镜像地址已有订阅时不再另建，否则每次刷新失败
            // 都多一个订阅，下次启动要刷的就更多，越刷越多直到卡死。
            final mirrorExists = profiles.any((p) => p.url.trim() == mirror);
            if (mirrorExists) continue;
            try {
              await importMirror(mirror, name: '${profile.name}（镜像）');
              mirrorImported.add(profile.url);
            } catch (mirrorError) {
              AppLog.w('builtin', '内置源镜像导入失败 $mirror', mirrorError);
            }
          }
        }
      }
    } finally {
      _checking = false;
      _lastCheckAt = now;
      _lastResult =
          '内置源更新：刷新 $refreshed / 失败 ${failed.length} / '
          '镜像补建 ${mirrorImported.length} / 跳过 $skipped';
      notifyListeners();
    }
    return BuiltinUpdateReport(
      checked: refreshed + failed.length,
      refreshed: refreshed,
      skipped: skipped,
      failed: failed,
      mirrorImported: mirrorImported,
    );
  }
}
