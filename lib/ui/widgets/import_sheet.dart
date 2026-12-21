import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_scope.dart';
import '../../models/site_config.dart';
import '../../services/file_dialog_service.dart';
import '../../services/local_import_service.dart';
import '../../state/app_state.dart';
import 'glass.dart';
import 'name_input_dialog.dart';

Future<ImportOutcome?> showImportConfigSheet(BuildContext context) async {
  final outcome = await showModalBottomSheet<ImportOutcome>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: const _ImportSheet(),
    ),
  );
  // 所有入口（首页 / 设置）共用同一条成功提示：以前只有首页自己弹 SnackBar，
  // 从设置里导入时转圈结束什么都不提示，看起来像没导入成功。
  if (outcome == null || !context.mounted) return null;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(importOutcomeMessage(outcome))));
  return outcome;
}

/// 导入成功提示的唯一文案：导入弹窗与设置页的本地导入按钮共用。
/// 多仓只报仓名与当前子仓，普通订阅报可用站点数与降级数。
String importOutcomeMessage(ImportOutcome outcome) {
  final depot = outcome.depotChildCount > 0;
  return depot
      ? (outcome.profile.isLazy
            ? '已导入多仓「${outcome.profile.depotName}」· '
                  '${outcome.depotChildCount} 个子仓，正在后台加载「${outcome.profile.name}」'
            : '已导入多仓「${outcome.profile.depotName}」· '
                  '${outcome.depotChildCount} 个子仓，当前「${outcome.profile.name}」')
      : '已导入 ${outcome.profile.name} · ${outcome.report.ok} 个可用站点'
            '${outcome.report.degraded > 0 ? '，${outcome.report.degraded} 个降级' : ''}';
}

/// 本地文件导入的结果：要么是一次已落盘的 [ImportOutcome]（调用方负责
/// 反馈：导入弹窗 pop 出去由外层弹 SnackBar，设置页直接弹 SnackBar），
/// 要么是一条直接展示的 [message]（例如 PY 源已加入已有订阅，没有新订阅
/// 可 pop）。[failed] 为真时 message 是错误（PY 加入已有订阅失败），
/// 调用方应原地展示错误而不是关闭弹窗。
class LocalImportResult {
  const LocalImportResult({this.outcome, this.message, this.failed = false});

  final ImportOutcome? outcome;
  final String? message;
  final bool failed;
}

/// 选本地 TVBox JSON 配置（文件或目录包）并导入，返回已落盘的结果；
/// 用户取消选文件时返回 null。失败时抛异常，由调用方按各自方式展示。
///
/// 选文件发生在 [onPicked] 回调之前：导入弹窗只在真正开始干活时才切到
/// loading，设置页的按钮不显示 loading、传 null 即可。
Future<ImportOutcome?> importLocalJsonConfig(
  BuildContext context, {
  void Function()? onPicked,
}) async {
  final app = AppScope.of(context);
  final selection = await FileDialogService.pickJsonConfig();
  if (selection == null) return null;
  onPicked?.call();
  final payload = selection.directory
      ? await LocalImportService.fromPackage(selection.path)
      : await LocalImportService.fromJsonFile(selection.path);
  return app.importFromLocalText(payload.text, name: payload.name);
}

/// 选本地脚本蜘蛛文件（可多选）并导入，[script] 为 'PY' 或 'JS'
/// （上游 a8d4692 新增本地独立 JS 导入；只收用户明确选中的独立文件）。
///
/// 单个文件时建议名默认取该站点的名字；多个文件时取调用方传的
/// [nameFieldText]（导入弹窗里的「配置名称」输入框），为空则用「本地 PY/JS 源」。
/// [profiles] 是「加入已有订阅」的候选订阅：导入弹窗只给非多仓订阅
/// （多仓不能直接加站），设置页的按钮沿用旧行为传全部订阅。
Future<LocalImportResult?> importLocalPyFiles(
  BuildContext context, {
  required List<ConfigProfile> profiles,
  String script = 'PY',
  String nameFieldText = '',
  void Function()? onPicked,
}) async {
  final app = AppScope.of(context);
  final js = script == 'JS';
  final paths = await FileDialogService.pickFiles(
    types: [js ? FileDialogService.jsType : FileDialogService.pyType],
  );
  if (paths == null || paths.isEmpty) return null;
  onPicked?.call();
  final sites = await (js
      ? LocalImportService.jsSites(paths)
      : LocalImportService.pySites(paths));
  if (!context.mounted) return null;
  final target = await showPyImportTargetDialog(
    context,
    profiles: profiles,
    initialProfileId: app.activeProfile?.id,
    suggestedName: sites.length == 1
        ? sites.first['name'].toString()
        : (nameFieldText.trim().isEmpty
              ? '本地 $script 源'
              : nameFieldText.trim()),
    fileCount: sites.length,
    scriptLabel: script,
  );
  if (target == null || !context.mounted) return null;
  if (target.profileId != null) {
    final ok = await app.addSitesToProfile(target.profileId!, sites);
    if (!context.mounted) return null;
    return LocalImportResult(
      message: ok
          ? '已把 ${sites.length} 个 $script 源加入订阅「${target.name}」'
          : '目标订阅无法添加站点（可能不是 JSON 配置）',
      failed: !ok,
    );
  }
  final outcome = await app.importFromLocalText(
    jsonEncode({'sites': sites}),
    name: target.name,
  );
  if (!context.mounted) return null;
  return LocalImportResult(outcome: outcome);
}

