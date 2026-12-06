part of '../settings_page.dart';

/// 站点可能有上百个：展开后限制高度，在卡片内滚动，避免整页被拉得很长。
class _SiteList extends StatefulWidget {
  const _SiteList({required this.sites, required this.app});
  final List<SourceBean> sites;
  final AppState app;

  @override
  State<_SiteList> createState() => _SiteListState();
}

class _SiteListState extends State<_SiteList> {
  final ScrollController _controller = ScrollController();

  /// 首行与当前站点行的 key：自动定位用。行高不统一（带标签的行多一行），
  /// 不能像搜索页选择器那样用首行行高算偏移；做法是：目标行已建成时用
  /// Scrollable.ensureVisible 直接对齐；还没建成（长列表，目标行在可视
  /// 区外）时按首行实测行高估算位置先跳过去，下一帧建成后再精确对齐。
  final GlobalKey _firstRowKey = GlobalKey();
  final GlobalKey _activeRowKey = GlobalKey();

  /// 上次已定位过的站点集合签名 + 当前站点 key；didUpdateWidget 在父级
  /// 每次重建时都会触发（AppScope 通知，如健康度更新），只在站点集合或
  /// 当前站点真的变了时才重新定位，避免健康刷新时列表乱跳。
  String _seenSiteKeys = '';
  String? _seenActiveKey;

  /// 估算跳转后的重试次数（上限 5 次，避免死循环）。
  int _scrollAttempts = 0;

