part of 'search_page.dart';

// B4 build 瘦身（v3.4.4）：search_page build 内搜索框/开关分组/置顶行/
// 最近搜索/空态/结果网格外提到本文件（本地独有 part），原文件只留接线。
// 纯搬运：布局参数/样式/文案/交互与外提前逐行一致，状态与回调经构造
// 参数传递。「搜索全部站」默认关等既有规则未动。

/// B4 外提：搜索输入框（原 search_page build 内）。
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.fieldKey,
    required this.fieldLink,
    required this.onSubmitted,
    required this.onSyncOverlay,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final GlobalKey fieldKey;
  final LayerLink fieldLink;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onSyncOverlay;

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      key: fieldKey,
      link: fieldLink,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.search,
        onSubmitted: onSubmitted,
        onTap: () {
          if (controller.text.contains('@')) {
            onSyncOverlay();
          }
        },
        decoration: InputDecoration(
          hintText: '搜索电影、剧集、动漫…；@ 指定站点，year:/type:/area: 过滤，-词 排除',
          prefixIcon: const Icon(Icons.search_rounded),
          // 搜索栏点击热区 ≥44px：16pt 文字约 20px + 上下 12px 内边距。
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清空',
                  onPressed: () {
                    controller.clear();
                    focusNode.requestFocus();
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
    );
  }
}

/// B4 外提：「搜索全部站」开关分组（原 search_page build 内）。
class _SearchAllSitesGroup extends StatelessWidget {
  const _SearchAllSitesGroup({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    return AppleGroup(
      children: [
        // 无障碍：标题文字与开关合并成一个语义节点，
        // 读屏报「搜索全部站」+ 开/关状态（Switch.adaptive
        // 本身是原生语义开关，暴露 opened/closed）。
        MergeSemantics(
          child: AppleGroupRow(
            icon: Icons.public_rounded,
            title: '搜索全部站',
            subtitle: app.searchAllSites
                ? (app.allSitesReady
                      ? '搜所有已导入源的站 · ${app.allSearchableSitesCount} 个，慢一些，有进度'
                      : '正在汇总全部站点…')
                : '只搜当前源的站，速度快',
            trailing: Switch.adaptive(
              value: app.searchAllSites,
              onChanged: (v) => unawaited(app.setSearchAllSites(v)),
            ),
          ),
        ),
      ],
    );
  }
}

/// B4 外提：置顶站点提示行（原 search_page build 内）。
class _PinnedSiteRow extends StatelessWidget {
  const _PinnedSiteRow({required this.site, required this.onClear});

  final SourceBean site;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(
          Icons.push_pin_rounded,
          size: 15,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(width: 4),
        Text(
          '只搜索',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
        const SizedBox(width: 6),
        InputChip(
          label: Text(site.displayName),
          visualDensity: VisualDensity.compact,
          onDeleted: onClear,
          deleteIcon: const Icon(Icons.close_rounded, size: 16),
          labelStyle: const TextStyle(fontSize: 11),
        ),
      ],
    );
  }
}

/// B4 外提：最近搜索标题行（原 search_page build 内）。
class _SearchHistoryHeader extends StatelessWidget {
  const _SearchHistoryHeader({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          '最近搜索',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
        const Spacer(),
        // 无障碍：不用裸 GestureDetector 包 Text 当按钮，
        // TextButton 自带按钮语义、按压态与键盘焦点；
        // 最小 44×44pt 热区。
        TextButton(
          onPressed: onClear,
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          child: Text(
            '清空',
            style: TextStyle(fontSize: 10, color: theme.colorScheme.primary),
          ),
        ),
      ],
    );
  }
}

/// B4 外提：最近搜索词 chips（原 search_page build 内）。
class _SearchHistoryChips extends StatelessWidget {
  const _SearchHistoryChips({required this.history, required this.onSelect});

