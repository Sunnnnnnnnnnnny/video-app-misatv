import 'dart:convert';

import 'package:flutter/services.dart';

import '../core/logging/app_log.dart';
import '../state/app_state.dart';

/// Fork 内置源：首次启动自动导入。
///
/// 上游 MisaTV 刻意不内置任何源（见 README「本项目不内置任何影视源」）。
/// 本 fork 面向自用，把 `assets/builtin-sources.json` 里的 TVBox 配置
/// 在首次启动（没有任何订阅档案时）逐条走 AppState 已有的
/// `importFromUrl` 导入，多仓合并、墓碑、体检全部复用上游逻辑。
/// 内置源全部是第三方公开配置，本软件不拥有、不运营、不担保其中任何内容。

/// 内置源清单的随包路径（同时要在 pubspec.yaml 的 flutter.assets 里声明）。
const kBuiltinSourcesAsset = 'assets/builtin-sources.json';

/// 内置源清单版本（与 assets/builtin-sources.json 里的 version 对齐）。
/// v1.1.0（2026-12-05）：按用户要求只留剧集/电影/综艺点播源，直播源已全部去掉。
const kBuiltinSourcesVersion = '1.1.0';

class BuiltinSourceEntry {
  const BuiltinSourceEntry({
    required this.id,
    required this.name,
    required this.category,
    required this.type,
    this.url = '',
    this.liveUrl = '',
    this.mirror = '',
    this.priority = 3,
    this.note = '',
  });

  final String id;
  final String name;

  /// vod / live / live+vod。
  final String category;

  /// tvbox-json / iptv-m3u / iptv-txt。
  final String type;

  /// 可直接导入的配置地址；为空表示没有可验证的直链，本条不参与自动导入。
  final String url;

  /// 同源的直播地址（M3U / TXT），在设置 → 直播订阅里另行导入。
  final String liveUrl;
  final String mirror;
  final int priority;
  final String note;

  factory BuiltinSourceEntry.fromJson(Map<String, dynamic> json) {
    return BuiltinSourceEntry(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
      type: (json['type'] ?? '').toString(),
      url: (json['url'] ?? '').toString().trim(),
      liveUrl: (json['live_url'] ?? '').toString().trim(),
      mirror: (json['mirror'] ?? '').toString().trim(),
      priority: json['priority'] is int
          ? json['priority'] as int
          : int.tryParse('${json['priority'] ?? ''}') ?? 3,
      note: (json['note'] ?? '').toString(),
    );
  }
}

class BuiltinSources {
  /// 读随包清单，返回全部条目（含没有直链、只作备查的条目）。
  static Future<List<BuiltinSourceEntry>> load() async {
    final text = await rootBundle.loadString(kBuiltinSourcesAsset);
    final data = jsonDecode(text) as Map<String, dynamic>;
    final list = data['sources'] as List? ?? const [];
    return list
        .whereType<Map>()
        .map((e) => BuiltinSourceEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 可直接走 importFromUrl 自动导入的 TVBox JSON 地址。
  ///
  /// 只收 type == tvbox-json 且 url 以 http(s) 开头的条目；
  /// M3U / TXT 直播源不走这条路（见 assets/builtin-sources.json 的说明）。
  static List<BuiltinSourceEntry> importableTvbox(
    List<BuiltinSourceEntry> entries,
  ) {
    return entries
        .where(
          (e) =>
              e.type == 'tvbox-json' &&
              (e.url.startsWith('http://') || e.url.startsWith('https://')),
        )
        .toList();
  }

  /// 可在设置 → 直播订阅里手动导入的直播地址。
  static List<String> liveImportUrls(List<BuiltinSourceEntry> entries) {
    final urls = <String>[];
    for (final e in entries) {
      if (e.type == 'iptv-m3u' || e.type == 'iptv-txt') {
        if (e.url.startsWith('http')) urls.add(e.url);
      }
      if (e.liveUrl.startsWith('http')) urls.add(e.liveUrl);
    }
    return urls;
  }
}

/// 首次启动自动导入内置源。
///
/// 触发条件只有一个：当前没有任何订阅档案（`state.profiles.isEmpty`）。
/// 每条 TVBox 配置单独走一次 `importFromUrl`，失败的记日志后继续下一条，
/// 不会因为某一条挂掉就整个失败；下次启动时已有档案，不再重复导入。
/// 用户手动删掉全部订阅后重启，会再次导入内置源（见 FORK-NOTES.md）。
Future<void> ensureBuiltinSources(AppState state) async {
  if (state.profiles.isNotEmpty) return;
  late final List<BuiltinSourceEntry> entries;
  try {
    entries = await BuiltinSources.load();
  } catch (e) {
    AppLog.w('builtin', '内置源清单读取失败，跳过首次自动导入', e);
    return;
  }
  final importable = BuiltinSources.importableTvbox(entries);
  var ok = 0;
  var failed = 0;
  // 分批导入：每批 4 条，批间歇 300ms，让主线程有喘息机会。
  // 17 条连续网络探测 + 主 isolate JSON 解析会把主线程占满，低内存手机
  // 上很容易 ANR / 被系统杀掉（上游 #44 同款问题）；每条单独 try/catch，
  // 单条失败不影响其余。
  const batchSize = 4;
  for (var start = 0; start < importable.length; start += batchSize) {
    final end = (start + batchSize).clamp(0, importable.length);
    for (final entry in importable.sublist(start, end)) {
      try {
        await state.importFromUrl(entry.url, name: entry.name);
        ok++;
      } catch (e) {
        failed++;
        AppLog.w('builtin', '内置源导入失败 ${entry.name} ${entry.url}', e);
      }
    }
    if (end < importable.length) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }
  AppLog.i(
    'builtin',
    '内置源首次导入完成 ok=$ok failed=$failed total=${importable.length}',
  );
}
