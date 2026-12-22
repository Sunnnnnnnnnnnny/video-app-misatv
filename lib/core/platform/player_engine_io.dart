import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;
// FVP 0.39.1 只在内部接口暴露创建纹理时的实际像素尺寸。
// ignore: implementation_imports
import 'package:fvp/src/fvp_method_channel.dart';
// ignore: implementation_imports
import 'package:fvp/src/fvp_platform_interface.dart';

import '../../models/windows_render.dart';

WindowsRender activeWindowsRender = const WindowsRender();

/// 在桌面端用 fvp 接管 video_player，获得 HLS / MKV / FLV 等格式支持。
/// Android 继续使用官方 ExoPlayer 实现，不覆盖。
///
/// 每个引擎仅在启动时注册（上游 94b532f 选择性合并）：播放中重新
/// 注册会丢失现有控制器的映射；Windows 渲染偏好改动需重启生效。
void setupPlayerEngine([WindowsRender settings = const WindowsRender()]) {
  if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
  if (Platform.isWindows) {
    activeWindowsRender = settings;
    FvpPlatform.instance = _WindowsTextures(settings);
  }
  fvp.registerWith(
    options: <String, dynamic>{
      'platforms': <String>['windows', 'linux', 'macos'],
      if (Platform.isWindows && settings.decoder.order != null)
        'video.decoders': settings.decoder.order,
    },
  );
}

class _WindowsTextures extends MethodChannelFvp {
  _WindowsTextures(this.settings);
  final WindowsRender settings;
  @override
  Future<int> createTexture(
    int playerHandle,
    int width,
    int height,
    bool tunnel,
  ) async {
    final view = PlatformDispatcher.instance.implicitView;
    final size = view?.physicalSize;
    final (w, h) = settings.limit.constrain(
      width,
      height,
      windowWidth: size?.width.ceil() ?? 0,
      windowHeight: size?.height.ceil() ?? 0,
    );
    return await const MethodChannel('fvp').invokeMethod<int>('CreateRT', {
          'player': playerHandle,
          'width': w,
          'height': h,
          'tunnel': tunnel,
          'misaReuse': settings.reuse,
        }) ??
        -1;
  }
}
