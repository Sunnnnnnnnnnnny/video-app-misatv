import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// v3.0.1：AndroidManifest 没写 android:allowBackup，默认 true，系统
/// 自动备份会把 SharedPreferences（订阅 juju.profiles 等）备份到用户
/// 的谷歌账号；用户卸载重装后旧订阅被还原回来，旧源「复活」。
/// 关掉自动备份，以后卸载重装就是真正干净的新安装。
/// 只影响以后新装 / 重装的用户；已装旧数据的仍需在设置 → 订阅里手动删。
void main() {
  test('Android 不自动备份：卸载重装不还原旧订阅', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final appTag = RegExp(
      r'<application\b[^>]*>',
      dotAll: true,
    ).firstMatch(manifest);
    expect(appTag, isNotNull, reason: 'AndroidManifest 缺少 <application> 标签');
    expect(
      appTag!.group(0),
      contains('android:allowBackup="false"'),
      reason: '卸载后旧源复活：<application> 必须写 android:allowBackup="false"',
    );
  });
}
