// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../state/app_scope.dart';
import '../../../services/artwork/artwork_service.dart';
import '../../../services/artwork/tmdb_auth.dart';
import '../../../state/app_state.dart';
import 'settings_dialog_common.dart';

/// TMDB 凭据在设置行上的说明：只说当前用的是哪一种，不显示任何密钥内容。
String tmdbCredentialLabel(String apiKey, String readToken) {
  final credential = TmdbCredential.resolve(
    apiKey: apiKey,
    readToken: readToken,
  );
  if (credential.isConfigured) return ' · TMDB ${credential.label}';
  final filled = apiKey.trim().isNotEmpty || readToken.trim().isNotEmpty;
  return filled ? ' · TMDB 凭据无法识别' : ' · TMDB 未配置';
}

Future<void> openArtworkSettings(BuildContext context, AppState app) async {
  final result = await showDialog<_ArtworkConfig>(
    context: context,
    builder: (_) => _ArtworkSettingsDialog(
      initialKey: app.playerSettings.tmdbApiKey,
      initialToken: app.playerSettings.tmdbReadToken,
    ),
  );
  if (result == null) return;
  await app.setPlayerSettings(
    app.playerSettings.copyWith(
      tmdbApiKey: result.key,
      tmdbReadToken: result.token,
    ),
  );
  if (context.mounted) {
    settingsSnack(context, 'TMDB 封面凭据已保存');
  }
}

class _ArtworkConfig {
  const _ArtworkConfig(this.key, this.token);

  /// v3 API Key（走 query）与 v4 Read Access Token（走 Authorization 头）。
  final String key;
  final String token;
}

class _ArtworkSettingsDialog extends StatefulWidget {
  const _ArtworkSettingsDialog({
    required this.initialKey,
    this.initialToken = '',
  });

  final String initialKey;
  final String initialToken;

  @override
  State<_ArtworkSettingsDialog> createState() => _ArtworkSettingsDialogState();
}

class _ArtworkSettingsDialogState extends State<_ArtworkSettingsDialog> {
  /// 旧版本只有一个输入框；把粘在里面的令牌摆回令牌框，用户一眼看得懂。
  late final TmdbCredential _initial = TmdbCredential.resolve(
    apiKey: widget.initialKey,
    readToken: widget.initialToken,
  );
  late final TextEditingController _key = TextEditingController(
    text: _initial.kind == TmdbCredentialKind.apiKey ? _initial.value : '',
  );
  late final TextEditingController _token = TextEditingController(
    text: _initial.kind == TmdbCredentialKind.readToken ? _initial.value : '',
  );
  bool _probing = false;
  List<ArtworkProbeResult> _results = const [];
  String _probeError = '';

  TmdbCredential get _keyCredential => TmdbCredential.parse(_key.text);
  TmdbCredential get _tokenCredential => TmdbCredential.parse(_token.text);

  /// 实际生效的那一份：两份都填时优先读访问令牌（走请求头，不把密钥放进 URL）。
  TmdbCredential get _credential =>
      TmdbCredential.resolve(apiKey: _key.text, readToken: _token.text);

  /// 填了就必须是对应格式：密钥框里放令牌、令牌框里放密钥都要挡住。
  bool get _canSave =>
      (_key.text.trim().isEmpty ||
          _keyCredential.kind == TmdbCredentialKind.apiKey) &&
      (_token.text.trim().isEmpty ||
          _tokenCredential.kind == TmdbCredentialKind.readToken);