  final Set<String> _picked = {};
  bool _selecting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeScrollToActiveSite(),
    );
  }

  @override
  void didUpdateWidget(covariant _SiteList oldWidget) {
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

  /// 切源后站点分组自动展示该源的站点，当前站点行底色高亮并自动滚动到
  /// 可见位置（任务 15，由任务 5 的手风琴自动定位改过来：手风琴没了，
  /// 定位落到这里）。只在站点集合或当前站点变化时触发。
  void _maybeScrollToActiveSite() {
    if (!mounted) return;
    final siteKeys = widget.sites.map((s) => s.key).join(',');
    final activeKey = widget.app.activeSite?.key;
    if (siteKeys == _seenSiteKeys && activeKey == _seenActiveKey) return;
    _seenSiteKeys = siteKeys;
    _seenActiveKey = activeKey;
    _scrollToActiveSite();
  }

  void _scrollToActiveSite() {
    final activeKey = widget.app.activeSite?.key;
    if (activeKey == null) return;
    final index = widget.sites.indexWhere((s) => s.key == activeKey);
    if (index <= 0) return; // 已在顶部，不用滚。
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
    final rowHeight = firstBox?.size.height ?? 60.0;
    if (!_controller.hasClients) return;
    final target = (index * rowHeight).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    _controller.jumpTo(target);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActiveSite());
  }

  /// 异常站个数（共享健康度：最新探测结果 + 熔断器记录；曾用体检弹窗
  /// 回填的私有 _health 表已删——probeSite 本来就写共享健康度，
  /// 弹窗结果与它同一份，不再另存；体检弹窗本身在任务 14 里删掉）。
  int get _failedCount => widget.sites
      .where(
        (s) => widget.app.siteHealthTags(s).contains(SiteHealthTag.abnormal),
      )
      .length;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final theme = Theme.of(context);
    _picked.removeWhere((key) => !widget.sites.any((s) => s.key == key));
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 460),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        // 任务 12：列表块统一左对齐——外层 Column 默认是居中对齐，头部
        // （提示文字 + 删除失败源 / 多选）比内容窄时会被居中，和左对齐的
        // 行不在一条线上；改成 start 后头部与行的左边缘一致。
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '站点状态为最近一次审计 / 诊断的结果',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                  ),
                ),
                Wrap(
                  spacing: 2,
                  children: [
                    if (_failedCount > 0)
                      TextButton.icon(
                        onPressed: () => _deleteFailed(context),
                        icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                        label: Text('删除失败源（$_failedCount）'),
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.error,
                        ),
                      ),
                    TextButton.icon(
                      onPressed: () => setState(() {
                        _selecting = !_selecting;
                        if (!_selecting) _picked.clear();
                      }),
                      icon: Icon(
                        _selecting
                            ? Icons.done_rounded
                            : Icons.checklist_rounded,
                        size: 16,
                      ),
                      label: Text(_selecting ? '完成' : '多选'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Flexible(
            child: Scrollbar(
              controller: _controller,
              thumbVisibility: true,
              child: ListView.builder(
                controller: _controller,
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: widget.sites.length,
                itemBuilder: (context, index) {
                  final site = widget.sites[index];
                  final usable = app.isSiteUsable(site);
                  final active = app.activeSite?.key == site.key;
                  return _SiteRow(
                    key: index == 0
                        ? _firstRowKey
                        : active
                        ? _activeRowKey
                        : null,
                    site: site,
                    active: active,
                    usable: usable,
                    // 标签只从统一辅助 siteHealthTags 取（最新探测结果 +
                    // 熔断器记录），不要各写一套判断；异常原因给 Tooltip 用。
                    tags: app.siteHealthTags(site),
                    healthMessage: app.latestProbeOf(site.key)?.message,
                    // 任务 20：needs-ext 站的修复操作（刷新订阅 + 删除站点）
                    // 也做到站点行里（同审计结果行的那两个按钮）；编辑填 ext
                    // 只作高级入口（行上的编辑按钮仍在），不主推。
                    needsExt: app.latestProbeOf(site.key)?.needsExt ?? false,
                    onRefreshProfile: () => _refreshActiveProfile(context),
                    selecting: _selecting,
                    selected: _picked.contains(site.key),
                    onSelect: () => setState(() {
                      if (!_picked.add(site.key)) _picked.remove(site.key);
                    }),
                    onTap: _selecting
                        ? () => setState(() {
                            if (!_picked.add(site.key)) {
                              _picked.remove(site.key);
                            }
                          })
                        : usable
                        ? () async {
                            await app.setActiveSite(site.key);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已切换到 ${site.displayName}'),
                              ),
                            );
                            // 用户主动切站：对新选中的站做一次单站审计（异步，
                            // 不阻塞切换；不放进 setActiveSite——自动跳转、
                            // 首次加载、恢复选中这些程序切换不要重复触发）。
                            // 探出来不健康时按片库规则跳到下一个健康站，并
                            // 明确提示，不要悄悄跳。
                            final (:health, :jumpedTo) = await app
                                .probeSiteAfterUserSwitch(site);
                            if (!context.mounted) return;
                            if (jumpedTo != null) {
                              // 探站结果不要排在第一条 snackbar 后面等它的
                              // 4 秒定时器：第一条只是「已切换」的即时反馈，
                              // 探站一完就让它退场、直接显示结果。hide 只走
                              // 退场动画（约 250ms），结果立即出现；探站很
                              // 慢、第一条早已超时消失时它是空操作。
                              final messenger = ScaffoldMessenger.of(context);
                              messenger.hideCurrentSnackBar();
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '「${site.displayName}」${health.message}，已切换到「${jumpedTo.displayName}」',
                                  ),
                                ),
                              );
                            }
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
                    onDiagnose: () => _diagnoseSite(context, site),
                    onToggleSearch: () => _toggleSearch(context, site),
                    onEdit: () => _editSite(context, site),
                    onDelete: () => _deleteSite(context, site),
                  );
                },
              ),
            ),
          ),
          if (_selecting) ...[
            const Divider(height: 12),
            Row(
              children: [
                Text(
                  '已选 ${_picked.length} / ${widget.sites.length}',
                  style: theme.textTheme.labelSmall,
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() {
                    if (_picked.length == widget.sites.length) {
                      _picked.clear();
                    } else {
                      _picked.addAll(widget.sites.map((s) => s.key));
                    }
                  }),
                  child: Text(
                    _picked.length == widget.sites.length ? '取消全选' : '全选',
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _picked.isEmpty
                      ? null
                      : () => _movePicked(context),
                  icon: const Icon(Icons.drive_file_move_outlined, size: 17),
                  label: const Text('移动到订阅'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _picked.isEmpty
                      ? null
                      : () => _deletePicked(context),
                  icon: const Icon(Icons.delete_outline_rounded, size: 17),
                  label: Text('删除所选（${_picked.length}）'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _deletePicked(BuildContext context) async {
    if (_picked.isEmpty) return;
    final ok = await _confirmDelete(context, '删除选中的 ${_picked.length} 个站点？');
    if (ok != true) return;
    final removed = await widget.app.removeSites(_picked);
    if (!context.mounted) return;
    setState(() {
      _picked.clear();
      _selecting = false;
    });
    _settingsSnack(context, '已删除 $removed 个站点；订阅刷新后不会自动恢复');
  }

  Future<void> _movePicked(BuildContext context) async {
    if (_picked.isEmpty) return;
    final targets = [
      for (final profile in widget.app.profiles)
        if (profile.id != widget.app.activeProfileId && !profile.isLazy)
          profile,
    ];
    if (targets.isEmpty) {
      _settingsSnack(context, '没有其他可移动的点播订阅，请先导入或创建订阅');
      return;
    }
    final targetId = await showMoveSitesTargetDialog(
      context,
      profiles: targets,
      count: _picked.length,
    );
    if (targetId == null || !context.mounted) return;
    ConfigProfile? target;
    for (final profile in targets) {
      if (profile.id == targetId) {
        target = profile;
        break;
      }
    }
    if (target == null) return;
    final moved = await widget.app.moveSitesToProfile(_picked, targetId);
    if (!context.mounted) return;
    setState(() {
      _picked.clear();
      _selecting = false;
    });
    _settingsSnack(
      context,
      moved > 0 ? '已移动 $moved 个站点到「${target.name}」' : '移动失败：目标订阅可能不是 JSON 配置',
    );
  }

  Future<void> _deleteFailed(BuildContext context) async {
    final failed = widget.sites
        .where(
          (s) => widget.app.siteHealthTags(s).contains(SiteHealthTag.abnormal),
        )
        .map((s) => s.key)
        .toSet();
    if (failed.isEmpty) return;
    final ok = await _confirmDelete(context, '删除 ${failed.length} 个体检失败的站点？');
    if (ok != true) return;
    final removed = await widget.app.removeSites(failed);
    if (!context.mounted) return;
    setState(() {
      _picked.removeAll(failed);
    });
    _settingsSnack(context, '已删除 $removed 个失败源');
  }

  Future<bool?> _confirmDelete(BuildContext context, String message) =>
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认删除站点'),
          content: Text('$message\n\n只从当前配置里移除，并记录为「已删除」；订阅刷新时不会自动恢复。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('删除'),
            ),
          ],
        ),
      );

  /// 站点分组展示的是当前源的站点：刷新订阅就是刷新当前激活的订阅
  /// （重新拉取最新配置，维护者修好了 needs-ext 站的 ext 就会带回来）。
  /// 做法与源分组行上的 _refreshProfile 一致（任务 15 已核查生效）。
  Future<void> _refreshActiveProfile(BuildContext context) async {
    final id = widget.app.activeProfileId;
    if (id == null) return;
    try {
      final outcome = await widget.app.refreshProfile(id, activate: true);
      if (!context.mounted) return;
      _settingsSnack(
        context,
        '已刷新「${outcome.profile.name}」：${outcome.profile.siteCount} 个站点',
      );
    } catch (e) {
      if (context.mounted) _settingsSnack(context, '刷新失败：$e');
    }
  }

  /// 站点行上的「诊断」：直接跑一次 probeSite（唯一的探测入口），结果写
  /// 共享健康度，行上的标签随之更新；批量体检由统一的源审计分组覆盖，
  /// 不再弹体检弹窗（任务 14 已删 _HealthCheckDialog 与一键体检按钮）。
  Future<void> _diagnoseSite(BuildContext context, SourceBean site) async {
    final health = await widget.app.probeSite(site);
    if (!context.mounted) return;
    _settingsSnack(
      context,
      '${site.displayName}：${health.statusLabel} · ${health.message}',
    );
  }

  /// 站点行上的「参与搜索」开关：只改这一个字段，改动即时生效。
  Future<void> _toggleSearch(BuildContext context, SourceBean site) async {
    final next = site.searchable != 1;
    final ok = await widget.app.setSiteSearchable(site.key, next);
    if (!context.mounted) return;
    if (!ok) {
      _settingsSnack(context, '这份配置不是 JSON 订阅，改不了站点');
      return;
    }
    _settingsSnack(
      context,
      next ? '「${site.displayName}」已参与搜索' : '「${site.displayName}」已退出搜索',
    );
  }

  Future<void> _editSite(BuildContext context, SourceBean site) async {
    final edited = await showDialog<SourceBean>(
      context: context,
      builder: (_) => _SiteEditDialog(site: site),
    );
    if (edited == null) return;
    final ok = await widget.app.updateSite(site.key, edited);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? '已保存 ${edited.displayName}' : '这份配置不是 JSON 订阅，改不了站点',
        ),
      ),
    );
  }

  Future<void> _deleteSite(BuildContext context, SourceBean site) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除站点「${site.displayName}」？'),
        content: const Text('只从当前配置里移除这个站点，不影响其他内容。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final ok = await widget.app.removeSite(site.key);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? '已删除 ${site.displayName}' : '这份配置不是 JSON 订阅，改不了站点'),
      ),
    );
  }
}

