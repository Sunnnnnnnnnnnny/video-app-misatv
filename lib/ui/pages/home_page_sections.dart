part of 'home_page.dart';

// B4 build 瘦身（v3.4.4）：home_page build 内网盘回落页/目录面包屑/
// 刷新提示条/海报网格/回到顶部按钮外提到本文件（本地独有 part），
// 原文件只留接线。纯搬运：布局参数/样式/文案/交互与外提前逐行一致，
// 状态与回调经构造参数传递。平板列数/安卓竖屏至少 3 列等规则留在
// build 计算 gridDelegate 后传入，未动。

/// B4 外提：网盘配置源回落登录面板整页（原 home_page build 内）。
class _DriveConfigFallbackView extends StatelessWidget {
  const _DriveConfigFallbackView({
    required this.app,
    required this.site,
    required this.classNames,
    required this.scrollController,
  });

  final AppState app;
  final SourceBean site;
  final List<String> classNames;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) {
        final width = MediaQuery.sizeOf(context).width;
        final isNarrow = width < 720;
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: CustomScrollView(
              controller: scrollController,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      isNarrow ? 18 : 28,
                      8,
                      isNarrow ? 18 : 28,
                      12,
                    ),
                    child: _Header(hidden: 0),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                        child: DriveConfigPanel(
                          app: app,
                          site: site,
                          classNames: classNames,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// B4 外提：目录下钻面包屑 sliver（原 home_page build 内）。
class _FolderBreadcrumb extends StatelessWidget {
  const _FolderBreadcrumb({
    required this.folders,
    required this.isNarrow,
    required this.onLeaveFolder,
  });

  final List<_FolderEntry> folders;
  final bool isNarrow;
  final VoidCallback onLeaveFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          isNarrow ? 18 : 28,
          0,
          isNarrow ? 18 : 28,
          8,
        ),
        child: Row(
          children: [
            TextButton.icon(
              onPressed: onLeaveFolder,
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: Text(
                folders.last.parentName.isEmpty
                    ? '返回分类'
                    : '返回「${folders.last.parentName}」',
              ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                folders.map((folder) => folder.name).join(' / '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// B4 外提：后台刷新提示条 sliver（原 home_page build 内）。
class _RevalidatingBanner extends StatelessWidget {
  const _RevalidatingBanner({required this.siteName, required this.isNarrow});

  final String siteName;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          isNarrow ? 18 : 28,
          0,
          isNarrow ? 18 : 28,
          10,
        ),
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '正在更新「$siteName」的最新内容…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// B4 外提：首页海报网格 sliver（原 home_page build 内）。
class _HomePosterGrid extends StatelessWidget {
  const _HomePosterGrid({
    required this.items,
    required this.gridDelegate,
    required this.isNarrow,
    required this.onOpenDetail,
  });

  final List<VodItem> items;
  final SliverGridDelegate gridDelegate;
  final bool isNarrow;
  final void Function(BuildContext, VodItem) onOpenDetail;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        isNarrow ? 18 : 28,
        4,
        isNarrow ? 18 : 28,
        12,
      ),
      sliver: SliverGrid(
        gridDelegate: gridDelegate,
        delegate: SliverChildBuilderDelegate((context, index) {
          final item = items[index];
          // 云盘配置操作项不用海报卡片：蜘蛛给的 vod_pic 是图床
          // URL，缺参数/签名时图床回一张 HTTP 200 的错误图
          // （白底裂图 + 「参数错误」四字），Flutter 认为加载
          // 成功，errorBuilder 永远不触发。只画图标 + 名字，
          // 点按走网盘配置面板（onOpenDetail 里拦截）。
          if (isDriveConfigItem(item)) {
            return _DriveConfigTile(
              item: item,
              onTap: () => onOpenDetail(context, item),
            );
          }
          return PosterCard(
            item: item,
            badge: item.isFolder ? '分类' : '',
            onTap: () => onOpenDetail(context, item),
            onSecondaryLongPress: () =>
                AppScope.of(context).requestSearch(item.name),
          );
        }, childCount: items.length),
      ),
    );
  }
}

/// B4 外提：瀑布模式回到顶部按钮（原 home_page build 内）。
class _BackToTopButton extends StatelessWidget {
  const _BackToTopButton({required this.visible, required this.onTap});

  final bool visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned(
      right: 18,
      bottom: 16,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: Tooltip(
            message: '回到顶部',
            child: Material(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.9,
              ),
              elevation: 3,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Icon(
                    Icons.vertical_align_top_rounded,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