  @override
  void initState() {
    super.initState();
    _key.addListener(_onChanged);
    _token.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _key.removeListener(_onChanged);
    _token.removeListener(_onChanged);
    _key.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    final app = AppScope.of(context);
    setState(() {
      _probing = true;
      _probeError = '';
      _results = const [];
    });
    try {
      // 测试前先保存凭据，否则服务读到的还是旧配置。
      await app.setPlayerSettings(
        app.playerSettings.copyWith(
          tmdbApiKey: _keyCredential.kind == TmdbCredentialKind.apiKey
              ? _keyCredential.value
              : '',
          tmdbReadToken: _tokenCredential.kind == TmdbCredentialKind.readToken
              ? _tokenCredential.value
              : '',
        ),
      );
      final results = await app.artworkService.probe('流浪地球', year: '2019');
      if (mounted) setState(() => _results = results);
    } catch (e) {
      if (mounted) setState(() => _probeError = '$e');
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('TMDB 封面'),
      content: SizedBox(
        width: 660,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '横图封面固定优先使用 TMDB：先取高分辨率 backdrop，'
                '没有横图时再用剧照；未配置凭据或 TMDB 未命中时，'
                '自动回落到豆瓣 / B站 / IMDb / 360。',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
              ),
              const SizedBox(height: 16),
              Text('TMDB 凭据（填一个即可）', style: theme.textTheme.labelMedium),
              const SizedBox(height: 6),
              TextField(
                controller: _key,
                decoration: const InputDecoration(
                  labelText: 'API 密钥（v3）',
                  hintText: '32 位十六进制，请求时作为 api_key 参数',
                ),
              ),
              if (_key.text.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _keyCredential.kind == TmdbCredentialKind.apiKey
                      ? '格式正确：32 位 API 密钥，请求时作为 api_key 参数。'
                      : (_keyCredential.kind == TmdbCredentialKind.readToken
                            ? '这是读访问令牌，请填到下面的「API 读访问令牌」框。'
                            : _keyCredential.problem),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: _keyCredential.kind == TmdbCredentialKind.apiKey
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _token,
                minLines: 1,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'API 读访问令牌（v4）',
                  hintText: 'eyJ 开头的长串，请求时放在 Authorization 头',
                ),
              ),
              if (_token.text.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _tokenCredential.kind == TmdbCredentialKind.readToken
                      ? '格式正确：读访问令牌，请求时放在 Authorization 头里。'
                      : (_tokenCredential.kind == TmdbCredentialKind.apiKey
                            ? '这是 v3 API 密钥，请填到上面的「API 密钥」框。'
                            : _tokenCredential.problem),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: _tokenCredential.kind == TmdbCredentialKind.readToken
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                    height: 1.4,
                  ),
                ),
              ],
              if (_keyCredential.kind == TmdbCredentialKind.apiKey &&
                  _tokenCredential.kind == TmdbCredentialKind.readToken) ...[
                const SizedBox(height: 6),
                Text(
                  '两份都有效：实际使用 ${_credential.label}（令牌优先）。',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '两个值在 TMDB 后台都能拿到，填一个就够；都填时优先用读访问令牌'
                '（令牌走请求头，密钥不会出现在 URL 里）。整段粘贴也行，会自动去掉 Bearer 前缀。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.52),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _probing ? null : _probe,
                    icon: _probing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.photo_size_select_large_rounded),
                    label: Text(_probing ? '正在测试…' : '测试封面抓取'),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '测试片名：流浪地球（2019）',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.52,
                      ),
                    ),
                  ),
                ],
              ),
              if (_probeError.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _probeError,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              for (final result in _results) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        switch (result.source) {
                          'tmdb' => 'TMDB',
                          'imdb' => 'IMDb',
                          _ => '豆瓣',
                        },
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: result.url.isEmpty
                          ? Text(
                              '未取到横图：${result.error}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.error.withValues(
                                  alpha: 0.85,
                                ),
                              ),
                            )
                          : Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.network(
                                    result.url,
                                    width: 112,
                                    height: 63,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const SizedBox(width: 112, height: 63),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    result.url,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurface
                                          .withValues(alpha: 0.55),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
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
        FilledButton(
          // 填了却对不上格式（或填错了框）时不让保存，避免存一份用不了的凭据。
          onPressed: _canSave
              ? () => Navigator.of(context).pop(
                  _ArtworkConfig(
                    _keyCredential.kind == TmdbCredentialKind.apiKey
                        ? _keyCredential.value
                        : '',
                    _tokenCredential.kind == TmdbCredentialKind.readToken
                        ? _tokenCredential.value
                        : '',
                  ),
                )
              : null,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
