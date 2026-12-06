import 'dart:async';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/theme/apple_tokens.dart';
import '../../models/site_config.dart';
import '../../models/source_health.dart';
import '../../state/app_state.dart';
import 'accordion_row.dart';
import 'repo_picker.dart';

/// 源 / 站点两级联级手风琴选择器（v3.0.5，用户 2026-12-06 22:18–22:19 重新设计）：
/// 源行展开后下面就是它的站点；设置页与搜索页共用同一个组件。
///
/// - 搜索页（默认，[showHeader] 为 true）：顶部有一行当前选择（源名 · 站点名），
///   点开展开源列表；站点行是简洁的选择行（名字 + 标签 + 对勾）。
/// - 设置页（[showHeader] 为 false）：不带顶部选择行（外层 _Section 本身就是
///   分组），源列表直接展示；站点列表由调用方提供（管理列表 _SiteList），
///   源行右侧可带管理按钮（刷新 / 重命名 / 删除）。
///
/// 选源即触发后台自动检测：选中某个源后，后台探该源全部可用站点（JAR 站
/// 除外，见 [AppState.autoCheckCurrentSource]），结果逐条写共享健康度，
/// 站点行上的标签陆续出现。用户只看到「选中源 → 加载 → 站点带标签」，
/// 没有「审计」字样、没有检测进度 UI。
class SourceSiteAccordion extends StatefulWidget {
  const SourceSiteAccordion({
    super.key,
    this.showHeader = true,
    this.siteListBuilder,
    this.sourceTrailingBuilder,
    this.groupTrailingBuilder,
    this.detailedSourceRows = false,
  });

  /// 为 true 时顶部显示当前选择行（搜索页）；为 false 时源列表直接展示（设置页）。
  final bool showHeader;

  /// 展开源后渲染站点列表的回调（设置页传管理列表 _SiteList）。不传时用内置
  /// 的简洁选择列表（搜索页）。
  final Widget Function(BuildContext context, List<SourceBean> sites)?
  siteListBuilder;

  /// 源行右侧的管理按钮（设置页传刷新 / 重命名 / 删除）。不传时不显示。
  final Widget Function(BuildContext context, ConfigProfile profile)?
  sourceTrailingBuilder;

  /// 多仓分组行右侧的管理按钮（设置页传刷新 / 删除）。不传时不显示。
  final Widget Function(BuildContext context, ConfigDepotGroup group)?
  groupTrailingBuilder;

  /// 为 true 时源行副标题多显示仓库地址和最后刷新时间（设置页）。
  final bool detailedSourceRows;

  @override
  State<SourceSiteAccordion> createState() => _SourceSiteAccordionState();
}

