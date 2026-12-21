import 'package:material_ui/material_ui.dart';

import '../../services/builtin_sources.dart';
import '../../state/app_state.dart';

/// 「导入默认源」的唯一实现：设置页顶部的按钮与「内置源」分组里的
/// `BuiltinSourceTiles` 原来各抄了一份（同一段 importDefaultSources
/// 调用 + 同一份进度文案 + 同一份结果 SnackBar），现在都走这里。
///
/// 调用方只保留各自的 loading 状态（`_importingDefaults` /
/// `_importDefaultsProgress`）与「正在导入时不重复触发」的 guard：
/// [onProgressState] 在开始、每次进度、结束时回调，调用方在里面
/// `setState`；[isMounted] 供异步间隙里判断 State 是否还在。
Future<void> runImportDefaultSources({
  required AppState app,
  required ScaffoldMessengerState messenger,
  required void Function(bool loading, String progress) onProgressState,
  required bool Function() isMounted,
}) async {
  // 初始进度用清单里的真实总数（不要写死：13 个源时写 17 是旧数）。
  final total = await BuiltinSources.importableCount();
  onProgressState(true, '正在导入默认源 0/$total');
  ImportDefaultSourcesResult result;
  try {
    result = await importDefaultSources(
      app.profiles,
      app.importFromUrl,
      onProgress: (current, total, name) {
        if (!isMounted()) return;
        onProgressState(true, '正在导入默认源 $current/$total');
      },
    );
  } catch (e) {
    if (!isMounted()) return;
    onProgressState(false, '');
    messenger.showSnackBar(SnackBar(content: Text('导入默认源失败：$e')));
    return;
  }
  if (!isMounted()) return;
  onProgressState(false, '');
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