  final List<String> history;
  final Future<void> Function(String) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final keyword in history.take(12))
          ActionChip(
            label: Text(keyword),
            backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.1),
            side: BorderSide.none,
            labelStyle: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.primary,
            ),
            onPressed: () => unawaited(onSelect(keyword)),
          ),
      ],
    );
  }
}

/// B4 外提：搜索无结果空态 sliver（原 search_page build 内）。
class _SearchEmptyState extends StatelessWidget {
  const _SearchEmptyState({
    required this.selectedSource,
    required this.filterSourceKey,
    required this.hiddenCount,
  });

  final SearchPerSource? selectedSource;
  final String? filterSourceKey;
  final int hiddenCount;

  @override
  Widget build(BuildContext context) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: EmptyState(
        icon: selectedSource?.status == 'error'
            ? Icons.cloud_off_rounded
            : Icons.search_off_rounded,
        title: selectedSource?.status == 'error'
            ? '这个源搜索失败'
            : filterSourceKey == null
            ? '没有找到相关内容'
            : '这个源没有返回结果',
        message: selectedSource?.status == 'error'
            ? (selectedSource!.error.isEmpty
                  ? '该源没有返回具体原因'
                  : selectedSource!.error)
            : filterSourceKey == null
            ? (hiddenCount > 0
                  ? '命中内容过滤的 $hiddenCount 条已隐藏'
                  : '试试更短的关键词，或检查站点是否可用')
            : '可以点「全部」看其他源，搜索仍在继续',
      ),
    );
  }
}

/// B4 外提：搜索结果海报网格 sliver（原 search_page build 内）。
class _SearchResultsGrid extends StatelessWidget {
  const _SearchResultsGrid({
    required this.app,
    required this.items,
    required this.narrow,
    required this.posterKey,
    required this.onHideOverlay,
    required this.onShowVariants,
  });

  final AppState app;
  final List<VodItem> items;
  final bool narrow;
  final String Function(VodItem) posterKey;
  final VoidCallback onHideOverlay;
  final ValueChanged<VodItem> onShowVariants;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(narrow ? 18 : 28, 4, narrow ? 18 : 28, 12),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 188,
          mainAxisExtent: 292,
          crossAxisSpacing: 14,
          mainAxisSpacing: 18,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final item = items[index];
            return PosterCard(
              // 搜索结果是流式返回并会在每次新结果到达后重新排序；
              // 带稳定 key 才能让卡片跟着条目走，而不是按网格位置
              // 复用 —— 否则封面会在结果更新时被换成别的片子、
              // 重新加载时表现为整块空白。
              key: ValueKey(posterKey(item)),
              item: item,
              showSource: true,
              badge: item.isFolder ? '分类' : '',
              onSecondaryLongPress: () => app.requestSearch(item.name),
              onShowSources: item.sameFromOtherSources > 0
                  ? () => onShowVariants(item)
                  : null,
              onTap: () async {
                onHideOverlay();
                // 网盘型加固源（如「观影」）先给云盘目录，逐层
                // 展开后才到资源列表，不能直接当详情打开。
                if (item.isFolder) {
                  openFolderBrowse(context, item);
                  return;
                }
                // 条目带 action：走 TVBox 原生配置中心。
                if (await tryHandleSpiderAction(context, item)) {
                  return;
                }
                if (!context.mounted) return;
                if (app.isDoubanSourceKey(item.sourceKey)) {
                  app.requestSearch(item.name);
                  return;
                }
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => DetailPage(item: item)),
                );
              },
            );
          },
          childCount: items.length,
          // 结果重排时把已存在的卡片状态（已加载的封面等）
          // 迁移到新位置，而不是按 index 重建。
          findChildIndexCallback: (key) {
            if (key is! ValueKey<String>) return null;
            final index = items.indexWhere(
              (item) => posterKey(item) == key.value,
            );
            return index < 0 ? null : index;
          },
        ),
      ),
    );
  }
}
