import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../services/builtin_source_updater.dart';
import '../../../services/builtin_sources.dart';
import '../../../services/source_discovery.dart';
import '../../../state/app_state.dart';

/// Fork「内置源」设置区：手动导入默认源 + 自动更新开关 + 立即检查更新 + 发现新源。
///
/// 放在设置页「订阅配置」分组前面（见 settings_page.dart）。
/// 开关持久化在 LocalStore.builtinSourceAutoUpdate（默认开）；
/// 上次检查结果来自 BuiltinSourceUpdater.instance（ChangeNotifier）。
class BuiltinSourceTiles extends StatefulWidget {
  const BuiltinSourceTiles({super.key, required this.app});

  final AppState app;

  @override
  State<BuiltinSourceTiles> createState() => _BuiltinSourceTilesState();
}

class _BuiltinSourceTilesState extends State<BuiltinSourceTiles> {
  bool _discovering = false;
  List<DiscoveredSource> _candidates = const [];

  /// 是否正在手动导入默认源（行内 loading + 进度文案）。
  bool _importingDefaults = false;
  String _importDefaultsProgress = '';

  Future<String> _fetchText(Uri url) async {
    final res = await http.get(url).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    return res.body;
  }

  Future<void> _checkNow() async {
    final updater = BuiltinSourceUpdater.instance;
    final app = widget.app;
    // 内置源 URL 集合来自随包清单（唯一事实来源），不在此硬编码。
    final entries = await BuiltinSources.load();
    final builtinUrls = {
      for (final e in BuiltinSources.importableTvbox(entries)) e.url.trim(),
    };
    await updater.checkNow(
      builtinUrls: builtinUrls,
      profiles: app.profiles
          .map(
            (p) => BuiltinProfileRef(
              id: p.id,
              name: p.name,
              url: p.url,
              lastRefreshAt: p.lastRefreshAt,
            ),
          )
          .toList(),
      refresh: app.refreshProfile,
      force: true,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(updater.lastResult)));
  }

  /// 手动导入默认源（与设置页顶部的「导入默认源」按钮同一入口）。
  ///
  /// 完成后 SnackBar 报导入 / 跳过 / 失败条数，失败的源名逐条列出
  /// （王二小等已知易失败的源绝不能静默跳过）。
  Future<void> _importDefaults() async {
    if (_importingDefaults) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _importingDefaults = true;
      _importDefaultsProgress = '正在导入默认源 0/17';
    });
    ImportDefaultSourcesResult result;
    try {
      result = await importDefaultSources(
        widget.app,
        onProgress: (current, total, name) {
          if (!mounted) return;
          setState(() {
            _importDefaultsProgress = '正在导入默认源 $current/$total';
          });
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _importingDefaults = false);
      messenger.showSnackBar(SnackBar(content: Text('导入默认源失败：$e')));
      return;
    }
    if (!mounted) return;
    setState(() => _importingDefaults = false);
    final failedText = result.failedNames.isEmpty
        ? ''
        : '\n失败：${result.failedNames.join('、')}';
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '已导入 ${result.imported} 条，跳过 ${result.skipped} 条（已存在），'
          '失败 ${result.failed} 条$failedText',
        ),
        duration: result.failedNames.isEmpty
            ? const Duration(seconds: 4)
            : const Duration(seconds: 8),
      ),
    );
  }

  Future<void> _discover() async {
    setState(() => _discovering = true);
    try {
      final found = await SourceDiscoveryService(_fetchText)
          .discoverFromZhuiju();
      if (!mounted) return;
      setState(() => _candidates = found);
      await _showCandidates(found);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('发现新源失败：$e')));
    } finally {
      if (mounted) setState(() => _discovering = false);
    }
  }

  Future<void> _showCandidates(List<DiscoveredSource> found) {
    return showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(found.isEmpty ? '没有发现新源' : '发现新源（${found.length}）'),
          content: found.isEmpty
              ? const Text('追剧清单里没有新的可用 TVBox 配置。')
              : SizedBox(
                  width: double.maxFinite,
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: found.length,
                    itemBuilder: (context, index) {
                      final item = found[index];
                      return ListTile(
                        title: Text(item.name),
                        subtitle: Text(item.url),
                        trailing: TextButton(
                          onPressed: () async {
                            // 先在同步段取好 messenger：await 之后 dialog 的
                            // context 已失效，不能再用它（use_build_context_synchronously）。
                            final messenger = ScaffoldMessenger.of(context);
                            Navigator.of(context).pop();
                            try {
                              await widget.app.importFromUrl(
                                item.url,
                                name: item.name,
                              );
                              messenger.showSnackBar(
                                SnackBar(content: Text('已导入 ${item.name}')),
                              );
                            } catch (e) {
                              messenger.showSnackBar(
                                SnackBar(content: Text('导入失败：$e')),
                              );
                            }
                          },
                          child: const Text('导入'),
                        ),
                      );
                    },
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final updater = BuiltinSourceUpdater.instance;
    return Column(
      children: [
        SwitchListTile(
          title: const Text('自动更新内置源'),
          subtitle: const Text('每 6 小时自动更新一次内置源订阅'),
          value: widget.app.store.builtinSourceAutoUpdate,
          onChanged: (value) async {
            await widget.app.store.setBuiltinSourceAutoUpdate(value);
            if (mounted) setState(() {});
          },
        ),
        ListTile(
          title: const Text('导入默认源'),
          subtitle: Text(
            _importingDefaults
                ? _importDefaultsProgress
                : '手动导入默认源；每 6 小时自动更新；可发现新源',
          ),
          trailing: _importingDefaults
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome_rounded),
          onTap: _importingDefaults ? null : _importDefaults,
        ),
        AnimatedBuilder(
          animation: updater,
          builder: (context, _) {
            return ListTile(
              title: const Text('立即检查更新'),
              subtitle: Text(updater.lastResult),
              trailing: updater.isChecking
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
              onTap: updater.isChecking ? null : _checkNow,
            );
          },
        ),
        ListTile(
          title: const Text('发现新源'),
          subtitle: Text(
            _candidates.isEmpty
                ? '从追剧清单（awesome-zhuiju-free）找新的 TVBox 配置'
                : '上次发现 ${_candidates.length} 条候选',
          ),
          trailing: _discovering
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.explore_outlined),
          onTap: _discovering ? null : _discover,
        ),
      ],
    );
  }
}
