import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../models/site_config.dart';
import '../../models/vod.dart';
import 'spider_failure.dart';

/// JAR 蜘蛛的纯逻辑（B6b 从 jar_spider.dart 外抽）：无状态、可单测的
/// 判定/拼装/合成函数与数据类。jar_spider.dart import 并 re-export
/// 本文件，原有 import 路径与调用点零改动；进程/dex/扫码桥本体与
/// `_invoke` 时序仍在 JarSpiderService 里，未动。

/// 首页条目去重合并：把 `homeVideoContent` 的条目并进 `homeContent` 的条目，
/// 按「名字 + action」去重，别丢项（有的蜘蛛把配置入口放在 homeVideoContent）。
///
/// 桌面与安卓共用同一份逻辑，避免同一蜘蛛源两端首页条目不一致。
/// 保持 [base] 原有顺序，新增条目按 [extra] 顺序追加；返回新列表。
List<VodItem> mergeHomeItems(List<VodItem> base, List<VodItem> extra) {
  final merged = [...base];
  final seen = merged.map((e) => '${e.name}|${e.action}').toSet();
  for (final item in extra) {
    if (seen.add('${item.name}|${item.action}')) merged.add(item);
  }
  return merged;
}

/// 下载到的内容 md5 与订阅声明不一致（通常是 CDN 回了错误页），可重连重试。
class JarChecksumException implements Exception {
  const JarChecksumException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 是否是「看起来能用」的蜘蛛 JAR：必须是 zip，且含 class / dex / 原生库 / assets。
///
/// 订阅里的 md5 经常是作者打包时的旧值，CDN 每次重打包都会变；用它区分
/// 「源站重新打包的正常 JAR」和「下到了错误页 / 空包」。
bool isSpiderJarBytes(List<int> bytes) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final name = entry.name.toLowerCase();
      if (name.endsWith('.class') ||
          name.endsWith('.dex') ||
          name.endsWith('.so') ||
          name.endsWith('.guard') ||
          name.startsWith('assets/')) {
        return true;
      }
    }
  } catch (_) {
    // 不是 zip / 文件损坏
  }
  return false;
}

/// 壳类是否属于嗷呜系（`*Amns` 或类名含 `Aowu`）。
///
/// 不能按整包判断：wex 聚合 jar 里同时有 `WoggGuard`（wex）和 `WoggAmns`
/// （嗷呜），按包扫会把 wex 源也挂上嗷呜影子类。
bool isAowuShellClass(String className) {
  final simple = className.replaceAll('/', '.').split('.').last.toLowerCase();
  return simple.endsWith('amns') || simple.contains('aowu');
}

/// 线路名 / 失败文案是否指向哔哩哔哩（`B站` / `哔哩` / `bilibili`）。
///
/// 单独抽成顶层函数：`_driveProviderFromFlag` 里 UC 用的是 `contains('uc')`，
/// 而 `bilibili` 不含 `uc`，B 站线路会一路落到 null，导致「Cookie 过期后刷新
/// 会话再重试」永远触发不到。抽出来也便于单测覆盖。
bool looksLikeBiliFlag(String flag) {
  if (flag.contains('哔哩') || RegExp(r'[Bb]\s*站').hasMatch(flag)) return true;
  final lower = flag.toLowerCase();
  return lower.contains('bilibili') ||
      RegExp(r'(^|[^a-z])bili([^a-z]|$)').hasMatch(lower);
}

/// 随包「真实实现」与订阅壳版本不匹配时的典型错误。
///
/// 这些错误继续跑只会得到空内容 / 难懂 NPE；命中后应改用解包 payload。
bool isJarShimMissMessage(String message) {
  return message.contains('ClassNotFoundException') ||
      message.contains('NoClassDefFoundError') ||
      message.contains('UnsatisfiedLinkError') ||
      message.contains('NoSuchMethodError') ||
      message.contains('ExceptionInInitializerError') ||
      message.contains('VerifyError') ||
      message.contains('ShellShim') ||
      message.contains('加固壳解包失败') ||
      message.contains('app-api-verify-sign') ||
      message.contains('Empty key') ||
      message.contains('JSONObject text must begin') ||
      message.contains('无真实实现可加载') ||
      (message.contains('getSharedPreferences') &&
          message.contains('is null')) ||
      (message.contains('Spider.init') && message.contains('is null'));
}