/// 编辑单个站点：名称 / 地址 / 类型等字段，`key` 保持只读。
///
/// 「参与搜索」不在这里改：站点列表行上直接开关，避免为了改一个布尔值
/// 打开整张表再保存。
class _SiteEditDialog extends StatefulWidget {
  const _SiteEditDialog({required this.site});
  final SourceBean site;

  @override
  State<_SiteEditDialog> createState() => _SiteEditDialogState();
}

class _SiteEditDialogState extends State<_SiteEditDialog> {
  static const _siteExtTemplate = '{\n  "siteUrl": "https://example.com"\n}';
  static const _hikerExtTemplate =
      '{\n'
      '  "url": "https://example.com",\n'
      '  "list": ".video-list li",\n'
      '  "name": ".title",\n'
      '  "pic": "img@src",\n'
      '  "urlKey": "a@href"\n'
      '}';

  late final TextEditingController _name = TextEditingController(
    text: widget.site.name,
  );
  late final TextEditingController _api = TextEditingController(
    text: widget.site.api,
  );
  late final TextEditingController _type = TextEditingController(
    text: '${widget.site.type}',
  );
  late final TextEditingController _jar = TextEditingController(
    text: widget.site.jar,
  );
  late final TextEditingController _timeout = TextEditingController(
    text: '${widget.site.timeout}',
  );
  late final TextEditingController _ext = TextEditingController(
    text: widget.site.ext,
  );
  late final TextEditingController _playUrl = TextEditingController(
    text: widget.site.playUrl,
  );
  late final TextEditingController _click = TextEditingController(
    text: widget.site.click,
  );
  late final TextEditingController _style = TextEditingController(
    text: widget.site.style,
  );
  String? _error;
  String? _extError;
  String _extHint = '';

