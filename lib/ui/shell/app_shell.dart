import 'dart:ui';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/theme/apple_tokens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../pages/library_page.dart';
import '../pages/search_page.dart';
import '../pages/settings_page.dart';

/// v3.0.0 Apple 视觉外壳：3 个 Tab（搜索 / 追片 / 设置）。
///
/// 窄屏：底部毛玻璃 Tab 栏（半透明 + 模糊 + 细顶线），常驻不自动隐藏。
/// 宽屏（>= 900dp，Windows / 大平板横屏）：左侧栏导航 + 右侧内容区，
/// 同一套 token，不另起一套 Windows 设计；窗口按钮保持系统样式。
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  bool _eulaScheduled = false;
  int _handledSearchSeq = 0;
  final GlobalKey<SettingsPageState> _settingsKey =
      GlobalKey<SettingsPageState>();

  // 底部导航：搜索（含片库浏览）、追片、设置。
  //
  // 三项必须用同一家族的「实心（选中）/ 描边（未选中）」成对图标，才
  // 能在 24 下看起来一样大、一样重。`_rounded` 变体不行：search 与
  // settings 没有 `_outline_rounded` 变体（SDK 里只有
  // `bookmark_outline_rounded`），原来搜索两边都是 `search_rounded`
  //（没有描边态）、设置是 `settings_rounded` 配非 rounded 的
  // `settings_outlined`，实心比描边看着大、看着重，三个混了两种风格，
  // 用户 2026-12-06 15:26 截图反馈大小不一。改成默认家族的实心 /
  // 描边成对（search / bookmark / settings），宽屏侧栏共用同一份
  // `_items`（18 号字），一并统一。
  static const _items = [
    _NavItem(
      icon: Icons.search,
      outline: Icons.search_outlined,
      label: '搜索',
    ),
    // 历史与收藏合并成「追片」一个 Tab：两者是同一件事的两面
    // （看过的 / 想看的），拆成两个 Tab 只是让底部横条多一格。
    _NavItem(
      icon: Icons.bookmark,
      outline: Icons.bookmark_outlined,
      label: '追片',
    ),
    _NavItem(
      icon: Icons.settings,
      outline: Icons.settings_outlined,
      label: '设置',
    ),
  ];

  void _select(int index) {
    if (index == _index) return;
    setState(() => _index = index);
    // 收藏更新检查已下移到 LibraryPage.initState：合并后收藏是追片页的
    // 第二个分页，点开 Tab 不等于打开收藏分页。
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    // 详情页点演员 / 推荐条目 → 切到搜索页并执行一次全源搜索。
    if (app.pendingSearchSeq != _handledSearchSeq) {
      _handledSearchSeq = app.pendingSearchSeq;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // 详情页 / 播放页压在上面时，搜索已经在后台跑起来了，
        // 但用户看到的仍是旧页面；先退回根路由，搜索页才真正可见。
        appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
        _select(0);
      });
    }
    if (!app.eulaAccepted && !_eulaScheduled) {
      _eulaScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => PopScope(
            canPop: false,
            child: _EulaDialog(
              onAccept: () async {
                await app.acceptEula();
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
            ),
          ),
        );
      });
    }

    // 根 Tab 页没有自己的 AppBar：顶部留出状态栏安全区，否则大标题
    // （搜索 / 追片 / 设置）会被画到状态栏下面（v3.0.0 实机反馈）。
    // bottom 交给底栏自己的 SafeArea，避免双倍下边距；桌面端 insets 为 0，
    // 包一层 SafeArea 不产生任何视觉变化。
    final pages = SafeArea(
      top: true,
      bottom: false,
      child: IndexedStack(
        index: _index,
        children: [
          const SearchPage(),
          const LibraryPage(),
          SettingsPage(key: _settingsKey),
        ],
      ),
    );

    final brightness = Theme.of(context).brightness;
    return Scaffold(
      backgroundColor: AppleTokens.groupedBackground(brightness),
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= Responsive.wideLayoutWidth) {
            return Row(
              children: [
                // 宽屏左侧栏同样留出系统栏安全区：大平板横屏时 Logo 与底部
                // 源 / 站点不贴状态栏 / 手势区；Windows 上 insets 为 0，无变化。
                SafeArea(
                  top: true,
                  bottom: true,
                  left: false,
                  right: false,
                  child: _Sidebar(index: _index, onSelect: _select),
                ),
                Container(
                  width: AppleTokens.hairline,
                  color: AppleTokens.separator(brightness),
                ),
                Expanded(child: pages),
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: pages),
              _AppleTabBar(index: _index, onSelect: _select),
            ],
          );
        },
      ),
    );
  }
}