/// 网盘负缓存的 key：网盘商 + 分享描述符前 96 字符。
///
/// 抽成顶层函数是为了能单测：它决定「同一集再点时能不能跳过必然失败的原生解链」，
/// key 一变（比如把截断长度改小）就会出现「第一次 -7、第二次还 -7」的重复白等。
String driveShareKey(String provider, String id) {
  final t = id.trim();
  return '$provider|${t.length > 96 ? t.substring(0, 96) : t}';
}

String jarWarmKeyOf(SourceBean site) =>
    '${site.key}\u0000${site.jar}\u0000${site.api}';

bool jarRetryableFirstHomeCall(Object error) {
  final kind = classifySpiderFailure(error).kind;
  return kind != SpiderFailureKind.accessDenied &&
      kind != SpiderFailureKind.needsExt &&
      kind != SpiderFailureKind.runtimeMissing;
}

bool jarLooksLikeDriveApiError(String message) {
  return message.contains('JSONObject["data"] not found') ||
      message.contains('JSONException') ||
      message.contains('shareInfo') ||
      message.contains('转存失败');
}

String? jarDriveProviderFromFlag(String flag) {
  final lower = flag.toLowerCase();
  if (flag.contains('夸克') || lower.contains('quark')) return 'quark';
  if (flag.contains('UC') || lower.contains('uc')) return 'uc';
  if (flag.contains('百度') || lower.contains('baidu')) return 'baidu';
  if (looksLikeBiliFlag(flag)) return 'bili';
  if (RegExp(r'(^|[^0-9])115([^0-9]|$)').hasMatch(flag)) return '115';
  if (flag.contains('迅雷') ||
      lower.contains('xunlei') ||
      lower.contains('thunder')) {
    return 'thunder';
  }
  if (flag.contains('光鸭') || flag.contains('光雅') || lower.contains('guangya')) {
    return 'guangya';
  }
  return null;
}

bool jarIsDeadLocalPlayUrl(String url) {
  final lower = url.toLowerCase();
  if (!lower.contains('127.0.0.1') && !lower.contains('localhost')) {
    return false;
  }
  return lower.contains('/chunk') || lower.contains('/proxy');
}

/// 是否是壳内自带取流服务的本机 `/chunk` 地址。
bool jarIsLocalChunkPlayUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'http') return false;
  final host = uri.host.toLowerCase();
  if (host != '127.0.0.1' && host != 'localhost') return false;
  return uri.path == '/chunk';
}