  @override
  void initState() {
    super.initState();
    _validateExt();
  }

  @override
  void dispose() {
    _name.dispose();
    _api.dispose();
    _type.dispose();
    _jar.dispose();
    _timeout.dispose();
    _ext.dispose();
    _playUrl.dispose();
    _click.dispose();
    _style.dispose();
    super.dispose();
  }

  /// ext 以 JSON 形态使用时做实时校验；蜘蛛也可能收原始字符串（如加密 blob），
  /// 所以只有看起来像 JSON 的内容才强制合法。
  void _validateExt() {
    final text = _ext.text.trim();
    if (text.isEmpty) {
      _extError = null;
      _extHint = '';
      return;
    }
    if (!text.startsWith('{') && !text.startsWith('[')) {
      _extError = null;
      _extHint = '非 JSON 内容会原样传给蜘蛛';
      return;
    }
    try {
      jsonDecode(text);
      _extError = null;
      _extHint = 'JSON 合法';
    } catch (e) {
      _extError = 'ext 不是合法 JSON：$e';
      _extHint = '';
    }
  }

  void _applyExtTemplate(String value) {
    _ext.text = value == 'hiker' ? _hikerExtTemplate : _siteExtTemplate;
    _validateExt();
    setState(() {});
  }

  void _save() {
    final api = _api.text.trim();
    if (api.isEmpty) {
      setState(() => _error = '地址不能为空');
      return;
    }
    _validateExt();
    if (_extError != null) {
      setState(() {});
      return;
    }
    final source = widget.site;
    Navigator.of(context).pop(
      SourceBean(
        key: source.key,
        name: _name.text.trim(),
        type: int.tryParse(_type.text.trim()) ?? source.type,
        api: api,
        searchable: source.searchable,
        quickSearch: source.quickSearch,
        changeable: source.changeable,
        filterable: source.filterable,
        playUrl: _playUrl.text.trim(),
        ext: _ext.text.trim(),
        jar: _jar.text.trim(),
        playerType: source.playerType,
        categories: source.categories,
        timeout: (int.tryParse(_timeout.text.trim()) ?? source.timeout).clamp(
          5,
          60,
        ),
        click: _click.text.trim(),
        style: _style.text.trim(),
        homePage: source.homePage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('编辑站点'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'key：${widget.site.key}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: '名称'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _api,
                decoration: const InputDecoration(
                  labelText: '地址',
                  hintText: 'CMS 接口地址，或 csp_ 蜘蛛类名',
                ),
                minLines: 1,
                maxLines: 3,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _type,
                      decoration: const InputDecoration(
                        labelText: '类型',
                        hintText: '0 XML / 1 JSON / 3 蜘蛛 / -1 推送',
                      ),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 92,
                    child: TextField(
                      controller: _timeout,
                      decoration: const InputDecoration(labelText: '超时(秒)'),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '参与搜索：在站点列表点搜索图标切换，改完立即生效',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _jar,
                decoration: const InputDecoration(
                  labelText: 'JAR 地址（可选）',
                  hintText: '留空则用订阅顶层的 spider',
                ),
                minLines: 1,
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _playUrl,
                decoration: const InputDecoration(
                  labelText: 'playUrl（可选）',
                  hintText: '站内解析地址，含 {playUrl} 时会替换剧集地址；一般留空',
                ),
                minLines: 1,
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _click,
                      decoration: const InputDecoration(
                        labelText: 'click（可选）',
                        hintText: 'host;selector',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _style,
                      decoration: const InputDecoration(
                        labelText: 'style（可选）',
                        hintText: '源展示风格',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text('ext（蜘蛛参数）', style: theme.textTheme.bodySmall),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '插入 ext 模板',
                    onSelected: _applyExtTemplate,
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'site',
                        child: Text('通用站点 {siteUrl}'),
                      ),
                      PopupMenuItem(
                        value: 'hiker',
                        child: Text('海阔规则 {list/name/pic}'),
                      ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.article_outlined, size: 16),
                          const SizedBox(width: 4),
                          Text('插入模板', style: theme.textTheme.labelSmall),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              TextField(
                controller: _ext,
                decoration: const InputDecoration(
                  hintText: '多数 csp_ / JS 蜘蛛需要 {"siteUrl": "https://资源站根地址"}',
                ),
                minLines: 3,
                maxLines: 8,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                onChanged: (_) => setState(_validateExt),
              ),
              if (_extError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _extError!,
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontSize: 11,
                    ),
                  ),
                )
              else if (_extHint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _extHint,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.45,
                      ),
                    ),
                  ),
                ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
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
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      color: color ?? theme.colorScheme.onSurface.withValues(alpha: 0.70),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      // 图标本身 18px，但点击热区必须 ≥44×44pt（检查单第 1 条）。
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    );
  }
}