class _NavItem {
  const _NavItem({
    required this.icon,
    required this.outline,
    required this.label,
  });
  final IconData icon;
  final IconData outline;
  final String label;
}

/// 宽屏左侧栏：Logo + 3 个导航项 + 底部当前源 / 站点。
class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return Container(
      width: 208,
      color: AppleTokens.sidebar(brightness),
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 2, 10, 18),
            child: Text(
              '聚剧',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          for (var i = 0; i < _AppShellState._items.length; i++)
            _SidebarItem(
              item: _AppShellState._items[i],
              selected: index == i,
              onTap: () => onSelect(i),
            ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '源：${app.activeProfile?.name ?? '未选择'}\n'
              '站点：${app.activeSite?.displayName ?? '未选择'}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppleTokens.captionSize,
                height: 1.7,
                color: AppleTokens.secondaryText(brightness),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? AppleTokens.sidebarSelected(brightness)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                selected ? item.icon : item.outline,
                size: 18,
                color: theme.colorScheme.onSurface,
              ),
              const SizedBox(width: 10),
              Text(
                item.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 窄屏底部毛玻璃 Tab 栏：半透明底 + 20 模糊 + 0.5px 顶线。
class _AppleTabBar extends StatelessWidget {
  const _AppleTabBar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    // 减弱透明度：Flutter 不暴露系统的「减弱透明度」开关（iOS 减弱透明度 /
    // Windows 透明效果），用同一组系统信号 MediaQuery.disableAnimations
    // （减弱动态效果 / 显示动画开关）作兜底触发器：开着就去掉毛玻璃模糊，
    // 底栏用完全不透明的底色。减弱动效本身由隐式动画自动处理
    // （AnimationBehavior.normal 在 disableAnimations 时跳到终态）。
    final reduceEffects = MediaQuery.disableAnimationsOf(context);
    final bar = SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Row(
          children: [
            for (var i = 0; i < _AppShellState._items.length; i++)
              Expanded(
                child: _NavButton(
                  item: _AppShellState._items[i],
                  selected: index == i,
                  onTap: () => onSelect(i),
                ),
              ),
          ],
        ),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: reduceEffects
            ? AppleTokens.navBar(brightness).withValues(alpha: 1)
            : AppleTokens.navBar(brightness),
        border: Border(
          top: BorderSide(
            color: AppleTokens.separator(brightness),
            width: AppleTokens.hairline,
          ),
        ),
      ),
      child: reduceEffects
          ? bar
          : ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: AppleTokens.blurRadius,
                  sigmaY: AppleTokens.blurRadius,
                ),
                child: bar,
              ),
            ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });
  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurface.withValues(alpha: 0.72);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      // 键盘焦点可见（Windows Tab 导航）。
      focusColor: AppleTokens.focusHighlight(theme.brightness),
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(selected ? item.icon : item.outline, size: 24, color: color),
          const SizedBox(height: 3),
          Text(
            item.label,
            style: TextStyle(
              fontFamily: AppTheme.bodyFontFamily,
              fontFamilyFallback: AppTheme.bodyFontFamilyFallback,
              fontSize: 10,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// 首次启动的用户协议与免责声明。参考原版 Winbox 的免责口径：
/// 软件只是播放器与聚合客户端，内容与来源由使用者自行负责。
class _EulaDialog extends StatelessWidget {
  const _EulaDialog({required this.onAccept});

  final VoidCallback onAccept;

  static const _terms = [
    '本软件是本地播放器与信息聚合客户端，仅用于个人学习、研究与技术交流，不提供、不存储、不分发任何音视频内容。',
    '软件不内置任何影视源或解析接口。所有订阅源均由你自行提供，其内容与合法性由你自行负责。',
    '请遵守你所在地区的法律法规及内容服务条款，不得将本软件用于商业用途或任何违法用途。',
    '使用本软件产生的一切后果由你自行承担；开发者不对第三方内容的可用性、合法性或安全性负责。',
    '软件无账号、无遥测，数据只保存在本机。',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: Icon(Icons.gavel_rounded, color: theme.colorScheme.primary),
      title: const Text('用户协议与免责声明'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '欢迎使用 聚剧。开始使用前，请阅读并同意以下条款：',
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _terms.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${i + 1}.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _terms[i],
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.65,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                '点击「同意并继续」即表示你已阅读并同意以上条款。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.70),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [FilledButton(onPressed: onAccept, child: const Text('同意并继续'))],
    );
  }
}
