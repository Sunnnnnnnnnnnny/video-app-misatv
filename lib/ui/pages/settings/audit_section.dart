part of '../settings_page.dart';

/// 统一的「源审计」分组（任务 14，2026-12-06）：原来分开的三块——
/// 源审计、导入诊断、源健康——合成一个分组，按顺序放：
/// ① 审计运行区（开始审计、复制报告、导出、标签筛选、进度条、结果列表）；
/// ② 导入诊断块（仅当有非 OK 项时显示）；③ 源健康块（冷却列表 +
/// 恢复 / 全部恢复）。小标题用紧凑的分组内标题区分三块，不另套大卡片。
///
/// 一键体检（站点列表头部的按钮 + _HealthCheckDialog 弹窗）已删：
/// 审计走同一条 probeSite 链（app.auditSources 并发 4 个 probeSite），
/// 结果写同一份共享健康度（最新探测表 + 熔断器），站点行上的标签直接
/// 读它；批量体检不需要第二套入口。站点列表的「删除失败源」早已按共享
/// 健康度（任务 12），不依赖已删的弹窗返回值。
///
/// 审计结果按标签筛（任务 17 的标签制）：筛选 chips 是全部 / 健康 /
/// 异常 / 冷却中；一个站符合几个标签就挂几个，多标签的站在它每个标签
/// 的筛选下都出现。结果行上的标签只从统一辅助 siteHealthTags 取；
/// 审计时源已被删、按 key 在当前配置里找不到站时，按本次探测结果
/// 回退（ok → 健康，否则异常），不挂冷却中（熔断器记录按 key + api，
/// 没站解析不出 key）。
class AuditSection extends StatefulWidget {
  const AuditSection({super.key, required this.app});

  final AppState app;

  @override
  State<AuditSection> createState() => _AuditSectionState();
}

