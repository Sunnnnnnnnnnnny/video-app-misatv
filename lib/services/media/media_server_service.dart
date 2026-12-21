import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../../models/media_server.dart';
import '../../models/vod.dart';
import '../../core/app_version.dart';
import '../../core/errors/app_error.dart';
import '../../core/net/app_http.dart';
import '../local_store.dart';
import '../player/media_server_item_identity.dart';

/// Emby / Jellyfin 操作失败（消息直接上屏）。
class MediaServerException implements Exception {
  MediaServerException(this.message);
  final String message;
  @override
  String toString() => message;
}

class MediaServerUserInfo {
  const MediaServerUserInfo({required this.id, this.name = ''});

  final String id;
  final String name;

  static MediaServerUserInfo? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = (map['Id'] ?? map['id'] ?? '').toString();
    if (id.isEmpty) return null;
    return MediaServerUserInfo(
      id: id,
      name: (map['Name'] ?? map['name'] ?? '').toString(),
    );
  }
}

class MediaServerInfo {
  const MediaServerInfo({this.name = '', this.version = '', this.id = ''});
  final String name;
  final String version;
  final String id;
}

/// Emby / Jellyfin 服务器管理 + 浏览 / 搜索 / 播放地址。
///
/// 两者 API 同源：用 `X-Emby-Token` 认证，`/Items` 列条目，
/// 选中条目时才请求 PlaybackInfo，取原始文件（不经转码）。
class MediaServerService {
  MediaServerService(this._store, this._http);

  final LocalStore _store;
  final AppHttp _http;
  List<MediaServer> _servers = const [];

  List<MediaServer> get servers => List.unmodifiable(_servers);
  bool get hasServers => _servers.isNotEmpty;

  void load() {
    _servers = _store.loadMediaServers();
  }

  MediaServer? byId(String id) {
    for (final server in _servers) {
      if (server.id == id) return server;
    }
    return null;
  }

