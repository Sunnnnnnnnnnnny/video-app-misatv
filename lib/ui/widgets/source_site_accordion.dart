import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/theme/apple_tokens.dart';
import '../../models/site_config.dart';
import '../../state/app_state.dart';
import 'accordion_row.dart';
import 'apple_widgets.dart';

/// 搜索页片库区的站点选择器（任务 16，2026-12-06）：只切站点，不切源。
///
/// 原来是两级手风琴（先选源、再选这个源下面的站）；现在源的切换只在设置页
/// 的「源」分组里做（任务 15），这里只列当前源下的站点，并且只列健康的站
/// （健康口径与任务 15 一致：可用且未冷却、未被标记失败；没审计过、无失败
/// 记录的站按健康算）。选择器头部仍显示当前源（只作标识，不可点切换）+
/// 当前站点；副标题写该源的站点数（健康 / 可用）。
/// 设置页的「站点」分组不受这条限制：那里是管理列表，展示该源的全部站点
/// 并带健康标签，不要只列健康的。
/// 「搜索全部站」开关、类型 chips、搜索行为都不动（只改片库区的切换器）。
class SourceSiteAccordion extends StatefulWidget {
  const SourceSiteAccordion({super.key});

  @override
  State<SourceSiteAccordion> createState() => _SourceSiteAccordionState();
}

class _SourceSiteAccordionState extends State<SourceSiteAccordion> {
  /// 选择器是否展开。
  bool _open = false;

  /// 站点列表的滚动控制器：展开后用它把列表滚到选中站点。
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
    setState(() => _open = !_open);
    // 搜索全部站打开时选择器置灰不展开，不用滚。
    if (_open && !app.searchAllSites) _scheduleScrollToSelected();
  }

  /// 当前源下片库可展示的健康站点（与自动跳转候选同一份列表；
  /// healthyLibrarySites 已是当前源的可用站再按健康过滤）。
  List<SourceBean> _healthySites(AppState app) => app.healthyLibrarySites;

  /// 展开后下一帧再滚：等这一帧的列表布局完成，首行已有实测行高。
  /// 手风琴本体没有高度动画（只有箭头旋转 200ms），一帧就够。
  void _scheduleScrollToSelected() {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToSelectedSite(),
    );
  }

  /// 展开时把站点列表滚到选中站点所在位置（选中行居中可见）。
  ///
  /// 只滚列表里的选中站：选中站不在这份健康列表里（例如当前站在设置页
  /// 被切到了一个不健康的站）时不滚，列表保持从顶部看。选中站已在顶部
  /// （下标 0）时也不用滚。
  void _scrollToSelectedSite() {
    if (!mounted || !_siteScrollController.hasClients) return;
    final app = AppScope.of(context);
    final sites = _healthySites(app);
    final selectedIndex = sites.indexWhere((s) => s.key == app.activeSite?.key);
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
    setState(() => _open = false);
    // 用户主动切站：对新选中的站做一次单站审计（异步，不阻塞切换；
    // 不放进 setActiveSite——自动跳转、首次加载、恢复选中这些程序切换
    // 不要重复触发）。探出来不健康时按片库规则跳到下一个健康站，并明确
    // 提示，不要悄悄跳。
    final (:health, :jumpedTo) = await app.probeSiteAfterUserSwitch(site);
    if (!mounted) return;
    if (jumpedTo != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '「${site.displayName}」${health.message}，已切换到「${jumpedTo.displayName}」',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final profile = app.activeProfile;
    final site = app.activeSite;
    final allSites = app.searchAllSites;
    // 副标题的 H / N：H = 健康站数，N = 可用站数（不是全部站数：不可用的站
    // 本来也不进片库，不计入总数）。
    final healthyCount = _healthySites(app).length;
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
              '源：${profile?.name ?? '未选择'}'
                  ' / 站点：${site?.displayName ?? '未选择'}'
                  ' · $healthyCount / ${app.usableSites.length} 个健康',
          ],
          expanded: _open && !allSites,
          enabled: !allSites,
          onTap: _toggleOpen,
          body: _siteList(app),
        ),
      ],
    );
  }

  /// 当前源的健康站点（站点可能有上百个：限高后在手风琴内滚动）。
  ///
  /// 选中行高亮：强调色 8% 透明度的圆角底色 + 行尾对勾，加粗与强调蓝
  /// 文字保留；未选中行不变。展开时列表自动滚到选中行
  /// （见 [_scrollToSelectedSite]），不用手动翻。
  Widget _siteList(AppState app) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final secondary = AppleTokens.secondaryText(brightness);
    final sites = _healthySites(app);
    if (app.standaloneVodProfiles.isEmpty && app.depotGroups.isEmpty) {
      // 导入入口只在设置里：这里没有订阅时只给中性提示，不放导入按钮。
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('还没有订阅，请先在设置里导入'),
      );
    }
    if (sites.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('这个源下没有健康站点'),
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
                      color: theme.colorScheme.primary.withValues(alpha: 0.08),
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
