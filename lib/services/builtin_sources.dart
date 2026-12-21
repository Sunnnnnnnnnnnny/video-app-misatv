import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart' show visibleForTesting;

import '../core/logging/app_log.dart';
import '../models/site_config.dart';

/// 内置源：手动导入默认源（v2.0.0 起不再自动导入）。
///
/// 本应用面向自用，把 `assets/builtin-sources.json` 里的 TVBox 配置
/// 由用户在设置页手动点「导入默认源」逐条走 AppState 已有的
/// `importFromUrl` 导入，多仓合并、墓碑、体检全部复用已有逻辑。
/// 内置源全部是第三方公开配置，本软件不拥有、不运营、不担保其中任何内容。
///
/// v2.0.0（2026-12-05）：删除首次启动自动导入（旧的自动导入函数
/// 已删除，启动不再导入任何源）；导入改为手动触发，逐条上报进度，
/// 失败的源名逐条记录并返回，永不静默跳过（王二小等猫源在原项目
/// 1.4.0/1.5.0 已知导入失败，见原项目 #45/#53）。

/// 内置源清单的随包路径（同时要在 pubspec.yaml 的 flutter.assets 里声明）。
const kBuiltinSourcesAsset = 'assets/builtin-sources.json';

/// 内置源清单版本（与 assets/builtin-sources.json 里的 version 对齐）。
/// v2.0.0（2026-12-05）：只留剧集/电影/综艺点播源，无任何直播源；
/// 清单是内置源的唯一事实来源（single source of truth）。
/// v3.0.9（2026-12-15）：新增 qist（qist/tvbox 的 jsm 合集，每日
/// bot 自动维护），清单从 13 条变 14 条。
/// v3.1.0（2026-12-15）：应用改名流光，清单 app 字段同步，源条目不变。
@visibleForTesting
const kBuiltinSourcesVersion = '3.1.0';

class BuiltinSourceEntry {
  const BuiltinSourceEntry({
    required this.id,
    required this.name,
    required this.category,
    required this.type,
    this.url = '',
    this.priority = 3,
    this.note = '',
    this.repo = '',
  });

  final String id;
  final String name;

  /// vod（v2.0.0 起只含点播源）。
  final String category;

  /// tvbox-json。
  final String type;

  /// 可直接导入的配置地址；为空表示没有可验证的直链，本条不参与导入。
  final String url;
  final int priority;
  final String note;

  /// 来源仓库地址（仅作备查）。
  final String repo;

  factory BuiltinSourceEntry.fromJson(Map<String, dynamic> json) {
    return BuiltinSourceEntry(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
      type: (json['type'] ?? '').toString(),
      url: (json['url'] ?? '').toString().trim(),
      priority: json['priority'] is int
          ? json['priority'] as int
          : int.tryParse('${json['priority'] ?? ''}') ?? 3,
      note: (json['note'] ?? '').toString(),
      repo: (json['repo'] ?? '').toString().trim(),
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

  /// 可直接走 importFromUrl 导入的 TVBox JSON 地址。
  ///
  /// 只收 type == tvbox-json 且 url 以 http(s) 开头的条目。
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

  /// 可导入的默认源总数（导入进度初始文案用，与 [importDefaultSources]
  /// 里的 total 同源，避免写死数字后清单一改就对不上）。
  static Future<int> importableCount() async {
    final entries = await load();
    return importableTvbox(entries).length;
  }
}

/// 手动导入默认源的结果：导入 / 跳过（已存在）/ 失败的逐条统计。
///
/// 失败的源名必须逐条列出、逐条记日志，永不静默跳过（王二小等猫源
/// 在原项目 1.4.0/1.5.0 已知导入失败，见原项目 #45/#53）。
class ImportDefaultSourcesResult {
  const ImportDefaultSourcesResult({
    required this.total,
    required this.imported,
    required this.skipped,
    required this.failedNames,
  });

  /// 清单里可导入的条目总数。
  final int total;

  /// 本次新导入的条数。
  final int imported;

  /// 已存在订阅而跳过的条数。
  final int skipped;

  /// 导入失败的源名（与清单里的 name 一致，便于用户逐条重试）。
  final List<String> failedNames;

  /// 导入失败的条数。
  int get failed => failedNames.length;

  @override
  String toString() {
    return '默认源导入：导入 $imported / 跳过 $skipped / 失败 $failed';
  }
}

/// 手动导入默认源（设置页「导入默认源」按钮调用，启动时不调用）。
///
/// 已存在相同订阅地址（或该地址已是某多仓的仓库地址）的条目跳过；
/// 每条 TVBox 配置单独走一次 `importFromUrl`，失败的记日志后继续下一条，
/// 不会因为某一条挂掉就整个失败；失败的源名全部收集在结果里返回。
/// 分批导入：每批 4 条，批间歇 300ms，让主线程有喘息机会。
/// 多仓只启用第一个子仓，其余子仓保持未加载、切换时才拉取（见
/// AppState._importDepot，原项目 #44 的 ANR 根因：一次性展开全部子仓）。
///
/// 刻意不直接拿 AppState：只取导入需要的档案列表与导入方法，
/// 让本文件不 import app_state.dart，避免与之循环依赖
/// （app_state.dart -> builtin_source_updater.dart -> 本文件）。
Future<ImportDefaultSourcesResult> importDefaultSources(
  List<ConfigProfile> profiles,
  Future<void> Function(String url, {String? name}) importFromUrl, {
  void Function(int current, int total, String name)? onProgress,
}) async {
  final entries = await BuiltinSources.load();
  final importable = BuiltinSources.importableTvbox(entries);
  final total = importable.length;

  // 去重依据：已存在订阅的地址，以及已导入多仓的仓库地址
  //（多仓导入后档案里只有子仓地址，仓库地址本身不在档案 url 里）。
  final existingUrls = <String>{for (final p in profiles) p.url.trim()};
  final existingDepotIds = <String>{
    for (final p in profiles)
      if (p.depotId.trim().isNotEmpty) p.depotId.trim(),
  };

  var imported = 0;
  var skipped = 0;
  final failedNames = <String>[];
  const batchSize = 4;
  for (var start = 0; start < importable.length; start += batchSize) {
    final end = (start + batchSize).clamp(0, importable.length);
    for (var i = start; i < end; i++) {
      final entry = importable[i];
      onProgress?.call(i + 1, total, entry.name);
      if (existingUrls.contains(entry.url.trim()) ||
          existingDepotIds.contains(entry.url.trim())) {
        skipped++;
        continue;
      }
      try {
        await importFromUrl(entry.url, name: entry.name);
        imported++;
      } catch (e) {
        // 失败逐条记日志、逐条进结果：王二小这类已知易失败的源
        // 绝不能静默跳过，用户要在界面上看到它失败了。
        failedNames.add(entry.name);
        AppLog.w('builtin', '默认源导入失败 ${entry.name} ${entry.url}', e);
      }
    }
    if (end < importable.length) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }
  final result = ImportDefaultSourcesResult(
    total: total,
    imported: imported,
    skipped: skipped,
    failedNames: failedNames,
  );
  AppLog.i('builtin', '默认源手动导入完成 $result');
  return result;
}
