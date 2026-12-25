import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/user_data.dart';
import 'package:juju/models/windows_render.dart';
import 'package:juju/services/diagnostics/windows_render_stats.dart';

void main() {
  group('WindowsRender（上游 94b532f）', () {
    test('旧配置默认自动解码、原始尺寸、不复用、统计开', () {
      final value = WindowsRender.fromJson(null);
      expect(value.decoder, WindowsDecoder.automatic);
      expect(value.decoder.order, isNull);
      expect(value.limit, TextureLimit.original);
      expect(value.reuse, isFalse);
      expect(value.statistics, isTrue);
      final settings = PlayerSettings.fromJson(const {});
      expect(settings.windowsRender.decoder, WindowsDecoder.automatic);
    });

    test('解码器顺序：所选优先、其余兜底；软件解码只留 FFmpeg/dav1d', () {
      expect(WindowsDecoder.d3d11.order!.first, 'D3D11');
      expect(WindowsDecoder.d3d11.order, contains('FFmpeg'));
      expect(WindowsDecoder.software.order, ['FFmpeg', 'dav1d']);
    });

    test('纹理限幅保持宽高比、不放大、原始尺寸不变', () {
      expect(TextureLimit.original.constrain(3840, 2160), (3840, 2160));
      expect(TextureLimit.fullHd.constrain(3840, 2160), (1920, 1080));
      expect(TextureLimit.hd.constrain(1280, 720), (1280, 720));
      expect(
        TextureLimit.window.constrain(
          3840,
          2160,
          windowWidth: 1280,
          windowHeight: 720,
        ),
        (1280, 720),
      );
      expect(TextureLimit.fullHd.constrain(0, 0), (0, 0));
    });

    test('toJson/fromJson 往返，非法值回落默认', () {
      const value = WindowsRender(
        decoder: WindowsDecoder.dxva,
        limit: TextureLimit.hd,
        reuse: true,
        statistics: false,
      );
      final restored = WindowsRender.fromJson(value.toJson());
      expect(restored.decoder, WindowsDecoder.dxva);
      expect(restored.limit, TextureLimit.hd);
      expect(restored.reuse, isTrue);
      expect(restored.statistics, isFalse);
      final bad = WindowsRender.fromJson({'decoder': 'nope', 'limit': 42});
      expect(bad.decoder, WindowsDecoder.automatic);
      expect(bad.limit, TextureLimit.original);
    });
  });

  group('WindowsRenderStats', () {
    Map<Object?, Object?> raw({int elapsedUs = 2000000, int renders = 100}) => {
      'decoder': 'D3D11',
      'textureWidth': 1920,
      'textureHeight': 1080,
      'elapsedUs': elapsedUs,
      'renders': renders,
      'noFrame': 0,
      'repeatedPts': 2,
      'superseded': 1,
      'copies': 90,
      'reused': 5,
      'renderUs': 1000,
      'submitUs': 900,
    };

    test('合法快照解析，未知解码器名归 unknown，渲染率按窗口差分', () {
      final first = WindowsRenderStats.read(
        raw(),
        policy: 'automatic',
        limit: 'original',
        reuse: false,
      );
      expect(first, isNotNull);
      expect(first!.decoder, 'D3D11');
      expect(first.renderFps, isNull);
      final second = WindowsRenderStats.read(
        {
          ...raw(elapsedUs: 4000000, renders: 220),
          'fastOverlaps': 4,
          'recovered': 3,
        },
        policy: 'automatic',
        limit: 'original',
        reuse: false,
        previous: first,
      );
      expect(second!.renderFps, closeTo(60, 0.01));
      expect(second.toJson()['fastOverlaps'], 4);
      expect(second.toJson()['recovered'], 3);
      final weird = WindowsRenderStats.read(
        {...raw(), 'decoder': 'arbitrary payload'},
        policy: 'automatic',
        limit: 'original',
        reuse: false,
      );
      expect(weird!.decoder, 'unknown');
    });

    test('缺字段或负数整份拒绝', () {
      expect(
        WindowsRenderStats.read(
          {...raw()}..remove('copies'),
          policy: 'automatic',
          limit: 'original',
          reuse: false,
        ),
        isNull,
      );
      expect(
        WindowsRenderStats.read(
          {...raw(), 'renders': -1},
          policy: 'automatic',
          limit: 'original',
          reuse: false,
        ),
        isNull,
      );
      expect(
        WindowsRenderStats.read(
          null,
          policy: 'automatic',
          limit: 'original',
          reuse: false,
        ),
        isNull,
      );
    });
  });
}