class _AuditSectionState extends State<AuditSection> {
  /// 当前选中的标签筛选；null = 全部。
  SiteHealthTag? _filter;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final theme = Theme.of(context);
    final failedItems = app.activeReport.items
        .where((e) => e.status != 'OK')
        .toList();
    return _Section(
      title: '源审计',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        app.auditingSources
            ? '${app.auditDone}/${app.auditTotal}'
            : app.auditResults.isEmpty
            ? '${app.usableSites.length} 个可用源'
            : '${app.auditResults.where((e) => !e.ok && !e.skipped).length} 个异常',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        '批量访问每个源的主页，检查条目 / 分类 / 耗时；结果可复制或导出',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _auditRunArea(context, app, theme),
          if (failedItems.isNotEmpty) ...[
            const SizedBox(height: 16),
            _subTitle(theme, '导入诊断 · ${failedItems.length} 条'),
            const SizedBox(height: 8),
            for (final item in failedItems)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      item.status == 'SKIP'
                          ? Icons.remove_circle_outline
                          : Icons.warning_amber_rounded,
                      size: 18,
                      color: item.status == 'SKIP'
                          ? theme.disabledColor
                          : theme.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.name} · ${item.reason ?? item.status}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            item.message,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.70,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 16),
          _subTitle(
            theme,
            app.coolingSources.isEmpty
                ? '源健康'
                : '源健康 · ${app.coolingSources.length} 个冷却中',
          ),
          const SizedBox(height: 8),
          if (app.coolingSources.isEmpty)
            Text(
              '当前没有冷却中的源',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            )
          else
            Column(
              children: [
                for (final row in app.coolingSources)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.timer_off_outlined,
                      size: 20,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(row.site.displayName),
                    subtitle: Text(
                      '冷却至 ${TimeOfDay.fromDateTime(row.record.cooldownUntil).format(context)}'
                      '${row.record.lastError.isEmpty ? '' : ' · ${row.record.lastError}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: TextButton(
                      onPressed: () => app.resetSourceHealthOf(row.site),
                      child: const Text('恢复'),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => app.resetSourceHealth(),
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('全部恢复'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _subTitle(ThemeData theme, String text) => Text(
    text,
    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
  );

  /// ① 审计运行区：开始审计、复制报告、导出、标签筛选、进度条、结果列表。
  Widget _auditRunArea(BuildContext context, AppState app, ThemeData theme) {
    final filtered = app.auditResults
        .where(
          (health) => _filter == null || _tagsOf(app, health).contains(_filter),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: app.auditingSources ? null : () => app.auditSources(),
              icon: app.auditingSources
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow_rounded),
              label: Text(app.auditingSources ? '审计中…' : '开始审计'),
            ),
            OutlinedButton.icon(
              onPressed: app.auditResults.isEmpty
                  ? null
                  : () async {
                      await Clipboard.setData(
                        ClipboardData(text: app.auditReportText()),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('审计报告已复制到剪贴板')),
                      );
                    },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('复制报告'),
            ),
            OutlinedButton.icon(
              onPressed: app.auditResults.isEmpty
                  ? null
                  : () => _exportAuditReport(app),
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: const Text('导出'),
            ),
            if (app.auditResults.isNotEmpty) ...[
              for (final entry in <(String, SiteHealthTag?)>[
                ('全部', null),
                ('健康', SiteHealthTag.healthy),
                ('异常', SiteHealthTag.abnormal),
                ('冷却中', SiteHealthTag.cooling),
              ])
                FilterChip(
                  label: Text(entry.$1),
                  selected: _filter == entry.$2,
                  onSelected: (_) => setState(() => _filter = entry.$2),
                ),
            ],
          ],
        ),
        if (app.auditingSources) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: app.auditTotal == 0 ? null : app.auditDone / app.auditTotal,
          ),
        ],
        if (app.auditResults.isNotEmpty) ...[
          const SizedBox(height: 14),
          for (final health in filtered.take(80))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    // 未探测（JAR 站跳过）不是「坏了」：中性图标 + 次要文字色，
                    // 别用红叉；健康打勾、异常红叉不变。
                    health.skipped
                        ? Icons.remove_circle_outline_rounded
                        : health.ok
                        ? Icons.check_circle_outline_rounded
                        : Icons.error_outline_rounded,
                    size: 18,
                    color: health.skipped
                        ? theme.colorScheme.onSurface.withValues(alpha: 0.45)
                        : health.ok
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${health.name} · ${health.statusLabel}'
                          '${health.elapsedMs > 0 ? ' · ${health.elapsedMs}ms' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          health.message,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.68,
                            ),
                          ),
                        ),
                        _tagRow(app, health),
                        // 任务 20：needs-ext 站点的修复操作是两个能直接点的——
                        // 刷新订阅（重新拉取该源的最新配置，维护者修好了 ext
                        // 就会带回来）和删除站点。手动填 ext 对普通用户不可
                        // 行（ext 是蜘蛛的内部配置，只有源的维护者知道该填
                        // 什么），所以展示文案不能只写「去编辑里补 ext」；
                        // 编辑填 ext 保留为高级入口（站点行的编辑按钮仍在，
                        // 编辑页里还能填），但文案上不作为主推。
                        if (health.needsExt && _siteOf(app, health) != null)
                          _needsExtActions(context, app, _siteOf(app, health)!),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (filtered.length > 80)
            Text(
              '仅显示前 80 条，完整结果请导出报告',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
        ],
      ],
    );
  }

  /// 结果行的标签 chips：与设置页站点行同款 _HealthTagChip；
  /// 异常 chip 带 Tooltip 原因（health.message）。
  Widget _tagRow(AppState app, SourceHealth health) {
    final tags = _tagsOf(app, health);
    if (tags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final tag in tags)
            _HealthTagChip(
              tag: tag,
              message: tag == SiteHealthTag.abnormal ? health.message : null,
            ),
        ],
      ),
    );
  }

  /// needs-ext 站的修复操作（任务 20）：刷新订阅 + 删除站点，两个都能
  /// 直接点；编辑填 ext 只作高级入口（站点行的编辑按钮仍在），不主推。
  Widget _needsExtActions(BuildContext context, AppState app, SourceBean site) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(
        spacing: 4,
        children: [
          TextButton.icon(
            onPressed: () => _refreshSubscription(context, app),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('刷新订阅'),
          ),
          TextButton.icon(
            onPressed: () => _deleteSite(context, app, site),
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            label: const Text('删除站点'),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
          ),
        ],
      ),
    );
  }

  /// 刷新订阅：重新拉取当前源（审计只探当前源的站，站所属的订阅就是
  /// 当前激活的订阅）的最新配置，维护者修好了 ext 就会带回来。
  Future<void> _refreshSubscription(BuildContext context, AppState app) async {
    final id = app.activeProfileId;
    if (id == null) return;
    try {
      final outcome = await app.refreshProfile(id, activate: true);
      if (!context.mounted) return;
      _settingsSnack(
        context,
        '已刷新「${outcome.profile.name}」：${outcome.profile.siteCount} 个站点',
      );
    } catch (e) {
      if (context.mounted) _settingsSnack(context, '刷新失败：$e');
    }
  }

  /// 删除站点：二次确认后从当前配置里移除（订阅刷新后不会自动恢复）。
  Future<void> _deleteSite(
    BuildContext context,
    AppState app,
    SourceBean site,
  ) async {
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
    final ok = await app.removeSite(site.key);
    if (!context.mounted) return;
    _settingsSnack(
      context,
      ok ? '已删除 ${site.displayName}' : '这份配置不是 JSON 订阅，改不了站点',
    );
  }

  /// 审计结果对应的站点（当前配置里按 key 找；源已被删时返回 null）。
  SourceBean? _siteOf(AppState app, SourceHealth health) {
    final sites = app.config?.sites;
    if (sites == null) return null;
    for (final s in sites) {
      if (s.key == health.key) return s;
    }
    return null;
  }

  Set<SiteHealthTag> _tagsOf(AppState app, SourceHealth health) {
    final site = _siteOf(app, health);
    if (site == null) {
      // 审计时源已被删：按本次探测结果回退，不挂冷却中。
      return {health.ok ? SiteHealthTag.healthy : SiteHealthTag.abnormal};
    }
    return app.siteHealthTags(site);
  }

  Future<void> _exportAuditReport(AppState app) async {
    final text = app.auditReportText();
    final messenger = ScaffoldMessenger.of(context);
    if (kIsWeb) {
      await Clipboard.setData(ClipboardData(text: text));
      messenger.showSnackBar(const SnackBar(content: Text('审计报告已复制到剪贴板')));
      return;
    }
    final path = await FileDialogService.saveText(
      suggestedName: 'juju-source-audit.txt',
      text: text,
    );
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text(path == null ? '已取消导出' : '审计报告已保存：$path')),
    );
  }
}
