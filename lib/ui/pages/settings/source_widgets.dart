part of '../settings_page.dart';

/// 标签颜色（交互稿 v3.0.6 的色板，浅色 / 深色两套）：标签行整行色块与
/// 站点行上的小标签 pill 共用；`null` 是「未检测」组的中性灰（不是标签）。
({Color bg, Color fg}) _healthTagColors(
  SiteHealthTag? tag,
  Brightness brightness,
) {
  final dark = brightness == Brightness.dark;
  return switch (tag) {
    SiteHealthTag.healthy =>
      dark
          ? (
              bg: const Color.fromRGBO(48, 209, 88, 0.18),
              fg: const Color(0xFF30D158),
            )
          : (bg: const Color(0xFFE3F9E8), fg: const Color(0xFF1D7A33)),
    SiteHealthTag.abnormal =>
      dark
          ? (
              bg: const Color.fromRGBO(255, 69, 58, 0.18),
              fg: const Color(0xFFFF6961),
            )
          : (bg: const Color(0xFFFDE8E7), fg: const Color(0xFFC0261D)),
    SiteHealthTag.cooling =>
      dark
          ? (
              bg: const Color.fromRGBO(142, 142, 147, 0.25),
              fg: const Color(0xFFAEAEB2),
            )
          : (bg: const Color(0xFFE8EEF5), fg: const Color(0xFF5B6B7F)),
    SiteHealthTag.filtered =>
      dark
          ? (
              bg: const Color.fromRGBO(175, 82, 222, 0.20),
              fg: const Color(0xFFBF5AF2),
            )
          : (bg: const Color(0xFFF3E8FD), fg: const Color(0xFF7A3EC8)),
    null =>
      dark
          ? (
              bg: const Color.fromRGBO(118, 118, 128, 0.24),
              fg: const Color(0xFF98989D),
            )
          : (bg: const Color(0xFFECECEF), fg: const Color(0xFF6E6E73)),
  };
}

/// 站点行上的小标签 pill（一个站符合几个挂几个；异常 pill 长按 / 悬停
/// 显示最近一次探测的失败原因）。
class _TagPill extends StatelessWidget {
  const _TagPill({required this.tag, this.message});
  final SiteHealthTag tag;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final colors = _healthTagColors(tag, Theme.of(context).brightness);
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        tag.label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: colors.fg,
        ),
      ),
    );
    if (message == null || message!.isEmpty) return pill;
    return Tooltip(message: message!, child: pill);
  }
}

/// 站点行尾的选择圆（交互稿 v3.0.6）：16px，固定在行尾一直都在——
/// 没选中是空心圆，选中是实心圆（强调色填充）；圆的位置和大小固定不变，
/// 选中时标签 pills 不挪位。不可用站点的圆是灰的（选不中）。
class _SelectionCircle extends StatelessWidget {
  const _SelectionCircle({required this.selected, required this.enabled});
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.primary
        : enabled
        ? theme.colorScheme.onSurface.withValues(alpha: 0.30)
        : theme.disabledColor;
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? color : Colors.transparent,
        border: Border.all(color: color, width: 2),
      ),
    );
  }
}

/// 设置页「订阅与站点」手风琴里展开源后显示的标签分组选择器（v3.0.6，
/// 交互稿 juju-ui-mockup-v3.0.6-selector.html）。
///
/// 一级源 → 二级标签 → 三级标签下的站点；站点是最后一层，点一下就是
/// 选中，没有下一级。标签行是动态的：只有非空组才显示（有几个标签就有
/// 几行），顺序固定：健康、异常、冷却中、过滤；没挂任何标签的站（JAR 站
/// 与还没探过的站）进最后的「未检测」组——JAR 站不参与审计，永远没标签，
/// 没有这一组它们在选择器里就选不到了。
///
/// 样式按交互稿：标签行是整行带颜色的色块（标签色底 + 粗体彩字 + 右边
/// 「N 个站点」）；站点行是普通文字行（站点名 + 小标签 pills + 右边 16px
/// 选择圆）。站点可能有上百个：展开的标签组内限制高度，在组内滚动，
/// 避免整页被拉得很长；当前站点行自动滚动到可见位置。
class _TagGroupedSiteSelector extends StatefulWidget {
  const _TagGroupedSiteSelector({required this.sites, required this.app});
  final List<SourceBean> sites;
  final AppState app;

