// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../models/dav.dart';
import '../../../state/app_state.dart';
import '../dav_browse_page.dart';
import 'settings_dialog_common.dart';

/// WebDAV 服务器列表：添加 / 编辑 / 删除 / 浏览。
class DavServerList extends StatefulWidget {
  const DavServerList({super.key, required this.app});
  final AppState app;

  @override
  State<DavServerList> createState() => _DavServerListState();
}

class _DavServerListState extends State<DavServerList> {
  Future<void> _edit([DavServer? server]) async {
    final result = await showDialog<DavServer>(
      context: context,
      builder: (ctx) => _DavEditDialog(initial: server),
    );
    if (result == null || !mounted) return;
    try {
      await widget.app.saveDavServer(result);
      if (!mounted) return;
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _delete(DavServer server) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除 WebDAV 服务器'),
        content: Text('确定删除「${server.name}」？只影响本机保存的地址与凭据。'),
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
    if (ok != true || !mounted) return;
    await widget.app.removeDavServer(server.id);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _browse(DavServer server) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => DavBrowsePage(server: server)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final servers = widget.app.davService.servers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (servers.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '只读直连：PROPFIND 列目录，播放经本地 /play 中继注入 Basic 认证。',
              style: theme.textTheme.bodySmall,
            ),
          )
        else
          for (final server in servers)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.folder_shared_outlined,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          server.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          server.username.isEmpty
                              ? server.url
                              : '${server.username}@${server.url}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SettingsRowIconButton(
                    icon: Icons.folder_open_rounded,
                    tooltip: '浏览',
                    onPressed: () => _browse(server),
                  ),
                  SettingsRowIconButton(
                    icon: Icons.edit_outlined,
                    tooltip: '编辑',
                    onPressed: () => _edit(server),
                  ),
                  SettingsRowIconButton(
                    icon: Icons.delete_outline_rounded,
                    tooltip: '删除',
                    onPressed: () => _delete(server),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: () => _edit(),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('添加 WebDAV 服务器'),
        ),
      ],
    );
  }
}

class _DavEditDialog extends StatefulWidget {
  const _DavEditDialog({this.initial});
  final DavServer? initial;

  @override
  State<_DavEditDialog> createState() => _DavEditDialogState();
}

class _DavEditDialogState extends State<_DavEditDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.initial?.url ?? '',
  );
  late final TextEditingController _user = TextEditingController(
    text: widget.initial?.username ?? '',
  );
  late final TextEditingController _pass = TextEditingController(
    text: widget.initial?.password ?? '',
  );
  bool _obscure = true;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _url.text.trim();
    if (url.isEmpty) return;
    Navigator.of(context).pop(
      DavServer(
        id: widget.initial?.id ?? '',
        name: _name.text.trim(),
        url: url,
        username: _user.text.trim(),
        password: _pass.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.initial == null ? '添加 WebDAV 服务器' : '编辑 WebDAV 服务器'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '地址要指到 WebDAV 根（如 OpenList/AList 的 https://host:5244/dav）。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: '名称（可空，默认用主机名）'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _url,
                autofocus: widget.initial == null,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '服务器地址',
                  hintText: 'https://host:5244/dav',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _user,
                decoration: const InputDecoration(labelText: '用户名（无认证可空）'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pass,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: '密码',
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              Text(
                '凭据与网盘 Cookie 一样只保存在本机并加密落盘，请勿在多设备共享的电脑上使用。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.70),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}