/// 把壳给的 `/chunk` 地址按实测最优的 `thread` / `chunk` 重写。
///
/// 加固壳自己决定并发与分片大小，写死在 `MyPan$*MineProvider`：
/// 会员 `thread=32 / chunk=64(KB)`，非会员 `thread=16 / chunk=512`。
/// 而服务端（`merge.j.c`）把 thread 夹到 [1,10]、chunk 当 KB 用 ——
/// 壳发 16/32 都被砍成 10，白白浪费并发；chunk=64KB 更是过小。
///
/// 实测同一夸克直链（thread 固定 10，chunk 按 KB）：
///   256 -> 6.8 MB/s · 512 -> 13.0 · 1024 -> 19.1 · 2048 -> 25.9 · 4096 -> 17.0
///
/// 只改 `thread` / `chunk` 两个参数，其余（id、签名等）**按原始字节保留**。
/// 不能用 `Uri.replace(queryParameters:)` 重建：它会重新编码其它参数
/// （实测 `sign=a/b+c=` 会变成 `a%2Fb+c%3D`），壳若对原始 query 验签会直接播不了。
/// 不是本机 `/chunk` 或缺少 `chunk` 参数时原样返回。
String jarTuneChunkUrl(String url) {
  if (!jarIsLocalChunkPlayUrl(url)) return url;
  final trimmed = url.trim();
  final qIndex = trimmed.indexOf('?');
  if (qIndex < 0) return url;
  final hashIndex = trimmed.indexOf('#', qIndex + 1);
  final query = hashIndex < 0
      ? trimmed.substring(qIndex + 1)
      : trimmed.substring(qIndex + 1, hashIndex);
  if (query.isEmpty) return url;
  final parts = query.split('&');
  var hasChunk = false;
  var hasThread = false;
  for (var i = 0; i < parts.length; i++) {
    final pair = parts[i];
    final eq = pair.indexOf('=');
    final key = eq < 0 ? pair : pair.substring(0, eq);
    if (key == 'chunk') {
      hasChunk = true;
      parts[i] = 'chunk=$jarChunkKb';
    } else if (key == 'thread') {
      hasThread = true;
      parts[i] = 'thread=$jarChunkThreads';
    }
  }
  // 没有 chunk 参数说明不是这套壳的 /chunk 形态，不动。
  if (!hasChunk) return url;
  if (!hasThread) parts.add('thread=$jarChunkThreads');
  final suffix = hashIndex < 0 ? '' : trimmed.substring(hashIndex);
  return '${trimmed.substring(0, qIndex + 1)}${parts.join('&')}$suffix';
}

/// 服务端把 thread 夹到 1..10，直接给上限。
const int jarChunkThreads = 10;

/// 分片大小（KB）：实测 2MB 最快（见 tuneChunkUrl 注释里的对照表）。
const int jarChunkKb = 2048;

int jarHeaderEndIndex(List<int> bytes) {
  for (var i = 0; i + 3 < bytes.length; i++) {
    if (bytes[i] == 13 &&
        bytes[i + 1] == 10 &&
        bytes[i + 2] == 13 &&
        bytes[i + 3] == 10) {
      return i;
    }
  }
  return -1;
}

