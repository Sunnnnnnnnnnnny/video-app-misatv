part of '../player_page.dart';

/// 播放小工具（选择性合并自上游 1f69c60 B1 组）：按剧倍速、桌面截图、
/// 视频书签。与 PlayerPage 同库，复用其私有状态。成员作用域已剥离，
/// 面板走流光惯用的 showModalBottomSheet + ListTile。
extension _AssistantPart on _PlayerPageState {
  // ---- 按剧倍速：作品键与优先倍率（记忆值 ?? 全局默认） ----

  String _workKeyOf(VodDetail detail) => playbackWorkKey(
    subscriptionKey: _sessionProfileId,
    sourceKey: detail.sourceKey,
    vodId: detail.id,
  );

  double _preferredRateForDetail(VodDetail detail) {
    final remembered = PerSeriesSpeedStore(_app.store)
        .speedFor(_workKeyOf(detail));
    return remembered ?? _app.playerSettings.speed;
  }

  double _initialSeriesRate() => _preferredRateForDetail(_detail);

  // ---- 桌面截图（fvp snapshot 取帧 → PNG 落盘；安卓不支持，上游边界） ----

  bool get _frameCaptureAvailable =>
      _isDesktop && _mdkEnabled && !_live && !_ephemeral;

  Future<void> _captureCurrentFrame() async {
    if (!_frameCaptureAvailable || _capturingFrame) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      _toast('播放器还没准备好，暂时无法截图');
      return;
    }
    final openSeq = _openSeq;
    final title = _detail.name;
    var width = controller.value.size.width.round();
    var height = controller.value.size.height.round();
    if (width <= 0 || height <= 0) {
      // fvp 偶尔不给 VideoPlayerValue 尺寸，退回 libmdk 的 MediaInfo。
      final stats = _readMediaStats();
      width = stats?.width ?? 0;
      height = stats?.height ?? 0;
    }
    if (width <= 0 || height <= 0) {
      _toast('无法确定当前视频帧尺寸，未写出截图');
      return;
    }
    // 限制最长边 1920，保留宽高比与横竖方向，避免 4K 原始帧占用过大。
    const maxEdge = 1920;
    final scale = width > maxEdge || height > maxEdge
        ? maxEdge / (width > height ? width : height)
        : 1.0;
    final targetW = (width * scale).round().clamp(1, maxEdge);
    final targetH = (height * scale).round().clamp(1, maxEdge);
    _capturingFrame = true;
    try {
      final result = await captureFrameToPng(
        title: title,
        snapshot: () async {
          final bytes = await controller.snapshot(
            width: targetW,
            height: targetH,
          );
          if (bytes == null) return null;
          return RawVideoFrame(rgba: bytes, width: targetW, height: targetH);
        },
      );
      if (!mounted) return;
      if (openSeq != _openSeq || !identical(controller, _controller)) {
        _toast('已切换播放，本次截图已取消');
        return;
      }
      if (!result.ok) {
        _toast(result.message.isEmpty ? '截图失败' : result.message);
        return;
      }
      final path = result.path ?? '';
      AppLog.i(
        'player',
        '视频帧截图已保存 ${result.width}x${result.height} ${result.bytes}B '
            '${p.basename(path)}',
      );
      _toast('已保存截图：${p.basename(path)}（${result.width}×${result.height}）');
    } finally {
      _capturingFrame = false;
    }
  }

  // ---- 视频书签 ----

  Future<String?> _promptBookmarkText({
    required String title,
    required String initial,
    required Key fieldKey,
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: fieldKey,
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: '书签名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('bookmark-name-confirm'),
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    // 等弹窗退场动画结束再释放输入控制器。
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    final text = (result ?? '').trim();
    return text;
  }

  Future<void> _showBookmarks() async {
    if (!mounted) return;
    final workKey = _workKeyOf(_detail);
    final episodeKey = _currentEpisodeBookmarkKey();
    final episodeName = _episodeName.isEmpty ? '正片' : _episodeName;
    final store = VideoBookmarkStore(_app.store);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final items = store.forEpisode(workKey, episodeKey);
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.92,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('视频书签', style: Theme.of(ctx).textTheme.titleLarge),
                    const SizedBox(height: 12),
                    if (_live)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text('直播流无法定位时间轴，不提供书签操作。'),
                      )
                    else if (_ephemeral)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text('临时 / 无痕会话不保存视频书签。'),
                      )
                    else ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$episodeName · 书签 ${items.length} 个',
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ),
                          FilledButton.icon(
                            key: const Key('bookmark-add-current'),
                            onPressed: () async {
                              // 命名弹框开始时绑定作品/集/位置/时长：弹框期间
                              // 进度前进或切集都不影响这张书签的归属。
                              final pos = _position.inMilliseconds;
                              final durationMs = _duration.inMilliseconds;
                              if (durationMs <= 0) {
                                _toast('当前时长未知，暂不能添加书签');
                                return;
                              }
                              final boundWorkKey = _workKeyOf(_detail);
                              final boundEpisodeKey =
                                  _currentEpisodeBookmarkKey();
                              final boundEpisodeName = _episodeName.isEmpty
                                  ? '正片'
                                  : _episodeName;
                              final label = await _promptBookmarkText(
                                title:
                                    '添加书签（${_fmt(Duration(milliseconds: pos))}）',
                                initial: '书签 ${items.length + 1}',
                                fieldKey: const Key('bookmark-name-field'),
                              );
                              if (label == null) return;
                              final bm = VideoBookmark(
                                id: 'bm-${DateTime.now().microsecondsSinceEpoch}-${++_bookmarkSeq}',
                                workKey: boundWorkKey,
                                episodeKey: boundEpisodeKey,
                                episodeName: boundEpisodeName,
                                positionMs: pos,
                                durationMs: durationMs,
                                label: label.isEmpty ? '书签' : label,
                                createdAtMs:
                                    DateTime.now().millisecondsSinceEpoch,
                              );
                              await VideoBookmarkStore(_app.store)
                                  .add(bm, incognito: _ephemeral);
                              if (_ephemeral) {
                                _toast('临时 / 无痕会话不保存视频书签');
                                return;
                              }
                              if (ctx.mounted) setSheetState(() {});
                              _toast('已添加书签「${bm.label}」');
                            },
                            icon: const Icon(
                              Icons.bookmark_add_outlined,
                              size: 18,
                            ),
                            label: const Text('添加当前时间'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (items.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('当前集还没有书签。'),
                        ),
                      for (final b in items)
                        ListTile(
                          key: ValueKey('bookmark-row-${b.id}'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.bookmark_rounded),
                          title: Text(b.label),
                          subtitle: Text(
                            _fmt(Duration(milliseconds: b.positionMs)),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: ValueKey('bookmark-jump-${b.id}'),
                                tooltip: '跳转',
                                icon: const Icon(Icons.play_arrow_rounded),
                                onPressed: () async {
                                  final current = _duration.inMilliseconds;
                                  final crossVersion =
                                      b.episodeKey != episodeKey;
                                  final uncertain =
                                      crossVersion ||
                                      (current > 0 &&
                                          b.durationMs > 0 &&
                                          (current - b.durationMs).abs() >
                                              (b.durationMs * 0.1 > 120000
                                                  ? b.durationMs * 0.1
                                                  : 120000));
                                  if (uncertain) {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (dctx) => AlertDialog(
                                        title: const Text('时间轴可能不同'),
                                        content: const Text(
                                          '书签记录的片长与当前版本差异明显，跳转位置可能不准确，是否仍要跳转？',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(dctx).pop(false),
                                            child: const Text('取消'),
                                          ),
                                          FilledButton(
                                            key: const Key(
                                              'bookmark-jump-confirm',
                                            ),
                                            onPressed: () =>
                                                Navigator.of(dctx).pop(true),
                                            child: const Text('仍要跳转'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (ok != true) return;
                                  }
                                  if (mounted) {
                                    _seekTo(
                                      Duration(milliseconds: b.positionMs),
                                    );
                                  }
                                  if (sheetCtx.mounted) {
                                    Navigator.of(sheetCtx).pop();
                                  }
                                },
                              ),
                              IconButton(
                                key: ValueKey('bookmark-rename-${b.id}'),
                                tooltip: '改名',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () async {
                                  final label = await _promptBookmarkText(
                                    title: '书签改名',
                                    initial: b.label,
                                    fieldKey: const Key(
                                      'bookmark-rename-field',
                                    ),
                                  );
                                  if (label == null || label.isEmpty) return;
                                  await store.rename(
                                    b.id,
                                    label,
                                    incognito: _ephemeral,
                                  );
                                  if (ctx.mounted) setSheetState(() {});
                                  _toast('已改名为「$label」');
                                },
                              ),
                              IconButton(
                                key: ValueKey('bookmark-delete-${b.id}'),
                                tooltip: '删除',
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: () async {
                                  await store.remove(
                                    b.id,
                                    incognito: _ephemeral,
                                  );
                                  if (ctx.mounted) setSheetState(() {});
                                  _toast('已删除书签');
                                },
                              ),
                            ],
                          ),
                          onTap: () {
                            if (mounted) {
                              _seekTo(Duration(milliseconds: b.positionMs));
                            }
                            if (sheetCtx.mounted) {
                              Navigator.of(sheetCtx).pop();
                            }
                          },
                        ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 当前集的书签键：流光无剪辑版本身份，versionId 恒传 null → vunknown
  /// 独立键（绝不默认 standard），与上游未知版本语义一致。
  String _currentEpisodeBookmarkKey() => episodeStateKeyFor(
    workKey: _workKeyOf(_detail),
    episodeName: _episodeName.trim().isEmpty ? '正片' : _episodeName,
    episodeIndex: _index,
    versionId: normalizedEpisodeVersionId(null),
  );
}
