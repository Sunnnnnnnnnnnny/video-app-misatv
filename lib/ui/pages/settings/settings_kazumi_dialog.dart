// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'package:material_ui/material_ui.dart';

import '../../../services/kazumi/kazumi_rule.dart';

class KazumiRuleRow extends StatelessWidget {
  const KazumiRuleRow({super.key, required this.rule, required this.onDelete});

  final KazumiRule rule;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final search = rule.searchMode == 'api' ? 'API 搜索' : 'XPath 搜索';
    final chapter = rule.chapterMode == 'api' ? 'API 选集' : 'XPath 选集';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: const Icon(Icons.auto_awesome_rounded, size: 18),
      title: Text(rule.name),
      subtitle: Text(
        'v${rule.version.isEmpty ? '?' : rule.version} · $search / $chapter',
      ),
      trailing: IconButton(
        tooltip: '删除规则',
        icon: const Icon(Icons.delete_outline_rounded, size: 19),
        onPressed: onDelete,
      ),
    );
  }
}

class KazumiRulePickerDialog extends StatefulWidget {
  const KazumiRulePickerDialog({
    super.key,
    required this.rules,
    required this.installed,
  });

  final List<Map<String, dynamic>> rules;
  final Set<String> installed;

  @override
  State<KazumiRulePickerDialog> createState() => _KazumiRulePickerDialogState();
}

class _KazumiRulePickerDialogState extends State<KazumiRulePickerDialog> {
  final Set<String> _selected = {};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = [
      for (final item in widget.rules)
        if (item['name']?.toString().trim().isNotEmpty == true) item,
    ]..sort((a, b) => a['name'].toString().compareTo(b['name'].toString()));
    return AlertDialog(
      title: const Text('导入 Kazumi 规则'),
      content: SizedBox(
        width: 520,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '选择要导入的动漫源规则（共 ${items.length} 条，已安装的会覆盖更新）：',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final item in items)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _selected.contains(item['name'].toString()),
                        title: Text(item['name'].toString()),
                        subtitle: Text(
                          'v${item['version'] ?? '?'}'
                          '${widget.installed.contains(item['name']) ? ' · 已安装' : ''}',
                        ),
                        onChanged: (checked) {
                          setState(() {
                            final name = item['name'].toString();
                            if (checked == true) {
                              _selected.add(name);
                            } else {
                              _selected.remove(name);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            setState(() {
              if (_selected.length == items.length) {
                _selected.clear();
              } else {
                _selected
                  ..clear()
                  ..addAll(items.map((item) => item['name'].toString()));
              }
            });
          },
          child: Text(_selected.length == items.length ? '全不选' : '全选'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop({..._selected}),
          child: Text('导入${_selected.isEmpty ? '' : '（${_selected.length}）'}'),
        ),
      ],
    );
  }
}
