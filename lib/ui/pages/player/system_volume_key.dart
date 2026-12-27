import 'package:flutter/services.dart';

/// 专用音量键 / 静音键交给系统处理（上游 PR #114 桌面点播部分）。
///
/// 流光没有上游的 player_key_map，播放器 `_onKey` 本就不处理这三个键、
/// 直接 ignored 交回系统；这里显式判定并守卫，避免以后加快捷键时
/// 不小心吞掉，导致系统音量和播放器音量同时变化。方向键 ↑/↓ 与 M
/// 仍是播放器音量/静音，不受影响。
bool isSystemVolumeKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.audioVolumeUp ||
    key == LogicalKeyboardKey.audioVolumeDown ||
    key == LogicalKeyboardKey.audioVolumeMute;
