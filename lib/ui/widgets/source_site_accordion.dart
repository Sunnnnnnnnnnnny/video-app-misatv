import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/theme/apple_tokens.dart';
import '../../models/site_config.dart';
import '../../state/app_state.dart';
import 'accordion_row.dart';
import 'apple_widgets.dart';
import 'repo_picker.dart';

/// 搜索页「源 / 站点」两级手风琴选择器（视觉稿 v3.0.2）。
///
/// 原来「源」「站点」两张卡片合成一行：点一下在原地展开，先选源，
/// 再选这个源下面的站，点站名选定并收起，一次只展开一个源。
/// 与设置页「订阅与站点」共用 [AccordionRow]，同一种交互。
/// 搜索全部站打开时整行置灰、不可点。
class SourceSiteAccordion extends StatefulWidget {
  const SourceSiteAccordion({super.key});

  @override
  State<SourceSiteAccordion> createState() => _SourceSiteAccordionState();
}

class _SourceSiteAccordionState extends State<SourceSiteAccordion> {
  /// 选择器是否展开。
  bool _open = false;

  /// 当前展开站点的源 id（独立订阅或多仓子仓）；一次只展开一个。
  String? _expandedSourceId;

  /// 当前展开子仓列表的多仓 id。
  String? _expandedGroupId;

  /// 正在切换激活的源 id（行尾转圈）。
  String? _busyProfileId;

  /// 站点列表的滚动控制器：展开当前源后用它把列表滚到选中站点。
  final _siteScrollController = ScrollController();

  /// 首行 key：用首行的实测行高算滚动偏移（各行同一样式、等高）。
  final _firstSiteRowKey = GlobalKey();

  /// 选中行 key：跳完后用它再精确居中一次，修正 1–2px 的行高偏差。
  final _selectedSiteRowKey = GlobalKey();

  @override
  void dispose() {
    _siteScrollController.dispose();
    super.dispose();
  }

  void _toggleOpen() {
    final app = AppScope.of(context);
    setState(() {
      _open = !_open;
      if (_open) {
        // 打开时默认展开当前源（多仓子仓时同时展开它所在的多仓）。
        _expandedSourceId = app.activeProfileId;
        final depotId = app.activeProfile?.depotId ?? '';
        _expandedGroupId = depotId.isEmpty ? null : depotId;
      }
    });
    // 搜索全部站打开时选择器置灰不展开，不用滚。
    if (_open && !app.searchAllSites) _scheduleScrollToSelected();
  }

  Future<void> _toggleSource(ConfigProfile profile) async {
    final app = AppScope.of(context);
    if (_expandedSourceId == profile.id && app.activeProfileId == profile.id) {
      setState(() => _expandedSourceId = null);
      return;
    }
    if (app.activeProfileId != profile.id) {
      setState(() => _busyProfileId = profile.id);
      await activateProfileWithFeedback(context, profile.id);
      if (!mounted) return;
      setState(() => _busyProfileId = null);
      // 激活失败（懒加载子仓拉取失败等）时不展开，等用户重试。
      if (app.activeProfileId != profile.id) return;
    }
    setState(() {
      _expandedSourceId = profile.id;
      // 独立源展开时收起多仓；子仓展开时所在多仓保持打开。
      if (!profile.isDepotChild) _expandedGroupId = null;
    });
    _scheduleScrollToSelected();
  }

  void _toggleGroup(ConfigDepotGroup group) {
    setState(() {
      if (_expandedGroupId == group.id) {
        _expandedGroupId = null;
        _expandedSourceId = null;
      } else {
        _expandedGroupId = group.id;
        _expandedSourceId = null;
      }
    });
  }

  /// 当前源的可用站点（与 [_siteList] 显示的是同一份列表）。
  List<SourceBean> _usableSites(AppState app) =>
      (app.config?.sites ?? const <SourceBean>[])
          .where(app.isSiteUsable)
          .toList();

