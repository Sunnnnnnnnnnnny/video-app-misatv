// B3 拆分：自 settings dialogs.dart 独立成库（行为零变化）。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../state/app_scope.dart';
import '../../../services/danmaku/danmaku_endpoints.dart';
import '../../../services/danmaku/danmaku_models.dart';
import '../../../services/danmaku/danmaku_settings.dart';

Future<void> editDanmakuStyle(BuildContext context) async {
  final app = AppScope.of(context);
  final result = await showDialog<DanmakuSettings>(
    context: context,
    builder: (_) => _DanmakuStyleDialog(initial: app.danmakuSettings),
  );
  if (result != null) await app.setDanmakuSettings(result);
}

int customLineCount(String text) {
  var n = 0;
  for (final line in text.split(RegExp(r'\r?\n'))) {
    final t = line.trim();
    if (t.isNotEmpty && !t.startsWith('#')) n++;
  }
  return n;
}

String danmakuEndpointsSubtitle(DanmakuSettings settings) {
  final enabled = settings.endpoints
      .where((e) => e.enabled && e.url.trim().isNotEmpty)
      .length;
  final custom = settings.endpoints
      .where((e) => !isBuiltinEndpoint(e.url))
      .length;
  return '已启用 $enabled 个'
      '${custom == 0 ? '' : ' · 自定义 $custom 个'}'
      '；匹配失败时会自动扩大搜索';
}

Future<void> editDanmakuEndpoints(BuildContext context) async {
  final app = AppScope.of(context);
  final result = await showDialog<DanmakuSettings>(
    context: context,
    builder: (_) => _DanmakuEndpointDialog(initial: app.danmakuSettings),
  );
  if (result != null) await app.setDanmakuSettings(result);
}

class _DanmakuEndpointDialog extends StatefulWidget {
  const _DanmakuEndpointDialog({required this.initial});
  final DanmakuSettings initial;

  @override
  State<_DanmakuEndpointDialog> createState() => _DanmakuEndpointDialogState();
}

class _DanmakuEndpointDialogState extends State<_DanmakuEndpointDialog> {
  late final Map<String, bool> _enabled = {
    for (final e in widget.initial.endpoints)
      normalizeEndpointBase(e.url): e.enabled,
  };
  late final TextEditingController _customCtrl = TextEditingController(
    text: customEndpointsText(widget.initial.endpoints),
  );

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('弹幕接口'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '勾选参与搜索的内置接口；匹配失败时播放器会自动再查一遍所有接口。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.76),
                ),
              ),
              const SizedBox(height: 6),
              for (final e in builtinDanmakuEndpoints)
                SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _enabled[normalizeEndpointBase(e.url)] ?? e.enabled,
                  onChanged: (v) => setState(
                    () => _enabled[normalizeEndpointBase(e.url)] = v,
                  ),
                  title: Text(e.name),
                  subtitle: Text(
                    e.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              const Divider(height: 24),
              TextField(
                controller: _customCtrl,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(
                  labelText: '自定义接口',
                  hintText: '每行：名称@https://...',
                  helperText: '只要兼容 TVBox 弹幕协议（/api/v2/search/anime 等）即可',
                  alignLabelWithHint: true,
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
        FilledButton(
          onPressed: () {
            final toggled = <DanmakuEndpoint>[
              for (final e in widget.initial.endpoints)
                isBuiltinEndpoint(e.url)
                    ? e.copyWith(
                        enabled:
                            _enabled[normalizeEndpointBase(e.url)] ?? e.enabled,
                      )
                    : e,
            ];
            Navigator.of(context).pop(
              widget.initial.copyWith(
                endpoints: mergeEndpoints(toggled, _customCtrl.text),
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _DanmakuStyleDialog extends StatefulWidget {
  const _DanmakuStyleDialog({required this.initial});
  final DanmakuSettings initial;

  @override
  State<_DanmakuStyleDialog> createState() => _DanmakuStyleDialogState();
}

class _DanmakuStyleDialogState extends State<_DanmakuStyleDialog> {
  late double _regionRatio = widget.initial.regionRatio;
  late double _fontSize = widget.initial.fontSize;
  late double _opacity = widget.initial.opacity;
  late double _speed = widget.initial.speed;
  late double _offset = widget.initial.offset;
  late final TextEditingController _blockWordCtrl = TextEditingController(
    text: widget.initial.blockWords.join('\n'),
  );

  @override
  void dispose() {
    _blockWordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget slider(
      String label,
      double value,
      double min,
      double max,
      int divisions,
      ValueChanged<double> onChanged,
      String display,
    ) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: theme.textTheme.bodySmall),
              const Spacer(),
              Text(display, style: theme.textTheme.labelSmall),
            ],
          ),
          Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: (v) => setState(() => onChanged(v)),
          ),
        ],
      );
    }

    return AlertDialog(
      title: const Text('弹幕样式'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              slider(
                '显示区域',
                _regionRatio,
                danmakuRegionMinRatio,
                danmakuRegionMaxRatio,
                18,
                (v) => _regionRatio = v,
                '${(_regionRatio * 100).round()}% 屏',
              ),
              const SizedBox(height: 4),
              slider(
                '字号',
                _fontSize,
                12,
                40,
                28,
                (v) => _fontSize = v,
                '${_fontSize.toStringAsFixed(0)}px',
              ),
              slider(
                '透明度',
                _opacity,
                0.2,
                1,
                8,
                (v) => _opacity = v,
                '${(_opacity * 100).round()}%',
              ),
              slider(
                '滚动速度',
                _speed,
                60,
                240,
                18,
                (v) => _speed = v,
                '${_speed.round()}px/s',
              ),
              slider(
                '时间偏移',
                _offset,
                -10,
                10,
                40,
                (v) => _offset = v,
                '${_offset.toStringAsFixed(1)}s',
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _blockWordCtrl,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: '弹幕屏蔽词',
                  hintText: '每行一个关键词，如：剧透、广告；/正则/ 也可',
                  alignLabelWithHint: true,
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
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            widget.initial.copyWith(
              regionRatio: _regionRatio,
              fontSize: _fontSize,
              opacity: _opacity,
              speed: _speed,
              offset: _offset,
              blockWords: normalizeDanmakuBlockWords(_blockWordCtrl.text),
            ),
          ),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
