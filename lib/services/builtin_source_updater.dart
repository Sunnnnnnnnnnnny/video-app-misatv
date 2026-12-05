import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/logging/app_log.dart';
import 'builtin_sources.dart';

/// 内置源自动更新。
///
/// 已有「启动后台静默回源」：`AppState.startBackgroundTasks` 里
/// `_autoRefreshIfDue` 只刷新当前激活订阅。在此基础上，
/// 对全部「内置源订阅」（URL 命中内置源清单的档案）按 6 小时节流
/// 逐个调用已有的 `refreshProfile`，失败的记入报告。
///
/// v2.0.0（2026-12-05）：内置源 URL 集合不再硬编码，调用方从
/// `BuiltinSources.load()`（即 assets/builtin-sources.json，唯一
/// 事实来源）取一次后传进来；镜像补建路径已删除（不存在指向已删除
/// 源的镜像，失败只报告、不另建订阅）。
///
/// 本文件不 import AppState（避免与 app_state.dart 循环依赖）：
/// 调用方在 `startBackgroundTasks` 里把档案列表、内置源 URL 集合
/// 与已验证的方法传进来。

/// 传给更新器的一条订阅档案快照（只取更新需要的三个字段）。
class BuiltinProfileRef {
  const BuiltinProfileRef({
    required this.id,
    required this.name,
    required this.url,
    this.lastRefreshAt,
  });

  final String id;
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
  });

  /// 本轮命中 6 小时节流、实际尝试刷新的条数。
  final int checked;

  /// 刷新成功的条数。
  final int refreshed;

  /// 未到 6 小时而跳过的条数。
  final int skipped;

  /// 刷新失败的订阅地址。
  final List<String> failed;

  @override
  String toString() {
    return '内置源更新：刷新 $refreshed / 失败 ${failed.length} / 跳过 $skipped';
  }
}

class BuiltinSourceUpdater extends ChangeNotifier {
  BuiltinSourceUpdater._();

  static final BuiltinSourceUpdater instance = BuiltinSourceUpdater._();

  /// 内置源订阅地址集合（随包清单，唯一事实来源）：读一次后缓存。
  ///
  /// 这份缓存原先放在 AppState._builtinSubscriptionUrls 里，导致
  /// app_state.dart 必须 import builtin_sources.dart，而后者又需要
  /// AppState 类型，形成循环依赖。缓存挪到这里、且 importDefaultSources
  /// 改为只取档案列表与导入方法后，依赖只有单向：
  /// app_state -> updater -> builtin_sources（不再回指 app_state）。
  static Set<String>? _cachedBuiltinUrls;

  static Future<Set<String>> builtinUrls() async {
    final cached = _cachedBuiltinUrls;
    if (cached != null) return cached;
    try {
      final entries = await BuiltinSources.load();
      final urls = {
        for (final e in BuiltinSources.importableTvbox(entries)) e.url.trim(),
      };
      _cachedBuiltinUrls = urls;
      return urls;
    } catch (e) {
      AppLog.w('builtin', '内置源清单读取失败，跳过本次自动更新', e);
      return const {};
    }
  }

  /// 两次自动更新之间的最小间隔。
  static const updateInterval = Duration(hours: 6);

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
  /// [builtinUrls] 是内置源清单里的订阅地址集合（调用方从
  /// `BuiltinSources.load()` 取，AppState 侧缓存只读一次）；
  /// 档案的 url 命中其中之一即视为内置源订阅。
  /// 节流按各档案的 lastRefreshAt 判断：未满 6 小时跳过。
  Future<BuiltinUpdateReport> maybeUpdate({
    required bool enabled,
    required Set<String> builtinUrls,
    required List<BuiltinProfileRef> profiles,
    required Future<void> Function(String id) refresh,
  }) async {
    if (!enabled) {
      _lastResult = '自动更新已关闭';
      notifyListeners();
      return const BuiltinUpdateReport();
    }
    return checkNow(
      builtinUrls: builtinUrls,
      profiles: profiles,
      refresh: refresh,
    );
  }

  /// 设置页「立即检查更新」按钮调用：忽略 6 小时节流，全部重刷。
  Future<BuiltinUpdateReport> checkNow({
    required Set<String> builtinUrls,
    required List<BuiltinProfileRef> profiles,
    required Future<void> Function(String id) refresh,
    bool force = false,
  }) async {
    if (_checking) return const BuiltinUpdateReport();
    _checking = true;
    notifyListeners();
    var refreshed = 0;
    var skipped = 0;
    final failed = <String>[];
    final now = DateTime.now();
    try {
      for (final profile in profiles) {
        if (!builtinUrls.contains(profile.url.trim())) {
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
        }
      }
    } finally {
      _checking = false;
      _lastCheckAt = now;
      _lastResult =
          '内置源更新：刷新 $refreshed / 失败 ${failed.length} / 跳过 $skipped';
      notifyListeners();
    }
    return BuiltinUpdateReport(
      checked: refreshed + failed.length,
      refreshed: refreshed,
      skipped: skipped,
      failed: failed,
    );
  }
}