  @override
  State<_TagGroupedSiteSelector> createState() =>
      _TagGroupedSiteSelectorState();
}

class _TagGroupedSiteSelectorState extends State<_TagGroupedSiteSelector> {
  final ScrollController _controller = ScrollController();
  final GlobalKey _firstRowKey = GlobalKey();
  final GlobalKey _activeRowKey = GlobalKey();

  /// 展开的标签组（标签文案；「未检测」组用 '未检测'；null = 全收起）。
  String? _openGroup;
  int _scrollAttempts = 0;
  String _seenSignature = '';

  List<({SiteHealthTag? tag, List<SourceBean> sites})> get _groups =>
      groupSitesByHealthTag(widget.sites, widget.app.siteHealthTags);

  static String _groupLabel(SiteHealthTag? tag) => tag?.label ?? '未检测';

  @override
  void initState() {
    super.initState();
    _openGroup = _defaultOpenGroup();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeScrollToActiveSite(),
    );
  }

  @override
  void didUpdateWidget(covariant _TagGroupedSiteSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeScrollToActiveSite(),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 默认展开的组：当前站点所在组优先（按标签顺序取它的第一个标签组；
  /// 没标签的站进「未检测」组）；否则展开「健康」组；都没有时展开第一组。
  String? _defaultOpenGroup() {
    final groups = _groups;
    if (groups.isEmpty) return null;
    final activeKey = widget.app.activeSite?.key;
    if (activeKey != null) {
      for (final group in groups) {
        if (group.sites.any((s) => s.key == activeKey)) {
          return _groupLabel(group.tag);
        }
      }
    }
    for (final group in groups) {
      if (group.tag == SiteHealthTag.healthy) return _groupLabel(group.tag);
    }
    return _groupLabel(groups.first.tag);
  }

  /// 当前站点行自动滚动到可见位置：只在展开的组或当前站点真的变了时
  /// 触发，健康刷新（标签逐条出现、分组构成变化）时不乱跳。行是等高的
  /// 单行（站点名 + pills + 选择圆），按行号估算偏移；目标行已建成时
  /// 直接精确对齐。
  void _maybeScrollToActiveSite() {
    if (!mounted) return;
    final signature = 'open=$_openGroup|active=${widget.app.activeSite?.key}';
    if (signature == _seenSignature) return;
    _seenSignature = signature;
    _scrollToActiveSite();
  }

  void _scrollToActiveSite() {
    final groups = _groups;
    ({SiteHealthTag? tag, List<SourceBean> sites})? open;
    for (final g in groups) {
      if (_groupLabel(g.tag) == _openGroup) open = g;
    }
    if (open == null) return;
    final activeKey = widget.app.activeSite?.key;
    if (activeKey == null) return;
    final index = open.sites.indexWhere((s) => s.key == activeKey);
    if (index < 0) return;
    final ctx = _activeRowKey.currentContext;
    if (ctx != null) {
      _scrollAttempts = 0;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
      );
      return;
    }
    if (_scrollAttempts >= 5) {
      _scrollAttempts = 0;
      return;
    }
    _scrollAttempts++;
    final firstBox =
        _firstRowKey.currentContext?.findRenderObject() as RenderBox?;
    final rowHeight = firstBox?.size.height ?? 48.0;
    if (!_controller.hasClients) return;
    final target = (index * rowHeight).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    _controller.jumpTo(target);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveSite());
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    // 展开的组被检测刷没了（里面最后一个站刚拿到别的标签、组空了）：
    // 下一帧切到默认组，避免展开区空白。
    if (_openGroup != null &&
        !groups.any((g) => _groupLabel(g.tag) == _openGroup)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _openGroup = _defaultOpenGroup());
      });
    }
    if (groups.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('这个源下还没有站点'),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final group in groups) ...[
          _tagGroupRow(context, group),
          if (_groupLabel(group.tag) == _openGroup)
            _groupSiteList(context, group),
        ],
      ],
    );
  }

  Widget _tagGroupRow(
    BuildContext context,
    ({SiteHealthTag? tag, List<SourceBean> sites}) group,
  ) {
    final theme = Theme.of(context);
    final colors = _healthTagColors(group.tag, theme.brightness);
    final label = _groupLabel(group.tag);
    final open = _openGroup == label;
    final secondary = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        focusColor: AppleTokens.focusHighlight(theme.brightness),
        onTap: () => setState(() {
          _openGroup = open ? null : label;
        }),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: colors.bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.fg,
                ),
              ),
              const Spacer(),
              Text(
                '${group.sites.length} 个站点',
                style: theme.textTheme.labelSmall?.copyWith(color: secondary),
              ),
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 15,
                  color: secondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _groupSiteList(
    BuildContext context,
    ({SiteHealthTag? tag, List<SourceBean> sites}) group,
  ) {
    final app = widget.app;
    return Padding(
      padding: const EdgeInsets.only(left: 12, bottom: 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 460),
        child: Scrollbar(
          controller: _controller,
          thumbVisibility: true,
          child: ListView.builder(
            controller: _controller,
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            itemCount: group.sites.length,
            itemBuilder: (context, index) {
              final site = group.sites[index];
              final usable = app.isSiteUsable(site);
              final active = app.activeSite?.key == site.key;
              return _SiteSelectRow(
                key: index == 0
                    ? _firstRowKey
                    : active
                    ? _activeRowKey
                    : null,
                site: site,
                active: active,
                usable: usable,
                tags: app.siteHealthTags(site),
                healthMessage: app.latestProbeOf(site.key)?.message,
                onTap: usable
                    ? () async {
                        await app.setActiveSite(site.key);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('已切换到 ${site.displayName}')),
                        );
                        // v3.0.5：切站不再单站探站。选源时后台自动检测会
                        // 覆盖该源全部站点，标签就是检测结果。
                      }
                    : site.isJarSpider
                    ? () => ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'JAR / DEX 源需要 JVM 运行时（设置 → 播放 → JVM 运行时）',
                          ),
                        ),
                      )
                    : null,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 标签分组里的一行站点（选择器叶子）：点一下就是选中，没有下一级。
///
/// 布局按交互稿：站点名（选中时强调色加粗）+ 小标签 pills + 行尾固定
/// 16px 选择圆；圆一直都在，选中只改填充，标签 pills 不挪位。
/// 不可用站点的名字与圆都是灰的（点按只给提示，不切换）。
class _SiteSelectRow extends StatelessWidget {
  const _SiteSelectRow({
    super.key,
    required this.site,
    required this.active,
    required this.usable,
    required this.tags,
    this.healthMessage,
    this.onTap,
  });

  final SourceBean site;
  final bool active;
  final bool usable;

  /// 健康标签（只从 AppState.siteHealthTags 取，不要各写一套判断）。
  final Set<SiteHealthTag> tags;

  /// 最近一次探测的失败原因（异常 pill 的 Tooltip 用；没探过为 null）。
  final String? healthMessage;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      focusColor: AppleTokens.focusHighlight(brightness),
      onTap: onTap,
      // 行高至少 44px：上下各 12px 内边距 + 约 20px 内容。
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                site.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  color: active
                      ? theme.colorScheme.primary
                      : usable
                      ? null
                      : theme.disabledColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (tags.isNotEmpty)
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final tag in tags)
                    _TagPill(
                      tag: tag,
                      message: tag == SiteHealthTag.abnormal
                          ? healthMessage
                          : null,
                    ),
                ],
              ),
            const SizedBox(width: 10),
            _SelectionCircle(selected: active, enabled: usable),
          ],
        ),
      ),
    );
  }
}

