// 播放小工具的纯状态/持久化层：按剧倍速记忆 + 视频书签 + 字幕时间偏移。
// 选择性合并自上游 1f69c60（03B 日常工具），剥掉成员作用域（viewer），
// 改普通键读写；JSON version 2 + deleted 墓碑 + updatedAt 结构保留。
import 'dart:convert';

import '../local_store.dart';
import '../matching/episode_normalizer.dart';

String playbackWorkKey({
  required String subscriptionKey,
  required String sourceKey,
  required String vodId,
}) => '$subscriptionKey|$sourceKey|$vodId';

String episodeStateKeyFor({
  required String workKey,
  required String episodeName,
  required int episodeIndex,
  String versionId = 'standard',
}) {
  final info = normalizeEpisodeInfo(episodeName);
  String id;
  if (info.isSpecial) {
    id = 'SP${info.episode ?? 0}:${info.season ?? '-'}';
  } else if (info.dateOrdinal != null) {
    id = 'D${info.dateOrdinal}';
  } else if (info.episode != null) {
    id = 'S${info.season ?? '-'}E${info.episode}';
  } else {
    id = 'IDX$episodeIndex';
  }
  return '$workKey|$id|v$versionId';
}

/// 未提供可信剪辑版本时保持独立未知键，不能默认当成 standard 合并。
String normalizedEpisodeVersionId(String? versionId) {
  final trimmed = (versionId ?? '').trim();
  return trimmed.isEmpty ? 'unknown' : trimmed;
}

int _nextStampMs(int previous) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return now > previous ? now : previous + 1;
}

Map<String, int> _intMapOf(Object? raw) {
  final out = <String, int>{};
  if (raw is Map) {
    raw.forEach((k, v) {
      if (v is num) out[k.toString()] = v.toInt();
    });
  }
  return out;
}

/// 按剧倍速记忆：键包含订阅+来源+作品 ID（未经确认关联的不同作品不共用）。
class PerSeriesSpeedStore {
  PerSeriesSpeedStore(this.store);
  final LocalStore store;

  String? _readRaw() => store.readString(LocalStore.kPerSeriesSpeed);

  Future<bool> _writeRaw(String value) =>
      store.writeString(LocalStore.kPerSeriesSpeed, value);

  ({
    Map<String, double> entries,
    Map<String, int> updatedAt,
    Map<String, int> deleted,
  })
  _loadDoc() {
    final raw = _readRaw();
    if (raw == null || raw.isEmpty) {
      return (
        entries: <String, double>{},
        updatedAt: <String, int>{},
        deleted: <String, int>{},
      );
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return (
          entries: <String, double>{},
          updatedAt: <String, int>{},
          deleted: <String, int>{},
        );
      }
      final entries = decoded['entries'];
      final out = <String, double>{};
      if (entries is Map) {
        entries.forEach((k, v) {
          if (v is num && v > 0) out[k.toString()] = v.toDouble();
        });
      }
      return (
        entries: out,
        updatedAt: _intMapOf(decoded['updatedAt']),
        deleted: _intMapOf(decoded['deleted']),
      );
    } catch (_) {
      return (
        entries: <String, double>{},
        updatedAt: <String, int>{},
        deleted: <String, int>{},
      );
    }
  }

  Map<String, double> load() => _loadDoc().entries;

  double? speedFor(String workKey) => load()[workKey];

  Future<bool> remember(
    String workKey,
    double speed, {
    bool incognito = false,
  }) async {
    if (incognito) return false;
    if (speed <= 0) return false;
    final doc = _loadDoc();
    final entries = doc.entries..[workKey] = speed;
    final updatedAt = Map<String, int>.of(doc.updatedAt)
      ..[workKey] = _nextStampMs(doc.updatedAt[workKey] ?? 0);
    final deleted = Map<String, int>.of(doc.deleted)..remove(workKey);
    return _writeRaw(
      jsonEncode({
        'version': 2,
        'entries': entries,
        'updatedAt': updatedAt,
        if (deleted.isNotEmpty) 'deleted': deleted,
      }),
    );
  }

  Future<bool> reset(String workKey, {bool incognito = false}) async {
    if (incognito) return false;
    final doc = _loadDoc();
    final hadEntry = doc.entries.containsKey(workKey);
    final entries = doc.entries..remove(workKey);
    final updatedAt = Map<String, int>.of(doc.updatedAt)..remove(workKey);
    final deleted = Map<String, int>.of(doc.deleted);
    if (hadEntry || (doc.updatedAt[workKey] ?? 0) > 0) {
      deleted[workKey] = _nextStampMs(doc.updatedAt[workKey] ?? 0);
    }
    return _writeRaw(
      jsonEncode({
        'version': 2,
        'entries': entries,
        'updatedAt': updatedAt,
        if (deleted.isNotEmpty) 'deleted': deleted,
      }),
    );
  }
}

