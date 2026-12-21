// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../state/app_scope.dart';
import '../../../core/net/proxy_config.dart';
import '../../../core/net/proxy_runtime.dart';
import 'settings_dialog_common.dart';

Future<void> editProxy(BuildContext context) async {
  if (kIsWeb) {
    settingsSnack(context, '内置代理仅支持桌面版');
    return;
  }
  final app = AppScope.of(context);
  final config = await showDialog<ProxyConfig>(
    context: context,
    builder: (_) => _ProxyDialog(initial: app.proxy),
  );
  if (config == null) return;
  await app.setProxy(config);
  if (context.mounted) {
    settingsSnack(context, '网络代理：${ProxyRuntime.instance.summary}');
  }
}

class _ProxyDialog extends StatefulWidget {
  const _ProxyDialog({required this.initial});
  final ProxyConfig initial;

  @override
  State<_ProxyDialog> createState() => _ProxyDialogState();
}

class _ProxyDialogState extends State<_ProxyDialog> {
  late bool _enabled = widget.initial.enabled;
  late bool _followSystem = widget.initial.followSystem;
  late String _type = widget.initial.type;
  late final TextEditingController _host = TextEditingController(
    text: widget.initial.host,
  );
  late final TextEditingController _port = TextEditingController(
    text: widget.initial.port > 0 ? '${widget.initial.port}' : '7890',
  );
  late final TextEditingController _user = TextEditingController(
    text: widget.initial.username,
  );
  late final TextEditingController _pass = TextEditingController(
    text: widget.initial.password,
  );
  String _error = '';
  bool _diagnosing = false;
  List<String> _diagnosis = const [];

  Future<void> _diagnose() async {
    setState(() {
      _diagnosing = true;
      _diagnosis = const [];
    });
    final lines = await ProxyRuntime.instance.diagnose();
    if (!mounted) return;
    setState(() {
      _diagnosing = false;
      _diagnosis = lines;
    });
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _save() {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? 0;
    if (_enabled &&
        !_followSystem &&
        (host.isEmpty || port <= 0 || port > 65535)) {
      setState(() => _error = '请填写有效的代理地址和端口（1-65535）');
      return;
    }
    Navigator.of(context).pop(
      ProxyConfig(
        enabled: _enabled && !_followSystem,
        followSystem: _followSystem,
        type: _type,
        host: host,
        port: port,
        username: _user.text.trim(),
        password: _pass.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('网络代理'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile.adaptive(
                value: _followSystem,
                onChanged: (v) => setState(() {
                  _followSystem = v;
                  _error = '';
                }),
                title: const Text('跟随系统代理'),
                subtitle: const Text(
                  '用 Windows「局域网设置」或 HTTPS_PROXY 环境变量里的代理（Clash / v2rayN 开系统代理即生效）；'
                  '连 api.themoviedb.org 这类域名必须走它',
                ),
                contentPadding: EdgeInsets.zero,
              ),
              SwitchListTile.adaptive(
                value: _enabled,
                onChanged: (v) => setState(() {
                  _enabled = v;
                  if (v) _followSystem = false;
                  _error = '';
                }),
                title: const Text('使用手动代理'),
                subtitle: const Text('HTTP / SOCKS5 上联；本机 127.0.0.1 始终直连'),
                contentPadding: EdgeInsets.zero,
              ),
              Padding(
                padding: const EdgeInsets.only(left: 16, top: 2),
                child: Text(
                  '两者都关闭时直连（默认）',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'http', label: Text('HTTP')),
                  ButtonSegment(value: 'socks5', label: Text('SOCKS5')),
                ],
                selected: {_type},
                onSelectionChanged: _followSystem
                    ? null
                    : (value) => setState(() => _type = value.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _host,
                enabled: !_followSystem,
                decoration: const InputDecoration(
                  labelText: '服务器地址',
                  hintText: '127.0.0.1 或代理域名',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _port,
                enabled: !_followSystem,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '端口',
                  hintText: '7890',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _user,
                enabled: !_followSystem,
                decoration: const InputDecoration(
                  labelText: '用户名（可选）',
                  hintText: '代理开启认证时填写',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _pass,
                enabled: !_followSystem,
                obscureText: true,
                decoration: const InputDecoration(labelText: '密码（可选）'),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _diagnosing ? null : _diagnose,
                  icon: _diagnosing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check_rounded, size: 18),
                  label: Text(_diagnosing ? '正在自检…' : '代理自检'),
                ),
              ),
              for (final line in _diagnosis)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    line,
                    style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                  ),
                ),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.w600,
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

class TokenDialog extends StatefulWidget {
  const TokenDialog({super.key, required this.initial});
  final String initial;

  @override
  State<TokenDialog> createState() => _TokenDialogState();
}

class _TokenDialogState extends State<TokenDialog> {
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
      title: const Text('assrt 字幕 token'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'assrt.net 免费注册后获取 token；留空只用 SubtitleCat',
        ),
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