/// 站点区块折叠时显示的一行摘要：当前使用的站点。

/// 播放区块折叠时的摘要：两个开关的状态。
class _PlaySummary extends StatelessWidget {
  const _PlaySummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    final settings = app.playerSettings;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        Text('自动连播${settings.autoPlayNext ? '开启' : '关闭'}', style: hint),
        Text('自动换线${settings.autoSwitchLine ? '开启' : '关闭'}', style: hint),
        Text('进度记忆${settings.rememberProgress ? '开启' : '关闭'}', style: hint),
        Text('无痕${settings.incognito ? '开启' : '关闭'}', style: hint),
        Text('去广告${settings.m3u8Purify ? '开启' : '关闭'}', style: hint),
        Text('点击展开', style: hint),
      ],
    );
  }
}

/// 主题模式的中文名，设置页的标题栏与折叠摘要共用。
String _themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.light => '浅色',
  ThemeMode.dark => '深色',
  ThemeMode.system => '跟随系统',
};

/// 订阅配置区块折叠时的摘要：当前档案与数量。

/// 外观区块折叠时的摘要：主题模式与主题色。
class _AppearanceSummary extends StatelessWidget {
  const _AppearanceSummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    return Row(
      children: [
        Text('主题色', style: hint),
        const SizedBox(width: 6),
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: app.accentColor,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '第 ${app.accentIndex + 1} / ${AppState.accentPalette.length} 种',
          style: hint,
        ),
        const SizedBox(width: 8),
        Text('点击展开', style: hint),
      ],
    );
  }
}

