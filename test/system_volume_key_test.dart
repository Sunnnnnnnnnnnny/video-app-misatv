import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/ui/pages/player/system_volume_key.dart';

void main() {
  test('专用音量键与静音键交给系统（上游 #114 桌面点播）', () {
    for (final key in [
      LogicalKeyboardKey.audioVolumeUp,
      LogicalKeyboardKey.audioVolumeDown,
      LogicalKeyboardKey.audioVolumeMute,
    ]) {
      expect(isSystemVolumeKey(key), isTrue, reason: '$key');
    }
  });

  test('方向键、M 与其他播放器快捷键不被误判', () {
    for (final key in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.keyM,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.mediaPlayPause,
    ]) {
      expect(isSystemVolumeKey(key), isFalse, reason: '$key');
    }
  });
}