class VideoBookmark {
  const VideoBookmark({
    required this.id,
    required this.workKey,
    required this.episodeKey,
    required this.episodeName,
    required this.positionMs,
    required this.durationMs,
    required this.label,
    required this.createdAtMs,
    int? updatedAtMs,
  }) : updatedAtMs = updatedAtMs ?? createdAtMs;

  final String id;
  final String workKey;
  final String episodeKey;
  final String episodeName;
  final int positionMs;
  final int durationMs;
  final String label;
  final int createdAtMs;
  final int updatedAtMs;

  VideoBookmark copyWith({String? label, int? updatedAtMs}) => VideoBookmark(
    id: id,
    workKey: workKey,
    episodeKey: episodeKey,
    episodeName: episodeName,
    positionMs: positionMs,
    durationMs: durationMs,
    label: label ?? this.label,
    createdAtMs: createdAtMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'workKey': workKey,
    'episodeKey': episodeKey,
    'episodeName': episodeName,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'label': label,
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  static VideoBookmark? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = map['id'];
    final workKey = map['workKey'];
    if (id is! String || id.isEmpty) return null;
    if (workKey is! String || workKey.isEmpty) return null;
    final createdAt = (map['createdAtMs'] as num?)?.toInt() ?? 0;
    return VideoBookmark(
      id: id,
      workKey: workKey,
      episodeKey: (map['episodeKey'] ?? '').toString(),
      episodeName: (map['episodeName'] ?? '').toString(),
      positionMs: (map['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      label: (map['label'] ?? '').toString(),
      createdAtMs: createdAt,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? createdAt,
    );
  }
}

class VideoBookmarkStore {
  VideoBookmarkStore(this.store);
  final LocalStore store;

  String? _readRaw() => store.readString(LocalStore.kVideoBookmarks);

  Future<bool> _writeRaw(String value) =>
      store.writeString(LocalStore.kVideoBookmarks, value);

  ({List<VideoBookmark> items, Map<String, int> deleted}) _loadDoc() {
    final raw = _readRaw();
    if (raw == null || raw.isEmpty) {
      return (items: <VideoBookmark>[], deleted: <String, int>{});
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return (items: <VideoBookmark>[], deleted: <String, int>{});
      }
      final list = decoded['items'];
      final items = <VideoBookmark>[
        if (list is List)
          for (final item in list)
            if (VideoBookmark.tryFromJson(item) != null)
              VideoBookmark.tryFromJson(item)!,
      ];
      return (items: items, deleted: _intMapOf(decoded['deleted']));
    } catch (_) {
      return (items: <VideoBookmark>[], deleted: <String, int>{});
    }
  }

  List<VideoBookmark> loadAll() => _loadDoc().items;

  /// 整表写回（按 id 去重后的结果由调用方提供；备份恢复预留）。
  Future<bool> saveAll(List<VideoBookmark> items) {
    final byId = <String, VideoBookmark>{};
    for (final item in items) {
      byId[item.id] = item;
    }
    return _saveDoc(byId.values.toList(), _loadDoc().deleted);
  }

  static String _episodeBaseKey(String key) {
    final i = key.lastIndexOf('|v');
    return i < 0 ? key : key.substring(0, i);
  }

  List<VideoBookmark> forEpisode(String workKey, String episodeKey) {
    final all = loadAll().where((b) => b.workKey == workKey).toList();
    var list = all.where((b) => b.episodeKey == episodeKey).toList();
    if (list.isEmpty) {
      // 旧/其他剪辑版本的书签仍可见（跳转前会要求跨版本确认），不静默丢失。
      final base = _episodeBaseKey(episodeKey);
      list = all.where((b) => _episodeBaseKey(b.episodeKey) == base).toList();
    }
    list.sort((a, b) => a.positionMs.compareTo(b.positionMs));
    return list;
  }

  Future<bool> add(VideoBookmark bookmark, {bool incognito = false}) async {
    if (incognito) return false;
    final doc = _loadDoc();
    final list = List<VideoBookmark>.of(doc.items);
    if (list.any((b) => b.id == bookmark.id)) {
      return false;
    }
    list.add(bookmark);
    final deleted = Map<String, int>.of(doc.deleted)..remove(bookmark.id);
    return _saveDoc(list, deleted);
  }

  Future<bool> rename(String id, String label, {bool incognito = false}) async {
    if (incognito) return false;
    final doc = _loadDoc();
    final list = List<VideoBookmark>.of(doc.items);
    final idx = list.indexWhere((b) => b.id == id);
    if (idx < 0) return false;
    final old = list[idx];
    list[idx] = old.copyWith(
      label: label.trim(),
      updatedAtMs: _nextStampMs(old.updatedAtMs),
    );
    return _saveDoc(list, doc.deleted);
  }

  Future<bool> remove(String id, {bool incognito = false}) async {
    if (incognito) return false;
    final doc = _loadDoc();
    final list = List<VideoBookmark>.of(doc.items);
    final idx = list.indexWhere((b) => b.id == id);
    if (idx < 0) return false;
    final old = list.removeAt(idx);
    final deleted = Map<String, int>.of(doc.deleted)
      ..[id] = _nextStampMs(old.updatedAtMs);
    return _saveDoc(list, deleted);
  }

  Future<bool> _saveDoc(List<VideoBookmark> list, Map<String, int> deleted) =>
      _writeRaw(
        jsonEncode({
          'version': 2,
          'items': list.map((e) => e.toJson()).toList(),
          if (deleted.isNotEmpty) 'deleted': deleted,
        }),
      );
}

/// 字幕毫秒偏移记忆：按订阅 + 作品/集/可信版本键；正值=字幕推迟。
/// 只记录偏移量，绝不改写源字幕文件；无痕不写入；归零用新时间戳覆盖旧值。
class SubtitleOffsetStore {
  SubtitleOffsetStore(this.store);
  final LocalStore store;

