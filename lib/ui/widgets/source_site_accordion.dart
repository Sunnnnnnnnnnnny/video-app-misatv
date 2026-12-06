import 'dart:async';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/site_config.dart';
import '../../state/app_state.dart';
import 'accordion_row.dart';

/// 切换订阅并兜底错误：懒加载子仓可能拉取失败，不能把异常抛给回调。
///
/// 原来在 `repo_picker.dart`（v3.0.5 删掉该文件：两个仓库选择弹层
/// `showRepoPicker` / `showImmersiveRepoPicker` 都已无调用方，沉浸版
/// 随 TV 版在 v2.0.0 已删）；只剩这个函数还在被手风琴用，移到这里。
Future<void> activateProfileWithFeedback(
  BuildContext context,
  String id,
) async {
  final app = AppScope.of(context);
  try {
    await app.activateProfile(id);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('切换失败：$e')));
    }
  }
}

/// 源 / 站点两级联级手风琴选择器（v3.0.5，用户 2026-12-06 22:18–22:19
/// 重新设计；2026-12-06 22:42 用户纠正「只是不要选择」：只在设置页用，
/// 搜索页（片库）里不要选择器，片库的浏览（海报墙 / 自动跳转 / 首页加载）
/// 与搜索都不动）。
///
/// 设置页「订阅与站点」分组里用：源列表直接展示（外层 _Section 本身就是
/// 分组，不带顶部选择行）；源行展开后下面就是它的站点（管理列表 _SiteList，
/// 由调用方通过 [siteListBuilder] 提供），源行右侧可带管理按钮
/// （刷新 / 重命名 / 删除），多仓行右侧可带刷新 / 删除。
///
/// 选源即触发后台自动检测：选中某个源后，后台探该源全部可用站点（JAR 站
/// 除外，见 [AppState.autoCheckCurrentSource]），结果逐条写共享健康度，
/// 站点行上的标签陆续出现。用户只看到「选中源 → 加载 → 站点带标签」，
/// 没有「审计」字样、没有检测进度 UI。
///
/// 两小时节流（用户 2026-12-06 22:56）：两小时内再次选中已检测过的源
/// 不重新检测，直接用最近一次的结果；每个源行上另有一个小刷新按钮
/// （「刷新站点状态」，不抢眼，检测时变小转圈），点它立即重新检测该源
/// 全部站点，不受节流限制。
class SourceSiteAccordion extends StatefulWidget {
  const SourceSiteAccordion({
    super.key,
    required this.siteListBuilder,
    this.sourceTrailingBuilder,
    this.groupTrailingBuilder,
    this.detailedSourceRows = false,
  });

  /// 展开源后渲染站点列表的回调（设置页传管理列表 _SiteList）。
  final Widget Function(BuildContext context, List<SourceBean> sites)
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
  String? _expandedProfileId;
  String? _expandedGroupId;
  String? _busyProfileId;
  String? _checkingProfileId;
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
    return _sourceList(app);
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
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 手动刷新站点状态（用户 2026-12-06 22:56）：立即重新检测该源
          // 全部站点，不受两小时节流限制。图标用 sync（与管理按钮的
          // refresh_rounded 区分开，两个刷新放一起不至于认错），比管理
          // 按钮更小、更淡，不抢眼；检测时变成小转圈。不要「审计」字样。
          if (_checkingProfileId == profile.id)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            IconButton(
              tooltip: '刷新站点状态',
              onPressed: _busyProfileId == profile.id
                  ? null
                  : () => _refreshSource(profile),
              icon: const Icon(Icons.sync_rounded, size: 16),
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            ),
          if (_busyProfileId == profile.id)
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          if (trailingBuilder != null) trailingBuilder(context, profile),
        ],
      ),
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
    return widget.siteListBuilder(context, sites);
  }

  /// 源行上的刷新按钮：立即重新检测该源全部站点的状态，不受两小时节流限制。
  ///
  /// 不是当前源时先激活它（懒加载源先拉取，失败弹提示、不检测），再检测；
  /// 已是当前源时直接检测。检测时按钮变成小转圈，检测完标签更新。
  Future<void> _refreshSource(ConfigProfile profile) async {
    final app = AppScope.of(context);
    if (app.activeProfileId != profile.id) {
      setState(() => _busyProfileId = profile.id);
      await activateProfileWithFeedback(context, profile.id);
      if (!mounted) return;
      final ok = app.activeProfileId == profile.id;
      setState(() {
        _busyProfileId = null;
        if (ok) _expandedProfileId = profile.id;
      });
      if (!ok) return;
    }
    setState(() => _checkingProfileId = profile.id);
    await app.recheckCurrentSource();
    if (mounted) {
      // 刷新是冲着这个源的站点来的：行保持展开，标签更新后用户直接看到。
      // 刷新按钮在行内，点它也可能顺带触发行切换，这里收尾时重新展开兜底。
      setState(() {
        _checkingProfileId = null;
        _expandedProfileId = profile.id;
      });
    }
  }

  /// 选源：激活（懒加载源先拉取）→ 展开站点列表 → 后台自动检测该源全部站点。
  ///
  /// 已是当前源时只展开 / 收起；后台检测受两小时节流限制，重复点也不会多跑。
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
}