  /// 展开后下一帧再滚：等这一帧的列表布局完成，首行已有实测行高。
  /// 手风琴本体没有高度动画（只有箭头旋转 200ms），一帧就够。
  void _scheduleScrollToSelected() {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelectedSite(),
    );
  }

  /// 展开当前源时把站点列表滚到选中站点所在位置（选中行居中可见）。
  ///
  /// 只滚当前源的选中站：选中站不在这份列表里（例如刚切到别的源，
  /// 旧选中站不在新源里）时不滚，列表保持从顶部看。选中站已在顶部
  /// （下标 0）时也不用滚。
  void _scrollToSelectedSite() {
    if (!mounted || !_siteScrollController.hasClients) return;
    final app = AppScope.of(context);
    final sites = _usableSites(app);
    final selectedIndex = sites.indexWhere(
      (s) => s.key == app.activeSite?.key,
    );
    if (selectedIndex <= 0) return;
    // 各行同一样式、等高：用首行的实测行高算偏移，不写死数值
    // （字号、Dynamic Type 变了也准）。
    final firstRow = _firstSiteRowKey.currentContext?.findRenderObject();
    final rowHeight = firstRow is RenderBox ? firstRow.size.height : 0.0;
    if (rowHeight <= 0) return;
    final position = _siteScrollController.position;
    final target =
        (selectedIndex * rowHeight +
                rowHeight / 2 -
                position.viewportDimension / 2)
            .clamp(0.0, position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      _siteScrollController.jumpTo(target);
    } else {
      _siteScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
    // 兜底：跳完后选中行已建出来，再用它精确居中一次，修正 1–2px
    // 的行高偏差（选中行多个对勾图标，行高可能略高）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selectedContext = _selectedSiteRowKey.currentContext;
      if (selectedContext == null) return;
      Scrollable.ensureVisible(
        selectedContext,
        alignment: 0.5,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
      );
    });
  }

  Future<void> _selectSite(AppState app, SourceBean site) async {
    await app.setActiveSite(site.key);
    if (!mounted) return;
    setState(() {
      _open = false;
      _expandedSourceId = null;
      _expandedGroupId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final profile = app.activeProfile;
    final site = app.activeSite;
    final allSites = app.searchAllSites;
    final totalSubs = app.standaloneVodProfiles.length + app.depotGroups.length;
    return AppleGroup(
      children: [
        AccordionRow(
          icon: Icons.subscriptions_rounded,
          title: allSites
              ? '全部源 · 全部站点'
              : '${profile?.name ?? '未选择'} · ${site?.displayName ?? '未选择站点'}',
          subtitleLines: [
            if (allSites)
              '已开启搜索全部站，源/站点选择器暂时不可用'
            else
              '源：${profile?.name ?? '未选择'}（$totalSubs 个订阅）'
                  ' / 站点：${site?.displayName ?? '未选择'}'
                  ' · ${app.usableSites.length} 个可用',
          ],
          expanded: _open && !allSites,
          enabled: !allSites,
          onTap: _toggleOpen,
          body: _buildSourceList(app),
        ),
      ],
    );
  }

  Widget _buildSourceList(AppState app) {
    final profiles = app.standaloneVodProfiles;
    final groups = app.depotGroups;
    if (profiles.isEmpty && groups.isEmpty) {
      // 导入入口只在设置里：这里没有订阅时只给中性提示，不放导入按钮。
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('还没有订阅，请先在设置里导入'),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final profile in profiles) _sourceRow(app, profile),
        for (final group in groups) _groupRow(app, group),
      ],
    );
  }

  Widget _sourceRow(AppState app, ConfigProfile profile) {
    final active = app.activeProfileId == profile.id;
    final expanded = _expandedSourceId == profile.id && active;
    return AccordionRow(
      title: profile.name,
      titleSize: 15,
      titleColor: active ? Theme.of(context).colorScheme.primary : null,
      subtitleLines: [
        profile.isLazy ? '未加载 · 点按加载' : '${profile.siteCount} 个站',
      ],
      trailing: _busyProfileId == profile.id
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      expanded: expanded,
      onTap: () => _toggleSource(profile),
      body: expanded ? _siteList(app) : null,
    );
  }

  Widget _groupRow(AppState app, ConfigDepotGroup group) {
    final activeInside = app.activeProfile?.depotId == group.id;
    final expanded = _expandedGroupId == group.id;
    return AccordionRow(
      title: group.name,
      titleSize: 15,
      titleColor: activeInside ? Theme.of(context).colorScheme.primary : null,
      subtitleLines: [
        '${group.children.length} 个子仓 · ${group.loadedCount} 已加载',
      ],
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

  /// 当前源的可用站点（站点可能有上百个：限高后在手风琴内滚动）。
  ///
  /// 选中行高亮：强调色 8% 透明度的圆角底色 + 行尾对勾，加粗与强调蓝
  /// 文字保留；未选中行不变。展开当前源时列表自动滚到选中行
  /// （见 [_scrollToSelectedSite]），不用手动翻。
  Widget _siteList(AppState app) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final secondary = AppleTokens.secondaryText(brightness);
    final sites = _usableSites(app);
    if (sites.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('这个源下没有可用站点'),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: ListView.builder(
        controller: _siteScrollController,
        shrinkWrap: true,
        itemCount: sites.length,
        itemBuilder: (context, index) {
          final site = sites[index];
          final active = app.activeSite?.key == site.key;
          final unsupported = app.searchService.isSearchUnsupported(site.key);
          final empty = app.homeProbeOf(site.key)?.status == 'empty';
          final warn = unsupported || empty;
          return InkWell(
            // 键盘焦点可见（Windows Tab 导航）。
            borderRadius: BorderRadius.circular(8),
            focusColor: AppleTokens.focusHighlight(brightness),
            onTap: () => _selectSite(app, site),
            // 首行与选中行挂 key 供自动定位量行高 / 精确居中；选中行是
            // 首行时（下标 0，不用滚）只挂首行 key。
            key: index == 0
                ? _firstSiteRowKey
                : (active ? _selectedSiteRowKey : null),
            child: Container(
              decoration: active
                  ? BoxDecoration(
                      color: theme.colorScheme.primary.withValues(
                        alpha: 0.08,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    )
                  : null,
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: warn
                          ? const Color(0xFFFF9F0A)
                          : AppleTokens.success,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      site.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? theme.colorScheme.primary : null,
                      ),
                    ),
                  ),
                  Text(
                    unsupported ? '暂不支持搜索' : (empty ? '暂无内容' : '可用'),
                    style: TextStyle(
                      fontSize: 11,
                      // 警告文字用深橙（浅色 #A85400，过 4.5:1），
                      // 圆点保持亮橙（装饰性）；次要文字与强调蓝保持苹果原值。
                      color: unsupported
                          ? AppleTokens.warningText(brightness)
                          : secondary,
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
