part of '../settings_page.dart';

/// 设置页「网盘与数据」分页里的「数据」分组（Phase 4B 从
/// settings_page.dart 原样拆出来；行为不变）。
///
/// 导出 / 导入设置备份的实现在 settings/dialogs.dart（_exportBackup /
/// _restoreBackup）；片头片尾的导出 / 导入仍是 SettingsPageState 的方法，
/// 经 [state] 调用（同一 library 内可访问私有成员）。
/// 同步 / WebDAV 的机制本身不在这里，入口在同页的「网盘账户 / WebDAV」卡片。
Widget dataBackupSection(
  BuildContext context,
  AppState app,
  SettingsPageState state,
) {
  return _Section(
    title: '数据',
    collapsible: true,
    // 备份导出默认展开：导出 / 导入设置备份是用户找得最勤的入口，
    // 折叠后等于埋起来了（WebDAV 同样在账户卡片里常驻可见）。
    initiallyExpanded: true,
    summary: _DataSummary(app: app),
    child: Column(
      children: [
        if (!kIsWeb) ...[
          _ActionRow(
            icon: Icons.backup_outlined,
            title: '导出设置备份',
            subtitle: '订阅、收藏、历史、播放设置与网盘 Cookie（备份文件为明文）',
            onTap: () => _exportBackup(context),
          ),
          _ActionRow(
            icon: Icons.settings_backup_restore_rounded,
            title: '导入设置备份',
            subtitle: '支持 流光 / 旧版聚剧备份与 Win-Box 备份',
            onTap: () => _restoreBackup(context),
          ),
          _ActionRow(
            icon: Icons.monitor_heart_outlined,
            title: '近期线路质量',
            subtitle: '本次运行内最近线路样本；仅当前窗口，重启即清',
            onTap: () => showRecentLineStatsDialog(context),
          ),
          const Divider(height: 24),
          _ActionRow(
            icon: Icons.content_cut_rounded,
            title: '导出片头片尾',
            subtitle: '${app.skipSegments.length} 条记录（JSON，可分享给其他设备）',
            onTap: app.skipSegments.isEmpty
                ? null
                : () => state._exportSkipSegments(app),
          ),
          _ActionRow(
            icon: Icons.file_download_outlined,
            title: '导入片头片尾',
            subtitle: '合并 JSON 记录；同键以导入文件为准',
            onTap: () => state._importSkipSegments(app),
          ),
          _ActionRow(
            icon: Icons.clear_all_rounded,
            title: '清空片头片尾',
            subtitle: '${app.skipSegments.length} 条记录',
            onTap: app.skipSegments.isEmpty
                ? null
                : () async {
                    final ok = await state._confirm(
                      context,
                      '清空全部片头片尾记录？',
                      '此操作不可恢复',
                    );
                    if (ok == true) {
                      await app.clearSkipSegments();
                    }
                  },
          ),
          const Divider(height: 24),
        ],
        _ActionRow(
          icon: Icons.history_rounded,
          title: '清空观看历史',
          subtitle: '${app.history.length} 条记录',
          onTap: app.history.isEmpty
              ? null
              : () async {
                  final ok = await state._confirm(
                    context,
                    '清空全部观看历史？',
                    '此操作不可恢复',
                  );
                  if (ok == true) await app.clearHistory();
                },
        ),
        _ActionRow(
          icon: Icons.favorite_border_rounded,
          title: '清空收藏',
          subtitle: '${app.favorites.length} 条收藏',
          onTap: app.favorites.isEmpty
              ? null
              : () async {
                  final ok = await state._confirm(
                    context,
                    '清空全部收藏？',
                    '此操作不可恢复',
                  );
                  if (ok == true) {
                    for (final item in List.of(app.favorites)) {
                      await app.removeFavorite(item.key);
                    }
                  }
                },
        ),
        _ActionRow(
          icon: Icons.search_off_rounded,
          title: '清空搜索历史',
          subtitle: '${app.searchHistory.length} 条关键词',
          onTap: app.searchHistory.isEmpty ? null : app.clearSearchHistory,
        ),
        const Divider(height: 24),
        _ActionRow(
          icon: Icons.folder_open_rounded,
          title: '运行日志',
          subtitle: AppLog.directory.isEmpty
              ? 'Web 版不写本地日志'
              : '${AppLog.directory}（点此打开目录或导出到下载/聚剧）',
          onTap: AppLog.directory.isEmpty
              ? null
              : () async {
                  try {
                    final exported = await AppLog.exportLatestLog();
                    if (exported != null) {
                      if (!context.mounted) return;
                      final msg = exported.isEmpty
                          ? '暂无可导出的日志文件'
                          : '已导出运行日志到：$exported';
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(msg)));
                      return;
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('导出日志失败：$e')));
                    }
                    return;
                  }
                  await AppLog.openDirectory();
                },
        ),
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
          const SizedBox(height: 8),
          _ActionRow(
            icon: Icons.share_rounded,
            title: '发送最新日志',
            subtitle: '拉起系统分享，自己选用哪个应用把日志发出去',
            onTap: AppLog.directory.isEmpty
                ? null
                : () async {
                    try {
                      final sent = await AppLog.shareLatestLog();
                      if (!context.mounted) return;
                      if (sent == false) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('暂无可发送的日志文件')),
                        );
                      }
                    } catch (e) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('发送日志失败：$e')));
                    }
                  },
          ),
        ],
      ],
    ),
  );
}
