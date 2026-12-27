import '../../models/site_config.dart';
import '../../models/spider_dialog.dart';
import '../../models/vod.dart';

typedef SpiderPlaybackDialogPresenter = Future<void> Function(
  SpiderDialogEvent dialog,
  SpiderDialogHost host,
  Future<void> dismissed,
);

/// Web has no local JVM playback dialog bridge; keep the conditional-export API compatible.
void setSpiderPlaybackDialogPresenter(
  SpiderPlaybackDialogPresenter presenter,
) {}

/// Web 版没有 JVM，JAR 蜘蛛不可用；接口保持与 IO 版一致。
class JarSpiderService {
  JarSpiderService({
    Object? runtime,
    Map<String, String> Function()? driveTokens,
    Map<String, String> Function()? driveSeed,
    Object? http,
    this.refreshDriveSession,
  });

  Future<void> Function(String provider)? refreshDriveSession;

  /// 网盘「免登录直链」开关（Web 版没有蜘蛛，保持接口一致）。
  bool Function()? guestDriveEnabled;

  Future<void> resetDriveState() async {}

  Future<void> stopPlayback() async {}

  bool supportsWindowsNativePlaybackScan(String flag) => false;

  String globalJar = '';

  /// Web 版没有 JVM：没有转换产物、也不会转换；接口保持与 IO 版一致。
  Future<bool> isJarConverted(SourceBean site) async => false;

  /// Web 版没有 JVM：没有在途转换；接口保持与 IO 版一致。
  bool isJarConverting(SourceBean site) => false;

  Future<CmsResult> home(SourceBean site) async => const CmsResult();

  Future<CmsResult> category(
    SourceBean site,
    String tid,
    String pg,
    Map<String, String> filters,
  ) async => const CmsResult();

  Future<VodDetail?> detail(SourceBean site, String id) async => null;

  Future<List<VodItem>> search(SourceBean site, String keyword) async =>
      const [];

  /// Web 版没有 serve host：没有正在跑的搜索调用可取消、可计数。
  int get activeSearchCount => 0;

  int? get searchPoolLimit => null;

  Future<void> cancelSiteSearch(String siteKey) async {}

  Future<PlayResult?> play(
    SourceBean site,
    String flag,
    String id, {
    List<String> vipFlags = const [],
  }) async => null;

  Future<String> action(SourceBean site, String action) async => '';

  Future<void> refreshCachedJars(
    SiteConfig config, {
    bool force = true,
  }) async {}

  /// Web 版没有壳内取流进程，探针直接视为就绪。
  Future<bool> warmUpLocalPlayUrl(
    String url, {
    Duration timeout = const Duration(seconds: 20),
  }) async => true;
}
