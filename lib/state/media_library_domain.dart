import '../models/media_server.dart';
import '../services/media/local_media_service.dart';
import '../services/media/media_server_service.dart';

/// [MediaLibraryDomain] 需要从宿主（AppState）借用的通知通道。
abstract interface class MediaLibraryDomainHost {
  void notifyListeners();
}

/// 媒体库域：Emby / Jellyfin 服务器与本地媒体目录的增删。
/// 原 AppState 尾段，B5 抽出；行为与通知语义保持不变。
class MediaLibraryDomain {
  MediaLibraryDomain(
    this._host, {
    required this.mediaServers,
    required this.localMedia,
  });

  final MediaLibraryDomainHost _host;
  final MediaServerService mediaServers;
  final LocalMediaService localMedia;

  // ---- 媒体库 ----

  Future<MediaServer> saveMediaServer(MediaServer server) async {
    final saved = await mediaServers.save(server);
    _host.notifyListeners();
    return saved;
  }

  Future<void> removeMediaServer(String id) async {
    await mediaServers.remove(id);
    _host.notifyListeners();
  }

  Future<void> addLocalMediaDir(String dir) async {
    await localMedia.addDir(dir);
    _host.notifyListeners();
  }

  Future<void> removeLocalMediaDir(String dir) async {
    await localMedia.removeDir(dir);
    _host.notifyListeners();
  }
}