/// 数据区块折叠时的摘要：历史、收藏与搜索历史的条数。
class _DataSummary extends StatelessWidget {
  const _DataSummary({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
    );
    return Row(
      children: [
        Flexible(
          child: Text(
            '历史 ${app.history.length} · 收藏 ${app.favorites.length} · 搜索 ${app.searchHistory.length}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: hint,
          ),
        ),
        const SizedBox(width: 8),
        Text('点击展开清理', style: hint),
      ],
    );
  }
}

/// 列表行尾的紧凑图标按钮（编辑 / 删除）。
class _RowIconButton extends StatelessWidget {
  const _RowIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      color: theme.colorScheme.onSurface.withValues(alpha: 0.70),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      // 图标本身 18px，但点击热区必须 ≥44×44pt（检查单第 1 条）。
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    );
  }
}

/// 编辑订阅档案的返回值。
class _ProfileEditResult {
  const _ProfileEditResult({required this.name, required this.url});

  final String name;
  final String url;
}

/// 编辑订阅档案：名称 + 订阅地址。
///
/// 控制器由 State 持有，避免弹窗退场动画还在读它时被提前 dispose。
class _ProfileEditDialog extends StatefulWidget {
  const _ProfileEditDialog({required this.profile});

  final ConfigProfile profile;

  @override
  State<_ProfileEditDialog> createState() => _ProfileEditDialogState();
}

class _ProfileEditDialogState extends State<_ProfileEditDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.profile.name,
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.profile.url,
  );
  String? _error;

  /// 只有「已有链接」且不是多仓子仓的档案才能改地址。
  bool get _canEditUrl =>
      widget.profile.url.trim().isNotEmpty && !widget.profile.isDepotChild;

  String get _urlHint {
    if (widget.profile.url.trim().isEmpty) {
      return '本地导入的配置没有订阅地址，只能修改名称';
    }
    if (widget.profile.isDepotChild) {
      return '多仓子仓的地址由仓库列表决定，不能单独修改';
    }
    return '保存后会立即按新地址刷新订阅；失败时保留原地址与原内容';
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final url = _canEditUrl ? _url.text.trim() : widget.profile.url.trim();
    if (_canEditUrl) {
      if (url.isEmpty) {
        setState(() => _error = '订阅地址不能为空');
        return;
      }
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
        setState(() => _error = '订阅地址必须以 http:// 或 https:// 开头');
        return;
      }
    }
    Navigator.of(context).pop(
      _ProfileEditResult(
        name: name.isEmpty ? widget.profile.name : name,
        url: url,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑订阅配置'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: '名称'),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              enabled: _canEditUrl,
              decoration: InputDecoration(
                labelText: '订阅地址',
                errorText: _error,
                helperText: _urlHint,
                helperMaxLines: 2,
              ),
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              minLines: 1,
              maxLines: 3,
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
