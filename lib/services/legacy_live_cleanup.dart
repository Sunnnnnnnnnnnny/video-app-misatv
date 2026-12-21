import 'dart:convert';

import 'package:meta/meta.dart' show visibleForTesting;

import '../core/logging/app_log.dart';
import '../core/utils/json_utils.dart';
import '../models/site_config.dart';
import '../state/app_state.dart';
import 'builtin_sources.dart';
import 'config_parser.dart';

/// 启动时清理残留的旧直播订阅（v2.0.0 一次性迁移）。
///
/// 背景：v1.x 内置过直播源（Guovin / vbskycn / Lightconer / VMA /
/// Basic-yao 等），Phase 1（c5f1818）删掉了直播 UI 与直播解析，但
/// 已安装设备上的旧直播订阅档案还留在本地，启动后仍显示在订阅列表里。
/// v2.0.0 起 App 只有点播，这些档案没有点播站点、打不开也没有用。
///
/// 删除条件（二者满足其一即删；Phase 1 已删除 isLiveOnly / liveCount
/// 字段，这里不引用它们，只用 URL 表 + 零点播站点判断）：
///   1. 订阅地址在旧直播 URL 表 [kLegacyLiveUrls] 里；
///   2. 点播站点数为 0（`siteCount == 0`）的非多仓订阅。
///
/// 安全护栏（缺一不可，宁可漏删、不可误删正在用的点播源）：
///   - 地址在旧直播表里、但有点播站点的混合配置不删（例如饭太硬
///     `http://www.饭太硬.net/tv` 既有点播站点又有直播行：直播行在
///     直播 UI 删除后已不可达，档案本身继续当点播源用）；
///   - 多仓子仓不删（未加载的子仓 `siteCount == 0` 是正常懒加载状态）；
///   - 内置点播源地址不删（某条内置源若恰好导入出 0 个站点，用户可
///     用「导入默认源」重试，不应被启动清理悄悄删掉）；
///   - 本地导入（地址为空）不删；用户手动删过源 / 加过源的档案不删
///     （墓碑状态丢了就找不回来）。
///
/// 只做本地判断与删档案，不发任何网络请求；没有符合条件的档案时
/// 直接返回，不打扰启动。
Future<int> removeLegacyLiveSubscriptions(AppState state) async {
  final builtinUrls = <String>{};
  try {
    final entries = await BuiltinSources.load();
    for (final e in BuiltinSources.importableTvbox(entries)) {
      builtinUrls.add(e.url.trim());
    }
  } catch (e) {
    // 清单读失败时保守处理：只按旧直播 URL 表删，不碰零站点档案。
    AppLog.w('builtin', '旧直播清理：内置源清单读取失败，只按 URL 表清理', e);
  }
  final strict = builtinUrls.isEmpty;

  final toRemove = <String>[];
  for (final p in state.profiles) {
    final url = p.url.trim();
    if (url.isEmpty) continue;
    if (p.isDepotChild) continue;
    final inLegacyTable = kLegacyLiveUrls.contains(url);
    final hasVodSites = p.siteCount > 0;
    // 混合配置（有站点）一律保留，哪怕地址在旧直播表里。
    if (hasVodSites) continue;
    if (inLegacyTable) {
      toRemove.add(p.id);
      continue;
    }
    if (strict) continue;
    // 零站点、非内置、用户没动过的订阅：旧直播残留或已失效的空订阅。
    if (builtinUrls.contains(url)) continue;
    if (p.deletedSiteKeys.isNotEmpty || p.addedSiteKeys.isNotEmpty) continue;
    toRemove.add(p.id);
  }
  if (toRemove.isEmpty) return 0;
  final removedNames = <String>[];
  for (final id in toRemove) {
    ConfigProfile? profile;
    for (final p in state.profiles) {
      if (p.id == id) {
        profile = p;
        break;
      }
    }
    removedNames.add(profile == null ? id : '${profile.name} (${profile.url})');
    // removeProfile 已处理激活档案被删时的回落（切到第一个点播档案）。
    await state.removeProfile(id);
  }
  AppLog.i(
    'builtin',
    '启动清理旧直播订阅 ${toRemove.length} 条：${removedNames.join('；')}',
  );
  return toRemove.length;
}