String _dateLabel(DateTime time) {
  final local = time.toLocal();
  final now = DateTime.now();
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (sameDay) {
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
  return '${local.month}-${local.day} ${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// 重命名订阅档案。控制器由 State 持有，避免弹窗退场动画还在读它时被提前 dispose。
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});
  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名订阅配置'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: '名称'),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _SiteRow extends StatelessWidget {
  const _SiteRow({
    super.key,
    required this.site,
    required this.active,
    required this.usable,
    required this.onEdit,
    required this.onDelete,
    required this.onDiagnose,
    required this.onToggleSearch,
    this.onTap,
    this.tags = const {},
    this.healthMessage,
    this.needsExt = false,
    this.onRefreshProfile,
    this.selecting = false,
    this.selected = false,
    this.onSelect,
  });
  final SourceBean site;
  final bool active;
  final bool usable;

  /// 健康标签（只从 AppState.siteHealthTags 取，不要各写一套判断）。
  final Set<SiteHealthTag> tags;

  /// 最近一次探测的失败原因（异常 chip 的 Tooltip 用；没探过为 null）。
  final String? healthMessage;

  /// 最近一次探测是 needs-ext（任务 20）：行上直接给刷新订阅 +
  /// 删除站点两个操作；编辑填 ext 只作高级入口（行上的编辑按钮仍在）。
  final bool needsExt;
  final VoidCallback? onRefreshProfile;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onDiagnose;
  final VoidCallback onToggleSearch;
  final VoidCallback? onTap;
  final bool selecting;
  final bool selected;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      // 键盘焦点可见（Windows Tab 导航）；行高至少 44px：
      // 站点名约 17px + 上下 14px 内边距 = 45px。
      focusColor: AppleTokens.focusHighlight(brightness),
      onTap: onTap,
      // 任务 12：选中态用行底色区分（强调色 8% 透明度，圆角 12 与
      // InkWell 一致），不再用行尾对勾图标；底色包在 InkWell 里面，
      // 水波纹仍按圆角裁剪。
      child: Container(
        decoration: active
            ? BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            children: [
              if (selecting) ...[
                Checkbox(value: selected, onChanged: (_) => onSelect?.call()),
                const SizedBox(width: 2),
              ],
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(
                    alpha: usable ? 0.12 : 0.05,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  site.displayName.characters.first,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: usable
                        ? theme.colorScheme.primary
                        : theme.disabledColor,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            site.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _KindBadge(text: site.kindLabel, ok: usable),
                      ],
                    ),
                    if (!usable)
                      Text(
                        site.unsupportedReason,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      )
                    else
                      Text(
                        site.searchable == 1 ? site.key : '不参与搜索 · ${site.key}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: site.searchable == 1 ? 0.4 : 0.62,
                          ),
                        ),
                      ),
                    // 任务 17：状态用标签展示（取代原来单个健康点），和审计结果
                    // 里的标签样式一致；没探过、没冷却的站不挂标签。
                    // displayName 说明：它在 name 为空时回退到 key，永远不为空；
                    // 截图里“只有徽章 + key”是因为该站 name 本来就是空的，行
                    // 结构没挤掉名字，这里不另做处理。
                    if (tags.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final tag in tags)
                              _HealthTagChip(
                                tag: tag,
                                message: tag == SiteHealthTag.abnormal
                                    ? healthMessage
                                    : null,
                              ),
                          ],
                        ),
                      ),
                    // 任务 20：needs-ext 站的修复操作——刷新订阅（重新拉取
                    // 该源的最新配置，维护者修好了 ext 就会带回来）和删除
                    // 站点，两个都能直接点；编辑填 ext 只作高级入口（行上
                    // 的编辑按钮仍在），文案上不主推手填。
                    if (needsExt)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Wrap(
                          spacing: 4,
                          children: [
                            TextButton.icon(
                              onPressed: onRefreshProfile,
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text('刷新订阅'),
                            ),
                            TextButton.icon(
                              onPressed: onDelete,
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 16,
                              ),
                              label: const Text('删除站点'),
                              style: TextButton.styleFrom(
                                foregroundColor: theme.colorScheme.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (!selecting) ...[
                // 任务 12：名字旁的箭头删掉（整行本来就可点，箭头是多余装饰）；
                // 选中态改用行底色（见上方 Container），对勾图标删掉；
                // 不可用站的 block 图标保留（那是状态，不是箭头）。
                if (!usable)
                  Icon(
                    Icons.block_rounded,
                    color: theme.disabledColor,
                    size: 18,
                  ),
                const SizedBox(width: 4),
                _RowIconButton(
                  icon: site.searchable == 1
                      ? Icons.search_rounded
                      : Icons.search_off_rounded,
                  tooltip: site.searchable == 1
                      ? '参与搜索：已开启（点击关闭）'
                      : '参与搜索：已关闭（点击开启）',
                  color: site.searchable == 1
                      ? theme.colorScheme.primary
                      : theme.disabledColor,
                  onPressed: onToggleSearch,
                ),
                _RowIconButton(
                  icon: Icons.monitor_heart_outlined,
                  tooltip: '诊断',
                  onPressed: onDiagnose,
                ),
                _RowIconButton(
                  icon: Icons.edit_outlined,
                  tooltip: '编辑',
                  onPressed: onEdit,
                ),
                _RowIconButton(
                  icon: Icons.delete_outline_rounded,
                  tooltip: '删除',
                  onPressed: onDelete,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 站点行 / 审计结果里的小标签 chips（任务 17 多标签制）：一个站符合几个
/// 挂几个，和审计结果里的样式一致；异常 chip 长按/悬停显示失败原因。
class _HealthTagChip extends StatelessWidget {
  const _HealthTagChip({required this.tag, this.message});
  final SiteHealthTag tag;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (tag) {
      SiteHealthTag.healthy => const Color(0xFF4CAF50),
      SiteHealthTag.abnormal => theme.colorScheme.error,
      // 冷却中用琥珀色：浅色下用深琥珀保证对比度，深色下用亮琥珀。
      SiteHealthTag.cooling =>
        theme.brightness == Brightness.dark
            ? const Color(0xFFFFB340)
            : const Color(0xFFA85400),
    };
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
    if (message == null || message!.isEmpty) return chip;
    return Tooltip(message: message!, child: chip);
  }
}

class _KindBadge extends StatelessWidget {
  const _KindBadge({required this.text, required this.ok});
  final String text;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: ok
            ? theme.colorScheme.primary.withValues(alpha: 0.12)
            : theme.colorScheme.error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.w700,
          color: ok ? theme.colorScheme.primary : theme.colorScheme.error,
        ),
      ),
    );
  }
}