class _SourceSiteAccordionState extends State<SourceSiteAccordion> {
  bool _open = false;
  String? _expandedProfileId;
  String? _expandedGroupId;
  String? _busyProfileId;
  bool _groupInitDone = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    // 展开的源被外部切走了（比如在别处换了源）：把过期的展开收掉，避免
    // 展开行下面挂着新源的站点列表；不自动展开新源，展开只由用户点源行触发。
    if (_expandedProfileId != null &&
        _expandedProfileId != app.activeProfileId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _expandedProfileId = null);
      });
    }
    // 首次打开默认展开当前源所在的多仓（子仓时），和旧的源列表保持一致。
    if (!_groupInitDone) {
      _groupInitDone = true;
      final depotId = app.activeProfile?.depotId;
      if (depotId != null) _expandedGroupId = depotId;
    }
    if (!widget.showHeader) return _sourceList(app);
    return _header(app);
  }

  Widget _header(AppState app) {
    final profile = app.activeProfile;
    final site = app.activeSite;
    final allSites = app.searchAllSites;
    final healthyCount = app.healthyLibrarySites.length;
    return AccordionRow(
      icon: Icons.subscriptions_rounded,
      title: allSites
          ? '全部源 · 全部站点'
          : '${profile?.name ?? '未选择'} · ${site?.displayName ?? '未选择站点'}',
      subtitleLines: [
        if (allSites)
          '已开启搜索全部站，源 / 站点选择器暂时不可用'
        else
          '源：${profile?.name ?? '未选择'} / 站点：${site?.displayName ?? '未选择'} · '
              '$healthyCount / ${app.usableSites.length} 个健康',
      ],
      expanded: _open && !allSites,
      enabled: !allSites,
      onTap: _toggleOpen,
      body: _sourceList(app),
    );
  }

  void _toggleOpen() {
    if (AppScope.of(context).searchAllSites) return;
    setState(() => _open = !_open);
  }

  Widget _sourceList(AppState app) {
    if (app.standaloneVodProfiles.isEmpty && app.depotGroups.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('还没有订阅，请先在设置里导入'),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final profile in app.standaloneVodProfiles)
          _sourceRow(app, profile),
        for (final group in app.depotGroups) _groupRow(app, group),
      ],
    );
  }

  List<String> _sourceSubtitleLines(ConfigProfile profile) {
    final lines = <String>[
      profile.isLazy
          ? '未加载 · 点按加载'
          : '${profile.siteCount} 站点 · ${profile.report.ok} 可用'
                '${profile.report.degraded > 0 ? ' / ${profile.report.degraded} 降级' : ''}',
      if (profile.loadError.isNotEmpty) '加载失败，点按重试',
      if (widget.detailedSourceRows && profile.url.isNotEmpty) profile.url,
      if (widget.detailedSourceRows)
        profile.lastRefreshAt == null
            ? '未刷新'
            : '上次刷新 ${_formatRefreshAt(profile.lastRefreshAt!)}',
    ];
    return lines;
  }

  static String _formatRefreshAt(DateTime at) {
    final now = DateTime.now();
    final diff = now.difference(at);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    return '${at.year}-${at.month.toString().padLeft(2, '0')}-'
        '${at.day.toString().padLeft(2, '0')}';
  }

  Widget _sourceRow(AppState app, ConfigProfile profile) {
    final theme = Theme.of(context);
    final active = app.activeProfileId == profile.id;
    final expanded = _expandedProfileId == profile.id;
    final trailingBuilder = widget.sourceTrailingBuilder;
    final row = AccordionRow(
      title: profile.name,
      titleSize: 14,
      titleWeight: FontWeight.w700,
      titleColor: active ? theme.colorScheme.primary : null,
      subtitleLines: _sourceSubtitleLines(profile),
      subtitleSize: 10,
      trailing: _busyProfileId == profile.id || trailingBuilder != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busyProfileId == profile.id)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (trailingBuilder != null) trailingBuilder(context, profile),
              ],
            )
          : null,
      expanded: expanded,
      onTap: () => _selectSource(profile),
      body: expanded ? _siteListBody(app) : null,
    );
    if (!active) return row;
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: row,
    );
  }

  Widget _groupRow(AppState app, ConfigDepotGroup group) {
    final theme = Theme.of(context);
    final activeInside = app.activeProfile?.depotId == group.id;
    final expanded = _expandedGroupId == group.id;
    final trailingBuilder = widget.groupTrailingBuilder;
    return AccordionRow(
      title: group.name,
      titleSize: 14,
      titleWeight: FontWeight.w700,
      titleColor: activeInside ? theme.colorScheme.primary : null,
      subtitleLines: [
        '${group.children.length} 个子仓 · ${group.loadedCount} 已加载'
            '${activeInside ? ' · 当前子仓在此' : ''}',
      ],
      subtitleSize: 10,
      trailing: trailingBuilder == null
          ? null
          : trailingBuilder(context, group),
      expanded: expanded,
      onTap: () => _toggleGroup(group),
      body: expanded
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final child in group.children) _sourceRow(app, child),
              ],
            )
          : null,
    );
  }

  void _toggleGroup(ConfigDepotGroup group) {
    setState(() {
      _expandedGroupId = _expandedGroupId == group.id ? null : group.id;
    });
  }

  Widget _siteListBody(AppState app) {
    final sites = app.config?.sites ?? const <SourceBean>[];
    final builder = widget.siteListBuilder;
    if (builder != null) return builder(context, sites);
    return _SearchSiteList(sites: sites, onSelect: _selectSite);
  }

  /// 选源：激活（懒加载源先拉取）→ 展开站点列表 → 后台自动检测该源全部站点。
  ///
  /// 已是当前源时只展开 / 收起；后台检测由会话标记去重，重复点也不会多跑。
  Future<void> _selectSource(ConfigProfile profile) async {
    final app = AppScope.of(context);
    if (app.activeProfileId == profile.id) {
      setState(() {
        _expandedProfileId = _expandedProfileId == profile.id
            ? null
            : profile.id;
      });
      unawaited(app.autoCheckCurrentSource());
      return;
    }
    setState(() => _busyProfileId = profile.id);
    await activateProfileWithFeedback(context, profile.id);
    if (!mounted) return;
    final ok = app.activeProfileId == profile.id;
    setState(() {
      _busyProfileId = null;
      if (ok) _expandedProfileId = profile.id;
    });
    if (ok) unawaited(app.autoCheckCurrentSource());
  }

  Future<void> _selectSite(SourceBean site) async {
    final app = AppScope.of(context);
    await app.setActiveSite(site.key);
    if (!mounted) return;
    if (widget.showHeader) setState(() => _open = false);
  }
}