/// 启动时清掉已导入档案里的直播站（v3.0.7，用户 2026-12-07 10:39
/// 「直播站直接就过滤」）。
///
/// 背景：v3.0.0 起 parseSite 已过滤非点播站（含直播站），新导入的档案
/// 不会再带直播站；但用户在 v3.0.0 之前导入的旧档案 rawJson 里还留着
/// 直播站条目。激活时重解析会滤掉它们（不进片库 / 选择器 / 审计 /
/// 未检测），可档案上存的 siteCount / report.ok 还是含直播站的旧数，
/// 设置页里「N 站点 · N 可用」一直虚高。启动时把 rawJson 里的直播站
/// 条目直接删掉、重算 siteCount、落盘，一次清干净，不用等用户重导。
///
/// 做法仿照 AppState._pruneDeletedSites：lenient 解析 rawJson，只删
/// sites 里命中 [ConfigParser.isLiveSite] 的条目，其余原样重编码；任何
/// 一步失败就整条档案不动（宁可漏清、不可改坏用户数据）。返回清掉的
/// 直播站点总数（0 = 没有要清的）。
///
/// 安全护栏（宁可漏清、不可误删）：
///   - rawJson 为空的多仓懒子仓不碰；
///   - 没有直播站的档案不动（不重写 rawJson、不改 siteCount）；
///   - 只删站，不删档案：清完变 0 站点的档案留着，下次启动由
///     [removeLegacyLiveSubscriptions] 的零站点规则再处理；
///   - siteCount 按新 rawJson 重解析 + 墓碑（deletedSiteKeys）重算，
///     与导入时 siteCount = effective.sites.length 同口径；重解析失败
///     时才按「旧数减去清掉的带 key 站点」估。
Future<int> removeLiveSitesFromImportedProfiles(AppState state) async {
  var removedTotal = 0;
  var changed = false;
  final next = <ConfigProfile>[];
  for (final p in state.profiles) {
    if (p.rawJson.trim().isEmpty) {
      next.add(p);
      continue;
    }
    final pruned = _pruneLiveSites(p.rawJson);
    if (pruned == null) {
      next.add(p);
      continue;
    }
    removedTotal += pruned.removedKeys.length;
    changed = true;
    var siteCount = p.siteCount;
    try {
      final parsed = ConfigParser.parse(
        pruned.json,
        baseUrl: p.resolveBaseUrl,
        jarReady: state.jarReady,
      );
      siteCount = parsed.config.sites
          .where((s) => !p.deletedSiteKeys.contains(s.key))
          .length;
    } catch (_) {
      // 重解析失败时保守估算：只扣清掉的带 key 站点里不在墓碑里的。
      final tombstoned = pruned.removedKeys
          .where((k) => p.deletedSiteKeys.contains(k))
          .length;
      siteCount = (p.siteCount - (pruned.removedKeys.length - tombstoned))
          .clamp(0, p.siteCount);
    }
    next.add(p.copyWith(rawJson: pruned.json, siteCount: siteCount));
  }
  if (!changed) return 0;
  state.profiles = next;
  await state.persistProfiles();
  AppLog.i('builtin', '启动清理已导入档案里的直播站 $removedTotal 个');
  return removedTotal;
}

/// 从订阅正文里删掉直播站条目（只改 sites 数组，其余不动）。
///
/// 解析失败 / 没有直播站时返回 null（调用方不动原档案）。
/// [removedKeys] 只记带 key 的条目：没 key 的条目解析不成站点，本来
/// 也不计入 siteCount，清理总数只按带 key 的算。
({String json, List<String> removedKeys})? _pruneLiveSites(String rawJson) {
  try {
    final decoded = parseJsonLenient(rawJson);
    if (decoded is! Map) return null;
    final root = Map<String, dynamic>.from(decoded);
    final sites = root['sites'];
    if (sites is! List) return null;
    final keep = <dynamic>[];
    final removedKeys = <String>[];
    for (final item in sites) {
      if (item is Map) {
        final m = Map<String, dynamic>.from(item);
        final name = (m['name'] ?? m['key'] ?? '').toString();
        final api = (m['api'] ?? '').toString();
        if (ConfigParser.isLiveSite(api: api, name: name)) {
          final key = (m['key'] ?? '').toString().trim();
          if (key.isNotEmpty) removedKeys.add(key);
          continue;
        }
      }
      keep.add(item);
    }
    if (keep.length == sites.length) return null;
    root['sites'] = keep;
    return (
      json: const JsonEncoder.withIndent('  ').convert(root),
      removedKeys: removedKeys,
    );
  } catch (_) {
    return null;
  }
}

/// v1.x 内置直播源的订阅地址表（取自 v1.0.0 内置源清单的
/// live_import_urls 与各条目的 live_url；v2.0.0 起这些地址不再内置）。
///
/// 注意：这里只收「直播形态」的地址。饭太硬 / 肥猫的点播地址
///（`http://www.饭太硬.net/tv`、`http://肥猫.net/`）不在表里；
/// 它们的直播变体（`.cc/tv`、`.net/tv`）在表里，但有站点的混合配置
/// 仍会被护栏保留（见 [removeLegacyLiveSubscriptions]）。
@visibleForTesting
const kLegacyLiveUrls = <String>{
  // Guovin iptv-api。
  'https://raw.githubusercontent.com/Guovin/iptv-api/gd/output/ipv4/result.m3u',
  'https://raw.githubusercontent.com/Guovin/iptv-api/gd/output/ipv6/result.m3u',
  // vbskycn IPTV。
  'https://live.zbds.top/tv/iptv4.m3u',
  'https://live.zbds.top/tv/iptv4.txt',
  'https://live.zbds.top/tv/iptv6.m3u',
  'https://live.zbds.top/tv/iptv6.txt',
  // Lightconer 直播。
  'https://cdn.jsdelivr.net/gh/Lightconer/TVBox-Sources@main/output/live.m3u',
  'https://cdn.jsdelivr.net/gh/Lightconer/TVBox-Sources@main/output/live.txt',
  // VMA 直播。
  'https://pan.vma.cc/down.php/f83b92a24d61858666f13c5db938a292.txt',
  // Basic-yao 直播。
  'https://raw.githubusercontent.com/Basic-yao/TVBox/refs/heads/main/live.m3u',
  'https://raw.githubusercontent.com/Basic-yao/TVBox/refs/heads/main/live.txt',
  // 饭太硬 / 肥猫的直播变体地址。
  'http://www.饭太硬.cc/tv',
  'http://肥猫.net/tv',
};