  Future<MediaServer> save(MediaServer server) async {
    final base = _normalizeBase(server.baseUrl);
    if (base.isEmpty) throw MediaServerException('请填写服务器地址');
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(base)) {
      throw MediaServerException('服务器地址需以 http:// 或 https:// 开头');
    }
    var name = server.name.trim();
    if (name.isEmpty) {
      try {
        name = Uri.parse(base).host;
      } catch (_) {
        name = server.kind.label;
      }
    }
    final saved = MediaServer(
      id: server.id.trim().isEmpty
          ? 'media-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
          : server.id.trim(),
      kind: server.kind,
      name: name,
      baseUrl: base,
      apiKey: server.apiKey.trim(),
      userId: server.userId.trim(),
      userName: server.userName.trim(),
    );
    _servers = [
      for (final item in _servers)
        if (item.id != saved.id) item,
      saved,
    ];
    await _store.saveMediaServers(_servers);
    return saved;
  }

  Future<void> remove(String id) async {
    _servers = _servers.where((s) => s.id != id).toList();
    await _store.saveMediaServers(_servers);
  }

  static String _randomId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<String> _authorization(MediaServer server) async {
    const key = 'juju.mediaLibrary.deviceId';
    var device = _store.readString(key);
    if (device == null || !RegExp(r'^[a-f0-9]{32}$').hasMatch(device)) {
      device = _randomId();
      await _store.writeString(key, device);
    }
    final scheme = server.kind == MediaServerKind.emby
        ? 'Emby'
        : 'MediaBrowser';
    final token = server.apiKey.trim();
    if (RegExp(r'["\\\x00-\x1F]').hasMatch(token)) {
      throw MediaServerException('媒体服务器令牌格式错误，请重新登录');
    }
    return '$scheme Client="Liuguang", Device="Liuguang", DeviceId="$device", '
        'Version="$kAppVersion"'
        '${token.isEmpty ? '' : ', Token="$token"'}';
  }

  Future<MediaServerUserInfo?> currentUser(MediaServer server) async {
    try {
      final data = await _get(server, '/Users/Me');
      return MediaServerUserInfo.tryFromJson(data);
    } catch (_) {
      final id = server.userId.trim();
      if (id.isEmpty) return null;
      return MediaServerUserInfo(id: id, name: server.userName);
    }
  }

  /// 账号密码只提交到用户指定的 HTTPS 端点（或本机），不跟随重定向，
  /// 仅把返回的访问令牌和用户身份交给现有的凭据存储。
  Future<MediaServer> signIn(
    MediaServer server, {
    required String username,
    required String password,
  }) async {
    final base = _normalizeBase(server.baseUrl);
    final root = Uri.tryParse(base);
    if (root == null ||
        !root.hasAuthority ||
        root.host.isEmpty ||
        root.userInfo.isNotEmpty ||
        root.hasQuery ||
        root.hasFragment) {
      throw MediaServerException('请填写不含账号、参数和片段的服务器地址');
    }
    const localHosts = {'127.0.0.1', '::1', 'localhost'};
    if (root.scheme != 'https' &&
        !(root.scheme == 'http' && localHosts.contains(root.host))) {
      throw MediaServerException('账号登录需要 HTTPS 地址。本地 HTTP 服务器请使用 API Key');
    }
    final name = username.trim();
    if (name.isEmpty) throw MediaServerException('请填写用户名');
    final client = http.Client();
    try {
      final request =
          http.Request('POST', Uri.parse('$base/Users/AuthenticateByName'))
            ..followRedirects = false
            ..headers.addAll({
              'Content-Type': 'application/json; charset=utf-8',
              'Accept': 'application/json',
              'Authorization': await _authorization(
                server.copyWith(apiKey: ''),
              ),
            })
            ..bodyBytes = utf8.encode(
              jsonEncode({'Username': name, 'Pw': password}),
            );
      const timeout = Duration(seconds: 12);
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.listen((_) {}).cancel();
        throw MediaServerException(
          '登录失败，请核对服务器地址和账号（HTTP ${response.statusCode}）',
        );
      }
      final data = _decodeJson(
        await response.stream.bytesToString().timeout(timeout),
      );
      final token = data?['AccessToken'];
      final user = MediaServerUserInfo.tryFromJson(data?['User']);
      if (token is! String ||
          token.trim().isEmpty ||
          user == null ||
          !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(user.id)) {
        throw MediaServerException('登录响应缺少有效的访问令牌或用户 ID');
      }
      return server.copyWith(
        apiKey: token.trim(),
        userId: user.id,
        userName: user.name.isEmpty ? name : user.name,
      );
    } on MediaServerException {
      rethrow;
    } catch (_) {
      throw MediaServerException('登录失败，请检查服务器地址、证书和网络');
    } finally {
      client.close();
    }
  }

  /// 连通性测试（`/System/Info`）。
  Future<MediaServerInfo> test(MediaServer server) async {
    final data = await _get(server, '/System/Info');
    return MediaServerInfo(
      name: (data['ServerName'] ?? data['Name'] ?? '').toString(),
      version: (data['Version'] ?? '').toString(),
      id: (data['Id'] ?? '').toString(),
    );
  }

  /// 媒体库列表。
  Future<List<MediaLibrary>> libraries(MediaServer server) async {
    final userId = server.userId.trim();
    if (userId.isNotEmpty) {
      final data = await _get(server, '/Users/$userId/Views');
      return _itemsOf(data).map(MediaLibrary.fromJson).toList();
    }
    try {
      final data = await _get(server, '/Library/MediaFolders');
      final list = _itemsOf(data).map(MediaLibrary.fromJson).toList();
      if (list.isNotEmpty) return list;
    } catch (_) {
      // API Key 没有管理权限时回落到通用 Items 查询。
    }
    final data = await _get(
      server,
      '/Items',
      query: const {
        'Recursive': 'true',
        'IncludeItemTypes': 'CollectionFolder',
        'Fields': 'CollectionType',
      },
    );
    return _itemsOf(data).map(MediaLibrary.fromJson).toList();
  }

  /// 列出条目。[parentId] 为空 = 根。
  Future<List<MediaItem>> items(
    MediaServer server, {
    String parentId = '',
    String search = '',
    String includeTypes = 'Movie,Series,Video,BoxSet',
    String sortBy = 'SortName',
    int limit = 200,
  }) async {
    final userId = server.userId.trim();
    final path = userId.isEmpty ? '/Items' : '/Users/$userId/Items';
    final query = <String, String>{
      'Recursive': 'true',
      'IncludeItemTypes': includeTypes,
      'Fields': 'Overview,ProductionYear,PrimaryImageAspectRatio,ImageTags',
      'SortBy': sortBy,
      'SortOrder': 'Ascending',
      'Limit': '$limit',
      'ImageTypeLimit': '1',
      'EnableImageTypes': 'Primary',
      if (parentId.trim().isNotEmpty) 'ParentId': parentId.trim(),
      if (search.trim().isNotEmpty) 'SearchTerm': search.trim(),
    };
    final data = await _get(server, path, query: query);
    return _itemsOf(data).map(MediaItem.fromJson).toList();
  }

  /// 剧集的单集列表（按季 / 集号排序）。
  Future<List<MediaItem>> episodes(MediaServer server, String seriesId) async {
    final userId = server.userId.trim();
    final path = userId.isEmpty ? '/Items' : '/Users/$userId/Items';
    final data = await _get(
      server,
      path,
      query: {
        'ParentId': seriesId,
        'Recursive': 'true',
        'IncludeItemTypes': 'Episode',
        'Fields': 'Overview,ProductionYear,ImageTags',
        'SortBy': 'ParentIndexNumber,IndexNumber',
        'SortOrder': 'Ascending',
        'Limit': '500',
        'ImageTypeLimit': '1',
        'EnableImageTypes': 'Primary',
      },
    );
    return _itemsOf(data).map(MediaItem.fromJson).toList();
  }

  /// 海报地址（没有主图返回空串）。
  String imageUrl(MediaServer server, MediaItem item, {int width = 360}) {
    if (item.imageTag.isEmpty || item.id.isEmpty) return '';
    final base = _normalizeBase(server.baseUrl);
    final query = Uri(
      queryParameters: {
        'maxWidth': '$width',
        'tag': item.imageTag,
        if (server.apiKey.isNotEmpty) 'api_key': server.apiKey,
      },
    ).query;
    return '$base/Items/${Uri.encodeComponent(item.id)}/Images/Primary?$query';
  }

  /// 播放列表和历史记录仅用无凭据的条目地址，不提前为整季创建取流会话。
  String streamUrl(MediaServer server, MediaItem item) {
    final base = _normalizeBase(server.baseUrl);
    return '$base/Videos/${Uri.encodeComponent(item.id)}/stream';
  }

  /// 只信任已保存的服务器。用户选中另一集或重试时重新取该集的源和会话。
  Future<PlayResult> resolveEpisode(String sourceKey, String entryUrl) async {
    final server = sourceKey.startsWith('media:')
        ? byId(sourceKey.substring('media:'.length))
        : null;
    if (server == null) throw MediaServerException('媒体服务器已移除');
    final itemId = mediaServerItemIdFromUrl(entryUrl);
    final entry = Uri.tryParse(entryUrl);
    final base = _normalizeBase(server.baseUrl);
    final root = Uri.tryParse(base);
    if (entry == null ||
        root == null ||
        root.host.isEmpty ||
        (root.scheme != 'https' && root.scheme != 'http') ||
        root.userInfo.isNotEmpty ||
        root.hasQuery ||
        root.hasFragment ||
        entry.scheme != root.scheme ||
        entry.host.isEmpty ||
        entry.origin != root.origin ||
        entry.userInfo.isNotEmpty ||
        itemId.isEmpty ||
        !entry.path.startsWith('${root.path}/')) {
      throw MediaServerException('媒体服务器或条目标识无效，请重新选择');
    }
    final userId = server.userId.trim().isNotEmpty
        ? server.userId.trim()
        : (await currentUser(server))?.id ?? '';
    final path = '/Items/$itemId/PlaybackInfo';
    // Emby 的 GET 要求 UserId；纯管理 API Key 没有对应用户，使用允许省略
    // UserId 的 POST，绝不猜测其他用户的 ID。
    final Map<String, dynamic> info;
    if (server.kind == MediaServerKind.emby && userId.isEmpty) {
      final response = await _post(
        server,
        path,
        body: const {'IsPlayback': true},
      );
      info = _decodeJson(response.body) ?? const {};
    } else {
      info = await _get(
        server,
        path,
        query: {if (userId.isNotEmpty) 'UserId': userId},
      );
    }
    final sources = info['MediaSources'];
    Map? source;
    if (sources is List) {
      for (final candidate in sources.whereType<Map>()) {
        final id = candidate['Id'];
        if (id is! String ||
            id.trim().isEmpty ||
            candidate['RequiresOpening'] == true) {
          continue;
        }
        source ??= candidate;
        if (candidate['SupportsDirectPlay'] == true ||
            candidate['SupportsDirectStream'] == true) {
          source = candidate;
          break;
        }
      }
    }
    if (source == null) {
      throw MediaServerException('服务器未返回可直接播放的媒体源，请检查播放权限');
    }
    final container = (source['Container'] ?? '')
        .toString()
        .split(',')
        .first
        .trim()
        .toLowerCase();
    final ext = RegExp(r'^[a-z0-9]{1,12}$').hasMatch(container)
        ? '.$container'
        : '';
    final session = (info['PlaySessionId'] ?? '').toString().trim();
    final uri = Uri.parse('$base/Videos/$itemId/stream$ext').replace(
      queryParameters: {
        'Static': 'true',
        'MediaSourceId': (source['Id'] as String).trim(),
        'PlaySessionId': session.isEmpty ? _randomId() : session,
      },
    );
    // 使用标准 Authorization，让取流中继在跨域重定向到对象存储时剥离凭据。
    final auth = await _authorization(server);
    if (!identical(byId(server.id), server)) {
      throw MediaServerException('媒体服务器已变更，请重新选择');
    }
    return PlayResult(url: uri.toString(), headers: {'Authorization': auth});
  }

  Future<HttpResponseText> _post(
    MediaServer server,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final base = _normalizeBase(server.baseUrl);
    if (base.isEmpty) throw MediaServerException('服务器地址为空');
    final uri = Uri.parse('$base$path');
    final headers = <String, String>{
      'Accept': 'application/json',
      if (server.apiKey.isNotEmpty) 'X-Emby-Token': server.apiKey,
    };
    try {
      final res = await _http.postJson(
        uri.toString(),
        body: body ?? const {},
        headers: headers,
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw MediaServerException('认证失败：请检查 API Key（HTTP ${res.statusCode}）');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw MediaServerException('服务器返回 HTTP ${res.statusCode}');
      }
      return res;
    } on MediaServerException {
      rethrow;
    } catch (e) {
      throw MediaServerException(describeAppError(e).message);
    }
  }

  Future<Map<String, dynamic>> _get(
    MediaServer server,
    String path, {
    Map<String, String>? query,
  }) async {
    final base = _normalizeBase(server.baseUrl);
    if (base.isEmpty) throw MediaServerException('服务器地址为空');
    final uri = Uri.parse(
      '$base$path',
    ).replace(queryParameters: query == null || query.isEmpty ? null : query);
    final headers = <String, String>{
      'Accept': 'application/json',
      if (server.apiKey.isNotEmpty) 'X-Emby-Token': server.apiKey,
    };
    try {
      final res = await _http.getText(
        uri.toString(),
        headers: headers,
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw MediaServerException('认证失败：请检查 API Key（HTTP ${res.statusCode}）');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw MediaServerException('服务器返回 HTTP ${res.statusCode}');
      }
      final decoded = _decodeJson(res.body);
      if (decoded == null) throw MediaServerException('服务器返回的不是合法 JSON');
      return decoded;
    } on MediaServerException {
      rethrow;
    } catch (e) {
      throw MediaServerException(describeAppError(e).message);
    }
  }

  static Map<String, dynamic>? _decodeJson(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 非 JSON 应答（错误页 / 反向代理 HTML）统一按格式错误处理。
    }
    return null;
  }

  static List<Map<String, dynamic>> _itemsOf(Map<String, dynamic> data) {
    final raw = data['Items'] ?? data['items'];
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  static String _normalizeBase(String raw) =>
      raw.trim().replaceAll(RegExp(r'/+$'), '');
}