/// 选本地包（目录，或 [zip] 为真时选 ZIP 压缩包）并导入，返回已落盘的
/// 结果；用户取消时返回 null。失败时抛异常，由调用方按各自方式展示。
Future<ImportOutcome?> importLocalPackage(
  BuildContext context, {
  bool zip = false,
  void Function()? onPicked,
}) async {
  final app = AppScope.of(context);
  final path = zip
      ? await FileDialogService.pickFile(types: [FileDialogService.zipType])
      : await FileDialogService.pickDirectory();
  if (path == null) return null;
  onPicked?.call();
  final payload = zip
      ? await LocalImportService.fromPackageArchive(path)
      : await LocalImportService.fromPackage(path);
  return app.importFromLocalText(payload.text, name: payload.name);
}

class _ImportSheet extends StatefulWidget {
  const _ImportSheet();

  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _PreviewStat extends StatelessWidget {
  const _PreviewStat({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$value',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _ImportSheetState extends State<_ImportSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final _url = TextEditingController();
  final _json = TextEditingController();
  final _name = TextEditingController();
  bool _loading = false;
  bool _previewBeforeImport = true;
  String? _error;

  @override
  void dispose() {
    _tabs.dispose();
    _url.dispose();
    _json.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit(bool fromUrl) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final app = AppScope.of(context);
    try {
      final ImportOutcome outcome;
      if (_previewBeforeImport) {
        final preview = fromUrl
            ? await app.previewImportFromUrl(_url.text, name: _name.text)
            : await app.previewImportText(_json.text, name: _name.text);
        if (!mounted) return;
        final confirmed = await _confirmPreview(preview);
        if (confirmed != true) {
          if (mounted) setState(() => _loading = false);
          return;
        }
        outcome = await app.commitImportPreview(preview);
      } else {
        outcome = fromUrl
            ? await app.importFromUrl(_url.text, name: _name.text)
            : await app.importFromJson(_json.text, name: _name.text);
      }
      if (!mounted) return;
      Navigator.of(context).pop(outcome);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<bool?> _confirmPreview(ImportPreview preview) {
    final theme = Theme.of(context);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入预览'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                preview.name,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              if (preview.isDepot) ...[
                Text(
                  '多仓 · ${preview.depotEntries.length} 个子仓',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final entry in preview.depotEntries)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            entry.name.trim().isEmpty ? entry.url : entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            entry.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '导入后仅加载第一个子仓；其余子仓切换时才拉取，不会合并全部站点。',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
                    height: 1.5,
                  ),
                ),
              ] else ...[
                Text(
                  '点播源 ${preview.siteCount} 个',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _PreviewStat(
                      label: '新增',
                      value: preview.added,
                      color: theme.colorScheme.primary,
                    ),
                    _PreviewStat(
                      label: '删除',
                      value: preview.removed,
                      color: theme.colorScheme.error,
                    ),
                    _PreviewStat(
                      label: '修改',
                      value: preview.changed,
                      color: theme.colorScheme.tertiary,
                    ),
                  ],
                ),
              ],
              if (preview.warnings.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  preview.warnings.take(3).join('\n'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                preview.isDepot
                    ? '确认后才写入本地，取消不会改动现有配置。'
                    : '变更数量以当前点播订阅为基准；确认后才写入本地，取消不会改动现有配置。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认导入'),
          ),
        ],
      ),
    );
  }

  Future<void> _importLocal({String? script}) async {
    if (_loading) return;
    final app = AppScope.of(context);
    // 选文件完成才切 loading：文件选择器弹出来之前弹窗不转圈。
    void setLoading() {
      if (mounted) {
        setState(() {
          _loading = true;
          _error = null;
        });
      }
    }

    try {
      if (script != null) {
        final result = await importLocalPyFiles(
          context,
          script: script,
          profiles: [
            for (final profile in app.profiles)
              if (!profile.isLazy) profile,
          ],
          nameFieldText: _name.text,
          onPicked: setLoading,
        );
        if (result == null || !mounted) {
          if (mounted) setState(() => _loading = false);
          return;
        }
        if (result.failed) {
          // 加入已有订阅失败：留在弹窗里原地显示错误，不关闭。
          setState(() {
            _loading = false;
            _error = result.message;
          });
          return;
        }
        if (result.message != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(result.message!)));
        }
        if (!mounted) return;
        Navigator.of(context).pop(result.outcome);
        return;
      }
      final outcome = await importLocalJsonConfig(
        context,
        onPicked: setLoading,
      );
      if (outcome == null || !mounted) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      Navigator.of(context).pop(outcome);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '本地导入失败：$e';
      });
    }
  }

  Future<void> _importPackage({bool zip = false}) async {
    if (_loading) return;
    void setLoading() {
      if (mounted) {
        setState(() {
          _loading = true;
          _error = null;
        });
      }
    }

    try {
      final outcome = await importLocalPackage(
        context,
        zip: zip,
        onPicked: setLoading,
      );
      if (outcome == null || !mounted) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      Navigator.of(context).pop(outcome);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '本地包导入失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 小分辨率窗口里整块内容比屏幕还高：限制高度并让中间区域滚动，
    // 「开始导入 / 取消」固定在底部，永远不会被裁掉。
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 720, maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('导入源', style: theme.textTheme.headlineSmall),
                      const SizedBox(height: 6),
                      Text(
                        '支持 TVBox JSON / 多仓订阅；配置仅保存在本机。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _name,
                        decoration: const InputDecoration(
                          labelText: '配置名称（可选）',
                          hintText: '例如：我的订阅',
                          prefixIcon: Icon(Icons.label_outline_rounded),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _previewBeforeImport,
                        onChanged: _loading
                            ? null
                            : (value) =>
                                  setState(() => _previewBeforeImport = value),
                        title: const Text('导入前预览变更'),
                        subtitle: const Text('先对比当前订阅新增 / 删除 / 修改的源，确认后再落盘'),
                      ),
                      const SizedBox(height: 14),
                      TabBar(
                        controller: _tabs,
                        dividerColor: Colors.transparent,
                        indicatorSize: TabBarIndicatorSize.tab,
                        indicator: BoxDecoration(
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.16,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        labelColor: theme.colorScheme.onSurface,
                        tabs: const [
                          Tab(text: '订阅地址'),
                          Tab(text: '粘贴 JSON'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 260,
                        child: TabBarView(
                          controller: _tabs,
                          children: [
                            ListView(
                              children: [
                                TextField(
                                  controller: _url,
                                  keyboardType: TextInputType.url,
                                  decoration: const InputDecoration(
                                    hintText: 'TVBox 订阅或 CMS 采集接口',
                                    prefixIcon: Icon(Icons.link_rounded),
                                  ),
                                  onSubmitted: (_) => _submit(true),
                                ),
                                const SizedBox(height: 14),
                                GlassPanel(
                                  padding: const EdgeInsets.all(14),
                                  borderRadius: 16,
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.info_outline_rounded,
                                        size: 18,
                                        color: theme.colorScheme.primary,
                                      ),
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: Text(
                                          '导入时会按订阅地址解析 ./ 与 ../ 相对资源路径；配置仅保存在本机。',
                                          style: TextStyle(
                                            fontSize: 11,
                                            height: 1.5,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            TextField(
                              controller: _json,
                              minLines: 8,
                              maxLines: 10,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                              ),
                              decoration: const InputDecoration(
                                hintText: '在此粘贴 TVBox 配置 JSON',
                                alignLabelWithHint: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!kIsWeb) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          children: [
                            TextButton.icon(
                              onPressed: _loading ? null : () => _importLocal(),
                              icon: const Icon(
                                Icons.file_open_outlined,
                                size: 17,
                              ),
                              label: Text(
                                !kIsWeb &&
                                        defaultTargetPlatform ==
                                            TargetPlatform.android
                                    ? '导入本地配置目录'
                                    : '导入本地 JSON',
                              ),
                            ),
                            TextButton.icon(
                              onPressed: _loading
                                  ? null
                                  : () => _importLocal(script: 'PY'),
                              icon: const Icon(Icons.code_rounded, size: 17),
                              label: const Text('导入本地 PY（可多选）'),
                            ),
                            TextButton.icon(
                              onPressed: _loading
                                  ? null
                                  : () => _importLocal(script: 'JS'),
                              icon: const Icon(Icons.javascript, size: 18),
                              label: const Text('导入本地 JS（可多选）'),
                            ),
                            TextButton.icon(
                              onPressed: _loading
                                  ? null
                                  : () => _importPackage(),
                              icon: const Icon(
                                Icons.folder_open_rounded,
                                size: 17,
                              ),
                              label: const Text('导入本地包'),
                            ),
                            TextButton.icon(
                              onPressed: _loading
                                  ? null
                                  : () => _importPackage(zip: true),
                              icon: const Icon(
                                Icons.archive_outlined,
                                size: 17,
                              ),
                              label: const Text('导入本地包 ZIP'),
                            ),
                          ],
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer.withValues(
                              alpha: 0.5,
                            ),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _loading
                          ? null
                          : () => _submit(_tabs.index == 0),
                      icon: _loading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.download_rounded),
                      label: Text(_loading ? '正在导入…' : '开始导入'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: _loading
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