/// 合成 jar 的纯逻辑（单测可直接喂临时文件）。
Uint8List? jarBuildPayloadShim({
  required File payload,
  required Map<String, File> patched,
  bool excludeAowuCrypto = false,
}) {
  try {
    final source = ZipDecoder().decodeBytes(payload.readAsBytesSync());
    final archive = Archive();
    const awInit = 'com/github/catvod/spider/AwInit.class';
    const myCrypto = 'com/github/catvod/spider/MyCrypto.class';
    // 嗷呜系载荷自带**真实** AwInit（init/context/get，>1 KB），它同时也是宿主
    // 上下文单例；只有极小（<1 KB）的占位 AwInit 才需要用下面的 show 垫片替换。
    final hasRealAwInit = source.files.any(
      (f) => f.isFile && f.name == awInit && f.size > 1024,
    );
    for (final f in source.files) {
      if (!f.isFile) continue;
      final name = f.name;
      if (name == awInit && !hasRealAwInit) continue;
      if (excludeAowuCrypto && name == myCrypto) continue;
      final override = patched[name];
      final data = override != null
          ? override.readAsBytesSync()
          : f.readBytes();
      if (data == null) continue;
      archive.addFile(ArchiveFile.bytes(name, data));
    }
    for (final entry in patched.entries) {
      if (entry.key == awInit) continue;
      if (excludeAowuCrypto && entry.key == myCrypto) continue;
      if (archive.files.any((f) => f.name == entry.key)) continue;
      archive.addFile(
        ArchiveFile.bytes(entry.key, entry.value.readAsBytesSync()),
      );
    }
    // 新版 libdecjni 的 JNI_OnLoad 会反射调用 AwInit.show(String)V，
    // 而载荷自带的 AwInit 只有构造函数 → 补一个空实现，native 装载才能走完。
    // 嗷呜载荷的 AwInit 是真实类（含 init/context），必须保留原类。
    if (!hasRealAwInit) {
      archive.addFile(ArchiveFile.bytes(awInit, jarAwInitStub()));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  } catch (_) {
    return null;
  }
}

/// `AwInit` 的最小合法 class（Java 6）：只保留默认构造函数，并补
/// `public static void show(String)` 空实现。
Uint8List jarAwInitStub() {
  final out = <int>[0xca, 0xfe, 0xba, 0xbe, 0x00, 0x00, 0x00, 0x32, 0x00, 0x0c];
  void utf8Text(String text) {
    final bytes = utf8.encode(text);
    out.addAll([
      0x01,
      (bytes.length >> 8) & 0xff,
      bytes.length & 0xff,
      ...bytes,
    ]);
  }

  utf8Text('com/github/catvod/spider/AwInit');
  out.addAll([0x07, 0x00, 0x01]);
  utf8Text('java/lang/Object');
  out.addAll([0x07, 0x00, 0x03]);
  utf8Text('<init>');
  utf8Text('()V');
  utf8Text('Code');
  utf8Text('show');
  utf8Text('(Ljava/lang/String;)V');
  out.addAll([0x0c, 0x00, 0x05, 0x00, 0x06]);
  out.addAll([0x0a, 0x00, 0x02, 0x00, 0x0a]);
  out.addAll([
    0x00,
    0x21,
    0x00,
    0x02,
    0x00,
    0x04,
    0x00,
    0x00,
    0x00,
    0x00,
    0x00,
    0x02,
  ]);
  // <init>()V：aload_0 / invokespecial #11 / return
  out.addAll([
    0x00,
    0x01,
    0x00,
    0x05,
    0x00,
    0x06,
    0x00,
    0x01,
    0x00,
    0x07,
    0x00,
    0x00,
    0x00,
    0x11,
    0x00,
    0x01,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x05,
    0x2a,
    0xb7,
    0x00,
    0x0b,
    0xb1,
    0x00,
    0x00,
    0x00,
    0x00,
  ]);
  // show(String)V：直接 return
  out.addAll([
    0x00,
    0x09,
    0x00,
    0x08,
    0x00,
    0x09,
    0x00,
    0x01,
    0x00,
    0x07,
    0x00,
    0x00,
    0x00,
    0x0d,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0xb1,
    0x00,
    0x00,
    0x00,
    0x00,
  ]);
  out.addAll([0x00, 0x00]);
  return Uint8List.fromList(out);
}

class JarProcResult {
  const JarProcResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.timedOut,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
}

/// DEX 超限字符串预修补的临时产物：转换输入 jar + 还原用 sidecar。
class JarDexPrepatch {
  const JarDexPrepatch(this.jar, this.sidecar);

  final File jar;
  final File sidecar;

  /// 清理临时文件；占用中就留到下次启动的缓存清理。
  void dispose() {
    for (final f in [jar, sidecar]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }
}

/// 一次 `action` 调用的完整结果。
///
/// [hasAction]：蜘蛛类是否实现了 `action(String)`（没实现就什么都不该发生）。
/// [dialogShown]：调用后进程里是否新增了窗口，即蜘蛛自己弹了原生对话框。
/// [activityAvailable]：壳的 `Init.getActivity()` 能否拿到当前 Activity（诊断用：
/// 拿不到时蜘蛛弹不出对话框）。
class JarActionOutcome {
  const JarActionOutcome({
    required this.text,
    required this.hasAction,
    required this.dialogShown,
    this.activityAvailable = false,
  });

  /// `action` 的原始返回（web / msg 就在里面）。
  final String text;

  final bool hasAction;
  final bool dialogShown;
  final bool activityAvailable;
}

class JarPlaybackScanAttempt {
  JarPlaybackScanAttempt({
    required this.sourceKey,
    required this.interactiveScan,
  });

  final String sourceKey;
  final bool interactiveScan;
  bool cancelled = false;
}
