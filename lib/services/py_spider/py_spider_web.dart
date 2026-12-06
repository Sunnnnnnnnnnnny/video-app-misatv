import '../../models/site_config.dart';
import '../../models/vod.dart';

/// Web 版没有嵌入式 Python 运行时；接口保持与 IO 版一致。
class PySpiderService {
  PySpiderService({Map<String, String> Function()? driveTokens});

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

  Future<PlayResult?> play(
    SourceBean site,
    String flag,
    String id, {
    List<String> vipFlags = const [],
  }) async => null;

  Future<void> shutdown() async {}
}