  static String keyFor({
    required String resource,
    required String episode,
    String? versionId,
  }) => '$resource|$episode|v${normalizedEpisodeVersionId(versionId)}';

  String? _readRaw() => store.readString(LocalStore.kSubtitleOffset);

  Future<bool> _writeRaw(String value) =>
      store.writeString(LocalStore.kSubtitleOffset, value);

  ({
    Map<String, int> offsets,
    Map<String, int> updatedAt,
    Map<String, int> deleted,
  })
  _loadDoc() {
    final raw = _readRaw();
    if (raw == null || raw.isEmpty) {
      return (
        offsets: <String, int>{},
        updatedAt: <String, int>{},
        deleted: <String, int>{},
      );
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return (
          offsets: <String, int>{},
          updatedAt: <String, int>{},
          deleted: <String, int>{},
        );
      }
      final offsets = <String, int>{};
      final updatedAt = <String, int>{};
      final entries = decoded['entries'];
      if (entries is Map) {
        entries.forEach((k, v) {
          final key = k.toString();
          if (v is Map) {
            offsets[key] = (v['offsetMs'] as num?)?.toInt() ?? 0;
            updatedAt[key] = (v['updatedAtMs'] as num?)?.toInt() ?? 0;
          } else if (v is num) {
            offsets[key] = v.toInt();
            updatedAt[key] = 0;
          }
        });
      }
      return (
        offsets: offsets,
        updatedAt: updatedAt,
        deleted: _intMapOf(decoded['deleted']),
      );
    } catch (_) {
      return (
        offsets: <String, int>{},
        updatedAt: <String, int>{},
        deleted: <String, int>{},
      );
    }
  }

  int offsetMsFor(String key) {
    final doc = _loadDoc();
    final tomb = doc.deleted[key];
    if (tomb != null && (doc.updatedAt[key] ?? 0) <= tomb) return 0;
    return doc.offsets[key] ?? 0;
  }

  Future<bool> setOffset(
    String key,
    int offsetMs, {
    bool incognito = false,
  }) async {
    if (incognito) return false;
    final clamped = offsetMs.clamp(-60000, 60000);
    final doc = _loadDoc();
    final offsets = Map<String, int>.of(doc.offsets)..[key] = clamped;
    final updatedAt = Map<String, int>.of(doc.updatedAt)
      ..[key] = _nextStampMs(doc.updatedAt[key] ?? 0);
    final deleted = Map<String, int>.of(doc.deleted)..remove(key);
    return _writeRaw(
      jsonEncode({
        'version': 2,
        'entries': {
          for (final e in offsets.entries)
            e.key: {'offsetMs': e.value, 'updatedAtMs': updatedAt[e.key] ?? 0},
        },
        if (deleted.isNotEmpty) 'deleted': deleted,
      }),
    );
  }
}
