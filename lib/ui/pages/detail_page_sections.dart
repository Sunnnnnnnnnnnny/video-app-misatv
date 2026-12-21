part of 'detail_page.dart';

// B4 build 瘦身（v3.4.4）：detail_page build 内错误态/选集面板/演职员
// 面板外提到本文件（本地独有 part），原文件只留接线。纯搬运：布局参数/
// 样式/文案/交互与外提前逐行一致，状态与回调经构造参数传递。

/// B4 外提：详情页加载失败错误态（原 detail_page build 内）。
class _DetailErrorState extends StatelessWidget {
  const _DetailErrorState({
    required this.message,
    required this.showSearch,
    required this.onRetry,
    required this.onSearch,
  });

  final String? message;
  final bool showSearch;
  final Future<void> Function() onRetry;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: EmptyState(
        icon: Icons.error_outline_rounded,
        title: '详情加载失败',
        message: message,
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重试'),
            ),
            if (showSearch)
              TextButton.icon(
                onPressed: onSearch,
                icon: const Icon(Icons.search_rounded),
                label: const Text('全源搜索'),
              ),
          ],
        ),
      ),
    );
  }
}

/// B4 外提：详情页选集/网盘目录面板（原 detail_page build 内）。
class _EpisodeSection extends StatelessWidget {
  const _EpisodeSection({
    required this.detail,
    required this.folders,
    required this.episodes,
    required this.folderOnly,
    required this.selectedFlag,
    required this.currentIndex,
    required this.needsLogin,
    required this.onFlagSelected,
    required this.onTapEpisode,
    required this.onSearch,
  });

  final VodDetail detail;
  final List<VodItem> folders;
  final List<Episode> episodes;
  final bool folderOnly;
  final String? selectedFlag;
  final int? currentIndex;
  final bool Function(String) needsLogin;
  final ValueChanged<String> onFlagSelected;
  final ValueChanged<int> onTapEpisode;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                folderOnly ? '网盘目录' : '选集',
                style: theme.textTheme.titleLarge,
              ),
              const Spacer(),
              if (detail.flags.length > 1)
                Text(
                  '${detail.flags.length} 条线路',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
            ],
          ),
          if (folders.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final folder in folders)
                  OutlinedButton.icon(
                    onPressed: () => openFolderBrowse(context, folder),
                    icon: const Icon(Icons.folder_rounded, size: 18),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240),
                      child: Text(
                        folder.name.trim().isEmpty ? '未命名目录' : folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (detail.flags.isNotEmpty) ...[
            const SizedBox(height: 12),
            ScrollConfiguration(
              behavior: const MouseDragScrollBehavior(),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final flag in detail.flags)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(flag),
                              if (needsLogin(flag)) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.lock_outline_rounded,
                                  size: 14,
                                  color: theme.colorScheme.onSurface.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          selected:
                              (selectedFlag ?? detail.flags.first) == flag,
                          onSelected: (_) => onFlagSelected(flag),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (!folderOnly) ...[
            const SizedBox(height: 14),
            _EpisodeGrid(
              episodes: episodes,
              currentIndex: currentIndex,
              onTap: onTapEpisode,
            ),
          ],
          if (!folderOnly && (detail.flags.isEmpty || episodes.isEmpty)) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '该源没有可播剧集，换一个源试试',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.55,
                      ),
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: onSearch,
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: const Text('进入聚合搜索'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// B4 外提：详情页演职员面板（原 detail_page build 内）。
class _CastSection extends StatelessWidget {
  const _CastSection({required this.cast, required this.onSearch});

  final List<DoubanCastMember> cast;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('演职员', style: theme.textTheme.titleMedium),
              const SizedBox(width: 8),
              Text(
                '点击头像或名字全源搜索',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 136,
            child: ScrollConfiguration(
              behavior: const MouseDragScrollBehavior(),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.zero,
                itemCount: cast.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final member = cast[index];
                  return _CastCard(
                    member: member,
                    onTap: () => onSearch(member.name),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
