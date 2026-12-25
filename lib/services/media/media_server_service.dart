import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../../models/media_server.dart';
import '../../models/subtitle_sidecar.dart';
import '../../models/vod.dart';
import '../../core/app_version.dart';
import '../../core/errors/app_error.dart';
import '../../core/net/app_http.dart';
import '../local_store.dart';
import '../player/media_server_item_identity.dart';

/// Emby / Jellyfin 操作失败（消息直接上屏）。
class MediaServerException implements Exception {
  MediaServerException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  bool get isAuthError => statusCode == 401 || statusCode == 403;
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
/// 两者 API 同源：按服务端类型发送 Authorization，`/Items` 列条目，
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

  static String _token(MediaServer server) {
    final token = server.apiKey.trim();
    if (RegExp(r'["\\\x00-\x1F]').hasMatch(token)) {
      throw MediaServerException('媒体服务器令牌格式错误，请重新登录');
    }
    return token;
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
    final token = _token(server);
    return '$scheme Client="Liuguang", Device="Liuguang", DeviceId="$device", '
        'Version="$kAppVersion"'
        '${token.isEmpty ? '' : ', Token="$token"'}';
  }

  // 浏览、PlaybackInfo 使用与登录相同的设备身份。
  // 保留旧服务识别的令牌头，不能只依赖它，部分 Jellyfin 已关闭旧认证。
  Future<Map<String, String>> _apiHeaders(MediaServer server) async {
    final token = server.apiKey.trim();
    return {
      'Accept': 'application/json',
      if (token.isNotEmpty) ...{
        'Authorization': await _authorization(server),
        'X-Emby-Token': token,
      },
    };
  }

  static MediaServerException _httpFailure(MediaServer server, int status) {
    final kind = server.kind.label;
    final message = switch (status) {
      401 when server.userName.isNotEmpty => '$kind 认证失败（HTTP 401），请重新登录。',
      401 =>
        '$kind 认证失败（HTTP 401）。请使用账号登录，或检查 API Key 和用户 ID。用户 ID 应填写服务器分配的标识。',
      403 => '$kind 拒绝访问（HTTP 403）。请检查该账号的媒体库权限。',
      _ => '服务器返回 HTTP $status',
    };
    return MediaServerException(message, statusCode: status);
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

  /// 仅在服务器拒绝手填的用户标识后，用当前令牌核对是否误填了用户名。
  /// 不枚举用户、不改用无用户限制的接口，也不使用 currentUser 的本地回退值
  /// （直调 /Users/Me，回退值会误纠）。
  Future<({MediaServer server, List<MediaLibrary> libraries})> openLibraries(
    MediaServer server,
  ) async {
    try {
      return (server: server, libraries: await libraries(server));
    } on MediaServerException catch (e) {
      final entered = server.userId.trim();
      if (!const {400, 401, 404}.contains(e.statusCode) ||
          entered.isEmpty ||
          server.apiKey.trim().isEmpty ||
          server.userName.isNotEmpty ||
          RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(entered)) {
        rethrow;
      }
      MediaServerUserInfo? me;
      try {
        me = MediaServerUserInfo.tryFromJson(await _get(server, '/Users/Me'));
      } on MediaServerException {
        // 服务器 API Key 可能没有对应的用户，保留原始错误。
      }
      if (me == null ||
          me.name != entered ||
          me.id == entered ||
          !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(me.id)) {
        rethrow;
      }
      final corrected = server.copyWith(userId: me.id);
      return (server: corrected, libraries: await libraries(corrected));
    }
  }

  /// 媒体库列表。
  Future<List<MediaLibrary>> libraries(MediaServer server) async {
    final userId = server.userId.trim();
    if (userId.isNotEmpty) {
      final data = await _get(
        server,
        '/Users/${Uri.encodeComponent(userId)}/Views',
      );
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
    final path = userId.isEmpty
        ? '/Items'
        : '/Users/${Uri.encodeComponent(userId)}/Items';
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
    final path = userId.isEmpty
        ? '/Items'
        : '/Users/${Uri.encodeComponent(userId)}/Items';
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

  /// 媒体服务器图片只走请求头认证，不把 API Key 拼进地址（避免日志/上报泄露）。
  Map<String, String> imageHeaders(MediaServer server) {
    final token = _token(server);
    return {
      'Accept': 'image/*',
      if (token.isNotEmpty)
        if (server.kind == MediaServerKind.jellyfin)
          'Authorization': 'MediaBrowser Token="$token"'
        else
          'X-Emby-Token': token,
    };
  }

  /// 海报地址（没有主图返回空串）。凭据由 [imageHeaders] 提供。
  String imageUrl(MediaServer server, MediaItem item, {int width = 360}) {
    if (item.imageTag.isEmpty || item.id.isEmpty) return '';
    final base = _normalizeBase(server.baseUrl);
    final query = Uri(
      queryParameters: {'maxWidth': '$width', 'tag': item.imageTag},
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
    final headers = {'Authorization': auth};
    final sidecars = <SubtitleSidecar>[];
    final streams = source['MediaStreams'];
    final sourceId = Uri.encodeComponent((source['Id'] as String).trim());
    if (streams is List && sourceId != '..' && sourceId != '.') {
      for (final stream in streams.whereType<Map>()) {
        final index = int.tryParse('${stream['Index']}');
        if (stream['Type'] != 'Subtitle' ||
            stream['IsExternal'] != true ||
            index == null ||
            index < 0 ||
            stream['IsTextSubtitleStream'] == false) {
          continue;
        }
        final label = stream['DisplayTitle'] ?? stream['Language'] ?? '字幕';
        // 一律请求 .srt（服务端转 SRT），ASS 样式会丢，上游既定取舍。
        final url = Uri.parse(
          '$base/Videos/$itemId/$sourceId/Subtitles/$index/Stream.srt',
        );
        sidecars.add(
          SubtitleSidecar(
            '$label · $index.srt',
            url,
            headers: headers,
            allowed: () => identical(byId(server.id), server),
          ),
        );
      }
    }
    return PlayResult(
      url: uri.toString(),
      headers: headers,
      sidecars: sidecars,
    );
  }

  Future<HttpResponseText> _post(
    MediaServer server,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final base = _normalizeBase(server.baseUrl);
    if (base.isEmpty) throw MediaServerException('服务器地址为空');
    final uri = Uri.parse('$base$path');
    final headers = await _apiHeaders(server);
    try {
      final res = await _http.postJson(
        uri.toString(),
        body: body ?? const {},
        headers: headers,
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _httpFailure(server, res.statusCode);
      }
      return res;
    } on MediaServerException {
      rethrow;
    } on AppHttpException catch (e) {
      if (e.statusCode case final int status) {
        throw _httpFailure(server, status);
      }
      throw MediaServerException(e.message);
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
    final headers = await _apiHeaders(server);
    try {
      final res = await _http.getText(
        uri.toString(),
        headers: headers,
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _httpFailure(server, res.statusCode);
      }
      final decoded = _decodeJson(res.body);
      if (decoded == null) throw MediaServerException('服务器返回的不是合法 JSON');
      return decoded;
    } on MediaServerException {
      rethrow;
    } on AppHttpException catch (e) {
      if (e.statusCode case final int status) {
        throw _httpFailure(server, status);
      }
      throw MediaServerException(e.message);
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
