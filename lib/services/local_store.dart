import 'dart:convert';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/platform/credential_vault.dart';
import '../core/platform/portable_app_data.dart';
import '../models/dav.dart';
import '../models/drive_account.dart';
import '../models/media_server.dart';
import '../models/site_config.dart';
import '../models/sync_settings.dart';
import '../models/user_data.dart';
import '../models/video_download_record.dart';
import '../models/xunlei_account.dart';
import 'player/skip_segments.dart';
import 'sync/history_sync.dart';

class LocalStore {
  LocalStore(this._prefs);
  final SharedPreferences _prefs;

  static const kProfiles = 'juju.profiles';
  static const kProfileHistory = 'juju.profileHistory';
  static const kKazumiRules = 'juju.kazumiRules';
  static const kActiveProfile = 'juju.activeProfile';
  static const kActiveSite = 'juju.activeSite';
  static const kThemeMode = 'juju.themeMode';
  static const kSearchAllSites = 'juju.searchAllSites';
  static const kAccentIndex = 'juju.accentIndex';
  static const kHomeColumns = 'juju.homeColumns';
  static const kHomeBrowseMode = 'juju.homeBrowseMode';
  static const kShowMovieQuotes = 'juju.showMovieQuotes';

  /// 内置源自动更新开关（默认开启）。
  static const kBuiltinSourceAutoUpdate = 'juju.builtinSourceAutoUpdate';

  /// 「允许其他设备推送到本机」的持久化开关。
  ///
  /// 默认关闭（与功能页文案、DEVELOPMENT 一致）：新装应用不会占用
  /// UDP 9981 / TCP 9979；用户显式开启后长期生效，下次启动自动恢复监听。
  static const kFlowReceiveEnabled = 'juju.flowReceiveEnabled';
  static const kFavorites = 'juju.favorites';
  static const kHistory = 'juju.history';

  /// 历史墓碑（删除 / 清空留下的版本号）。没有它，多窗口或导入旧备份会把
  /// 已删除的条目复活（见 services/sync/history_sync.dart）。
  static const kHistoryTombstones = 'juju.historyTombstones';

  /// 源搜索耗时档案（已移除，保留键名清理旧数据用）。
  static const kSourceSpeed = 'juju.sourceSpeed';

  /// 源健康度（连续失败 / 冷却截止 / 最后错误），跨启动保留。
  static const kSourceHealth = 'juju.sourceHealth';
  static const kSearchHistory = 'juju.searchHistory';
  static const kPlayerSettings = 'juju.playerSettings';

  /// 播放器「下载视频」的任务记录（含下载请求头，写入时走凭据加密）。
  static const kVideoDownloads = 'juju.videoDownloads';
  static const kDriveAccounts = 'juju.driveAccounts';
  static const kXunleiAccount = 'juju.xunleiAccount';
  static const kAssrtToken = 'juju.assrtToken';
  static const kCustomSubtitleApis = 'juju.customSubtitleApis';
  static const kDanmakuSettings = 'juju.danmakuSettings';
  static const kContentFilter = 'juju.contentFilter';
  static const kMovieQuotes = 'juju.movieQuotes';
  static const kEulaAccepted = 'juju.eulaAccepted';
  static const kSkipSegments = 'juju.skipSegments';

  /// 上次给某个「资源|集」用过哪条在线字幕（记 providerId / id / 包内文件名）。
  ///
  /// 目的：同一部片子第二次播放时自动载入上次选的那条字幕，不用再搜一遍。
  static const kSubtitleChoice = 'juju.subtitleChoice';

  /// 按剧倍速记忆（上游 1f69c60 B1）：JSON 文档，键为订阅|来源|作品 ID。
  static const kPerSeriesSpeed = 'juju.perSeriesSpeed';

  /// 视频书签（上游 1f69c60 B1）：JSON 文档，按作品/集隔离。
  static const kVideoBookmarks = 'juju.videoBookmarks';

  /// 字幕时间偏移（上游 1f69c60 B2）：JSON 文档，按订阅/作品/集隔离。
  static const kSubtitleOffset = 'juju.subtitleOffset';

  /// 跨源关联决定（上游 1f69c60 C2）：人工拒绝/确认的续播关联记忆。
  /// 上游键名 kniephos.associations，流光按 juju. 前缀规范改名。
  static const kAssociations = 'juju.associations';
  static const kDavServers = 'juju.davServers';
  static const kProxy = 'juju.proxy';
  static const kWindowSize = 'juju.windowSize';

