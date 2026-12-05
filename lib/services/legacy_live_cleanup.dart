import '../core/logging/app_log.dart';
import '../models/site_config.dart';
import '../state/app_state.dart';
import 'builtin_sources.dart';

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

/// v1.x 内置直播源的订阅地址表（取自 v1.0.0 内置源清单的
/// live_import_urls 与各条目的 live_url；v2.0.0 起这些地址不再内置）。
///
/// 注意：这里只收「直播形态」的地址。饭太硬 / 肥猫的点播地址
///（`http://www.饭太硬.net/tv`、`http://肥猫.net/`）不在表里；
/// 它们的直播变体（`.cc/tv`、`.net/tv`）在表里，但有站点的混合配置
/// 仍会被护栏保留（见 [removeLegacyLiveSubscriptions]）。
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