/// 搜索页的简洁站点选择列表：名字 + 标签 + 对勾；挂载后自动滚到已选站点。
class _SearchSiteList extends StatefulWidget {
  const _SearchSiteList({required this.sites, required this.onSelect});

  final List<SourceBean> sites;
  final ValueChanged<SourceBean> onSelect;

  @override
  State<_SearchSiteList> createState() => _SearchSiteListState();
}

class _SearchSiteListState extends State<_SearchSiteList> {
  final _controller = ScrollController();
  final _selectedKey = GlobalKey();
  final _firstKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 两段滚到已选站点：先按首行高度估算偏移（远处的行此时还没建出来），
  /// 再在下一帧用 ensureVisible 精确对齐。
  void _scrollToSelected() {
    if (!mounted || !_controller.hasClients) return;
    final app = AppScope.of(context);
    final index = widget.sites.indexWhere((s) => s.key == app.activeSite?.key);
    if (index <= 0) return;
    final firstBox = _firstKey.currentContext?.findRenderObject() as RenderBox?;
    final rowHeight = firstBox?.size.height ?? 0.0;
    if (rowHeight <= 0) return;
    final position = _controller.position;
    final target =
        (index * rowHeight + rowHeight / 2 - position.viewportDimension / 2)
            .clamp(0.0, position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpTo(target);
    } else {
      _controller.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _selectedKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final sites = widget.sites;
    if (sites.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('这个源下还没有站点'),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: ListView.builder(
        controller: _controller,
        shrinkWrap: true,
        itemCount: sites.length,
        itemBuilder: (context, index) {
          final site = sites[index];
          final active = app.activeSite?.key == site.key;
          final tags = app.siteHealthTags(site);
          return InkWell(
            key: index == 0 ? _firstKey : (active ? _selectedKey : null),
            borderRadius: BorderRadius.circular(8),
            focusColor: AppleTokens.focusHighlight(brightness),
            onTap: () => widget.onSelect(site),
            child: Container(
              decoration: active
                  ? BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    )
                  : null,
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          site.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: active ? theme.colorScheme.primary : null,
                          ),
                        ),
                        if (tags.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 4,
                              children: [
                                for (final tag in tags) _SiteTagChip(tag: tag),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (active) ...[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.check,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 站点健康标签小芯片（和设置页管理列表里的 _HealthTagChip 同款式）。
class _SiteTagChip extends StatelessWidget {
  const _SiteTagChip({required this.tag});

  final SiteHealthTag tag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final color = switch (tag) {
      SiteHealthTag.healthy => const Color(0xFF4CAF50),
      SiteHealthTag.abnormal => theme.colorScheme.error,
      SiteHealthTag.cooling =>
        brightness == Brightness.dark
            ? const Color(0xFFFFB340)
            : const Color(0xFFA85400),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        tag.label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