  /// 多端同步设置（设备名 / WebDAV 目标 / 局域网配对码）。
  static const kSyncSettings = 'juju.syncSettings';

  /// Emby / Jellyfin 服务器（API Key 与 WebDAV 密码同样走凭据加密）。
  static const kMediaServers = 'juju.mediaServers';

  /// 本地媒体库扫描目录。
  static const kLocalMediaDirs = 'juju.localMediaDirs';

  static Future<LocalStore> create() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalStore(prefs);
  }

  /// 重新从磁盘读取偏好（独立播放器窗口写回的历史/设置同步用）。
  Future<void> reload() => reloadPortablePrefs();

  /// 普通字符串键读写（播放小工具的 JSON 文档走这里，无成员作用域）。
  String? readString(String key) => _prefs.getString(key);

  Future<bool> writeString(String key, String value) =>
      _prefs.setString(key, value);

  /// 上游「按成员作用域键」API 的单用户直通版（C2 关联决定用）：
  /// 流光没有成员档案体系，作用域键就是普通键，不拼成员前缀。
  String? readScopedString(String base) => _prefs.getString(base);

  Future<bool> writeScopedString(String base, String value) =>
      _prefs.setString(base, value);

  List<ConfigProfile> loadProfiles() {
    final raw = _prefs.getString(kProfiles);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => ConfigProfile.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveProfiles(List<ConfigProfile> profiles) => _prefs.setString(
    kProfiles,
    jsonEncode(profiles.map((e) => e.toJson()).toList()),
  );

  /// 订阅原文快照（刷新 / 重新导入前保存，回滚用）。
  List<ConfigSnapshot> loadProfileHistory() {
    final raw = _prefs.getString(kProfileHistory);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => ConfigSnapshot.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.profileId.isNotEmpty && e.rawJson.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveProfileHistory(List<ConfigSnapshot> history) =>
      _prefs.setString(
        kProfileHistory,
        jsonEncode(history.map((e) => e.toJson()).toList()),
      );

  /// 本地导入的 Kazumi 规则（原始 JSON 数组，便于版本升级后重新解析）。
  List<Map<String, dynamic>> loadKazumiRules() {
    final raw = _prefs.getString(kKazumiRules);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveKazumiRules(List<Map<String, dynamic>> rules) =>
      _prefs.setString(kKazumiRules, jsonEncode(rules));

  Map<String, DriveAccount> loadDriveAccounts() {
    final raw = _prefs.getString(kDriveAccounts);
    if (raw == null || raw.isEmpty) return {};
    final plain = CredentialVault.unprotect(raw);
    if (plain == null || plain.isEmpty) return {};
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! List) return {};
      final map = <String, DriveAccount>{};
      for (final item in decoded.whereType<Map>()) {
        final account = DriveAccount.fromJson(Map<String, dynamic>.from(item));
        if (account.provider.isEmpty) continue;
        map[account.provider] = account;
      }
      return map;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveDriveAccounts(Map<String, DriveAccount> accounts) =>
      _prefs.setString(
        kDriveAccounts,
        CredentialVault.protect(
          jsonEncode(accounts.values.map((e) => e.toJson()).toList()),
        ),
      );

  XunleiAccount loadXunleiAccount() {
    final raw = _prefs.getString(kXunleiAccount) ?? '';
    if (raw.isEmpty) return const XunleiAccount();
    return XunleiAccount.fromJsonString(CredentialVault.unprotect(raw) ?? '');
  }

  Future<void> saveXunleiAccount(XunleiAccount account) => _prefs.setString(
    kXunleiAccount,
    CredentialVault.protect(account.toJsonString()),
  );

  Future<void> clearXunleiAccount() => _prefs.remove(kXunleiAccount);

  String? get activeProfileId => _prefs.getString(kActiveProfile);
  Future<void> setActiveProfileId(String? id) async {
    if (id == null || id.isEmpty) {
      await _prefs.remove(kActiveProfile);
    } else {
      await _prefs.setString(kActiveProfile, id);
    }
  }

  String? get activeSiteKey => _prefs.getString(kActiveSite);
  Future<void> setActiveSiteKey(String? key) async {
    if (key == null || key.isEmpty) {
      await _prefs.remove(kActiveSite);
    } else {
      await _prefs.setString(kActiveSite, key);
    }
  }

  /// 弹幕显示偏好（JSON 字符串；由 DanmakuSettings 负责宽容解析）。
  String get danmakuSettingsJson => _prefs.getString(kDanmakuSettings) ?? '';
  Future<void> saveDanmakuSettingsJson(String json) =>
      _prefs.setString(kDanmakuSettings, json);

  /// 内容过滤（JSON 字符串；由 ContentFilterSettings 负责宽容解析）。
  String get contentFilterJson => _prefs.getString(kContentFilter) ?? '';
  Future<void> saveContentFilterJson(String json) =>
      _prefs.setString(kContentFilter, json);

  /// 在线影视台词缓存（JSON：`fetchedAt` + 台词数组）。
  String get movieQuotesCacheJson => _prefs.getString(kMovieQuotes) ?? '';
  Future<void> saveMovieQuotesCacheJson(String json) =>
      _prefs.setString(kMovieQuotes, json);

  /// 沉浸封面解析结果缓存（JSON：请求键 → `{u: 图片地址, t: 时间戳}`）。
  ///
  /// 命中后不必再走豆瓣 / IMDb 搜索，应用重启也能立刻拿到封面地址。
  static const kArtworkCache = 'juju.artworkCache';
  String get artworkCacheJson => _prefs.getString(kArtworkCache) ?? '';
  Future<void> saveArtworkCacheJson(String json) =>
      _prefs.setString(kArtworkCache, json);

  /// assrt.net 字幕接口 token（可空；空时只用免 token 的 SubtitleCat）。
  String get assrtToken =>
      CredentialVault.unprotect(_prefs.getString(kAssrtToken) ?? '') ?? '';
  Future<void> setAssrtToken(String token) =>
      _prefs.setString(kAssrtToken, CredentialVault.protect(token.trim()));

  /// 用户自定义字幕 API 配置（每行 名称@URL模板）。
  String get customSubtitleApis => _prefs.getString(kCustomSubtitleApis) ?? '';
  Future<void> setCustomSubtitleApis(String text) =>
      _prefs.setString(kCustomSubtitleApis, text.trim());

  /// 首次启动的用户协议是否已同意。
  bool get eulaAccepted => _prefs.getBool(kEulaAccepted) ?? false;
  Future<void> setEulaAccepted(bool value) =>
      _prefs.setBool(kEulaAccepted, value);

  String get themeMode => _prefs.getString(kThemeMode) ?? 'system';
  Future<void> setThemeMode(String mode) => _prefs.setString(kThemeMode, mode);

  /// 「搜索全部站」开关：默认关；打开后搜索范围为全部已导入订阅的站点。
  bool get searchAllSites => _prefs.getBool(kSearchAllSites) ?? false;
  Future<void> setSearchAllSites(bool value) =>
      _prefs.setBool(kSearchAllSites, value);

  int get accentIndex => _prefs.getInt(kAccentIndex) ?? 0;
  Future<void> setAccentIndex(int index) => _prefs.setInt(kAccentIndex, index);

  /// 首页每行封面数：0 = 自动（按窗口宽度），4-8 = 固定列数。
  int get homeColumns => _prefs.getInt(kHomeColumns) ?? 0;
  Future<void> setHomeColumns(int value) => _prefs.setInt(kHomeColumns, value);

  /// 首页分类浏览方式：0 = 换页（上一页 / 下一页），1 = 瀑布（滑到底自动加载）。
  int get homeBrowseMode => _prefs.getInt(kHomeBrowseMode) ?? 0;
  Future<void> setHomeBrowseMode(int value) =>
      _prefs.setInt(kHomeBrowseMode, value);

  /// 首页顶部是否显示影视台词轮换。
  ///
  /// 安卓端默认关闭（手机上首屏空间宝贵，台词区会挤掉货架），
  /// 用户手动打开过就按保存的值来。
  bool get showMovieQuotes =>
      _prefs.getBool(kShowMovieQuotes) ??
      !(!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  Future<void> setShowMovieQuotes(bool value) =>
      _prefs.setBool(kShowMovieQuotes, value);

  /// 内置源自动更新是否开启（默认开启）。
  bool get builtinSourceAutoUpdate =>
      _prefs.getBool(kBuiltinSourceAutoUpdate) ?? true;
  Future<void> setBuiltinSourceAutoUpdate(bool value) =>
      _prefs.setBool(kBuiltinSourceAutoUpdate, value);

  /// 是否允许其他设备通过局域网找到 / 推送到本机。
  bool get flowReceiveEnabled => _prefs.getBool(kFlowReceiveEnabled) ?? false;
  Future<void> setFlowReceiveEnabled(bool value) =>
      _prefs.setBool(kFlowReceiveEnabled, value);

  /// 清掉旧版本遗留的耗时档案（该功能已移除，避免留一份死数据）。
  Future<void> dropLegacySourceSpeed() async {
    if (_prefs.containsKey(kSourceSpeed)) {
      await _prefs.remove(kSourceSpeed);
    }
  }

  /// 源健康度 JSON（`SourceCircuitBreaker.exportJsonString` 的产物）。
  String get sourceHealthJson => _prefs.getString(kSourceHealth) ?? '';
  Future<void> setSourceHealthJson(String json) async {
    if (json.trim().isEmpty) {
      await _prefs.remove(kSourceHealth);
    } else {
      await _prefs.setString(kSourceHealth, json);
    }
  }

  /// 内置代理配置（JSON：enabled/type/host/port/username/password）。
  String get proxyJson =>
      CredentialVault.unprotect(_prefs.getString(kProxy) ?? '') ?? '';
  Future<void> setProxyJson(String json) async {
    if (json.trim().isEmpty) {
      await _prefs.remove(kProxy);
    } else {
      await _prefs.setString(kProxy, CredentialVault.protect(json));
    }
  }

  /// 记忆的启动窗口大小（`宽x高`，逻辑像素）；null = 未记忆。
  Size? loadWindowSize() {
    final raw = _prefs.getString(kWindowSize);
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.toLowerCase().split('x');
    if (parts.length != 2) return null;
    final width = double.tryParse(parts[0].trim());
    final height = double.tryParse(parts[1].trim());
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return Size(width, height);
  }

  Future<void> saveWindowSize(Size? size) async {
    if (size == null) {
      await _prefs.remove(kWindowSize);
      return;
    }
    await _prefs.setString(
      kWindowSize,
      '${size.width.round()}x${size.height.round()}',
    );
  }

  List<FavoriteItem> loadFavorites() {
    final raw = _prefs.getString(kFavorites);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => FavoriteItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveFavorites(List<FavoriteItem> items) => _prefs.setString(
    kFavorites,
    jsonEncode(items.map((e) => e.toJson()).toList()),
  );

  List<HistoryItem> loadHistory() {
    final raw = _prefs.getString(kHistory);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveHistory(List<HistoryItem> items) => _prefs.setString(
    kHistory,
    jsonEncode(items.map((e) => e.toJson()).toList()),
  );

  /// 历史墓碑：`{ deleted: {key: version}, clear: version? }`。
  ///
  /// 读取失败一律回落到空墓碑，不能让一份坏数据挡住历史加载。
  HistoryTombstones loadHistoryTombstones() {
    final raw = _prefs.getString(kHistoryTombstones);
    if (raw == null || raw.isEmpty) return HistoryTombstones.empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return HistoryTombstones.empty;
      final deleted = <String, String>{};
      final rawDeleted = decoded['deleted'];
      if (rawDeleted is Map) {
        for (final entry in rawDeleted.entries) {
          final key = entry.key.toString();
          final value = entry.value?.toString() ?? '';
          if (key.isEmpty || value.isEmpty) continue;
          deleted[key] = value;
        }
      }
      final clear = (decoded['clear'] ?? '').toString().trim();
      return HistoryTombstones(
        deletedVersions: deleted,
        clearVersion: clear.isEmpty ? null : clear,
      );
    } catch (_) {
      return HistoryTombstones.empty;
    }
  }

  Future<void> saveHistoryTombstones(HistoryTombstones tombstones) async {
    if (tombstones.isEmpty) {
      await _prefs.remove(kHistoryTombstones);
      return;
    }
    await _prefs.setString(
      kHistoryTombstones,
      jsonEncode({
        'deleted': tombstones.deletedVersions,
        if (tombstones.clearVersion != null) 'clear': tombstones.clearVersion,
      }),
    );
  }

  List<String> loadSearchHistory() {
    final raw = _prefs.getString(kSearchHistory);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded.map((e) => e.toString()).toList() : [];
    } catch (_) {
      return [];
    }
  }

  Future<void> saveSearchHistory(List<String> items) =>
      _prefs.setString(kSearchHistory, jsonEncode(items));

  PlayerSettings loadPlayerSettings() {
    final raw = _prefs.getString(kPlayerSettings);
    if (raw == null || raw.isEmpty) return const PlayerSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return PlayerSettings.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const PlayerSettings();
  }

  Future<void> savePlayerSettings(PlayerSettings settings) =>
      _prefs.setString(kPlayerSettings, jsonEncode(settings.toJson()));

  List<VideoDownloadRecord> loadVideoDownloadRecords() {
    final raw = _prefs.getString(kVideoDownloads) ?? '';
    if (raw.isEmpty) return [];
    final plain = CredentialVault.unprotect(raw);
    if (plain == null || plain.isEmpty) return [];
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! List) return [];
      final records = <VideoDownloadRecord>[];
      for (final item in decoded.whereType<Map>()) {
        final record = VideoDownloadRecord.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (record != null) records.add(record);
      }
      records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return records;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveVideoDownloadRecords(List<VideoDownloadRecord> records) =>
      _prefs.setString(
        kVideoDownloads,
        CredentialVault.protect(
          jsonEncode(records.map((e) => e.toJson()).toList()),
        ),
      );

  Map<String, SkipRecord> loadSkipSegments() {
    final raw = _prefs.getString(kSkipSegments);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, SkipRecord>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        if (key.isEmpty) continue;
        final record = normalizeSkipRecord(entry.value);
        if (record != null) out[key] = record;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSkipSegments(Map<String, SkipRecord> records) =>
      _prefs.setString(
        kSkipSegments,
        jsonEncode(records.map((key, value) => MapEntry(key, value.toJson()))),
      );

  /// 上次选过的在线字幕：`资源|集` → `{p: providerId, i: id, n: 包内文件名}`。
  ///
  /// 只记「选了哪一条」，字幕正文仍在 `subtitles/cache/<provider>_<id>.json`，
  /// 所以重复播放时是「读盘 + 挂载」，零网络。
  Map<String, Map<String, String>> loadSubtitleChoices() {
    final raw = _prefs.getString(kSubtitleChoice);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, Map<String, String>>{};
      decoded.forEach((k, v) {
        if (v is Map) {
          out['$k'] = {
            for (final e in v.entries) '${e.key}': '${e.value ?? ''}',
          };
        }
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSubtitleChoices(Map<String, Map<String, String>> choices) =>
      _prefs.setString(kSubtitleChoice, jsonEncode(choices));

  /// WebDAV 服务器（只读直连；密码经 CredentialVault 加密后落盘）。
  List<DavServer> loadDavServers() {
    final raw = _prefs.getString(kDavServers);
    if (raw == null || raw.isEmpty) return [];
    final plain = CredentialVault.unprotect(raw);
    if (plain == null || plain.isEmpty) return [];
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => DavServer.fromJson(Map<String, dynamic>.from(e)))
          .where((s) => s.id.isNotEmpty && s.url.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveDavServers(List<DavServer> servers) => _prefs.setString(
    kDavServers,
    CredentialVault.protect(
      jsonEncode(servers.map((e) => e.toJson()).toList()),
    ),
  );

  /// 多端同步设置（配对码不敏感，明文落盘即可）。
  SyncSettings loadSyncSettings() {
    final raw = _prefs.getString(kSyncSettings);
    if (raw == null || raw.isEmpty) return const SyncSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const SyncSettings();
      return SyncSettings.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return const SyncSettings();
    }
  }

  Future<void> saveSyncSettings(SyncSettings settings) =>
      _prefs.setString(kSyncSettings, jsonEncode(settings.toJson()));

  List<MediaServer> loadMediaServers() {
    final raw = _prefs.getString(kMediaServers);
    if (raw == null || raw.isEmpty) return [];
    final plain = CredentialVault.unprotect(raw);
    if (plain == null || plain.isEmpty) return [];
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => MediaServer.fromJson(Map<String, dynamic>.from(e)))
          .where((s) => s.id.isNotEmpty && s.baseUrl.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveMediaServers(List<MediaServer> servers) => _prefs.setString(
    kMediaServers,
    CredentialVault.protect(
      jsonEncode(servers.map((e) => e.toJson()).toList()),
    ),
  );

  List<String> loadLocalMediaDirs() {
    final raw = _prefs.getString(kLocalMediaDirs);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveLocalMediaDirs(List<String> dirs) =>
      _prefs.setString(kLocalMediaDirs, jsonEncode(dirs));
}
