import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/site_config.dart';
import 'package:juju/models/vod.dart';
import 'package:juju/services/jar_spider/jar_pure_logic.dart';

/// B6b：jar_spider 纯逻辑外抽的行为钉子。期望值按抽取前
/// jar_spider.dart 内原实现逐条核对；文件头既有纯函数另有
/// aowu_detection / drive_share_key / chunk_tuning /
/// payload_shim / jar_home_merge 等测试守着（经 re-export）。
void main() {
  group('jarWarmKeyOf', () {
    test('key/jar/api 三段拼装，任一不同即不同', () {
      const a = SourceBean(
        key: 'k',
        name: 'n',
        type: 3,
        api: 'csp_X',
        jar: 'j1',
      );
      const b = SourceBean(
        key: 'k',
        name: 'n',
        type: 3,
        api: 'csp_X',
        jar: 'j2',
      );
      expect(jarWarmKeyOf(a), 'k\u0000j1\u0000csp_X');
      expect(jarWarmKeyOf(a), isNot(jarWarmKeyOf(b)));
    });
  });

  group('jarRetryableFirstHomeCall', () {
    test('403/needsExt/runtimeMissing 不重试，其余重试', () {
      expect(jarRetryableFirstHomeCall(Exception('HTTP 403')), isFalse);
      expect(jarRetryableFirstHomeCall(Exception('需要 ext 配置')), isFalse);
      expect(jarRetryableFirstHomeCall(Exception('缺少 JVM 运行时')), isFalse);
      expect(
        jarRetryableFirstHomeCall(Exception('SocketException: reset')),
        isTrue,
      );
      expect(jarRetryableFirstHomeCall(Exception('未知错误')), isTrue);
    });
  });

  group('网盘线路判定', () {
    test('jarDriveProviderFromFlag 各家与顺序', () {
      expect(jarDriveProviderFromFlag('夸克原画'), 'quark');
      expect(jarDriveProviderFromFlag('UC网盘'), 'uc');
      expect(jarDriveProviderFromFlag('百度云'), 'baidu');
      expect(jarDriveProviderFromFlag('B站'), 'bili');
      expect(jarDriveProviderFromFlag('115原盘'), '115');
      expect(jarDriveProviderFromFlag('迅雷云盘'), 'thunder');
      expect(jarDriveProviderFromFlag('光鸭云盘'), 'guangya');
      expect(jarDriveProviderFromFlag('普通线路'), isNull);
      // 夸克优先于 UC（与抽取前判定顺序一致）
      expect(jarDriveProviderFromFlag('夸克UC双线'), 'quark');
    });

    test('jarLooksLikeDriveApiError', () {
      expect(jarLooksLikeDriveApiError('JSONException: x'), isTrue);
      expect(jarLooksLikeDriveApiError('转存失败，请重试'), isTrue);
      expect(jarLooksLikeDriveApiError('shareInfo missing'), isTrue);
      expect(jarLooksLikeDriveApiError('网络超时'), isFalse);
    });

    test('jarIsDeadLocalPlayUrl 只认本机 chunk/proxy', () {
      expect(jarIsDeadLocalPlayUrl('http://127.0.0.1:9978/chunk?id=1'), isTrue);
      expect(jarIsDeadLocalPlayUrl('http://localhost/proxy?x=1'), isTrue);
      expect(jarIsDeadLocalPlayUrl('https://cdn.example/chunk'), isFalse);
      expect(jarIsDeadLocalPlayUrl('http://127.0.0.1:9978/play'), isFalse);
    });
  });

  group('jarHeaderEndIndex', () {
    test('找到 CRLFCRLF 起点、找不到返回 -1', () {
      expect(jarHeaderEndIndex('HTTP/1.1 200 OK\r\n\r\nbody'.codeUnits), 15);
      expect(jarHeaderEndIndex('HTTP/1.1 200 OK\r\n'.codeUnits), -1);
      expect(jarHeaderEndIndex(const []), -1);
    });
  });

  group('数据类与异常', () {
    test('JarChecksumException toString 即 message', () {
      expect(const JarChecksumException('md5 不一致').toString(), 'md5 不一致');
    });

    test('JarActionOutcome 默认 activityAvailable=false', () {
      const o = JarActionOutcome(
        text: 'ok',
        hasAction: true,
        dialogShown: false,
      );
      expect(o.activityAvailable, isFalse);
      expect(o.text, 'ok');
    });

    test('JarPlaybackScanAttempt 取消标记可变', () {
      final a = JarPlaybackScanAttempt(sourceKey: 'k', interactiveScan: true);
      expect(a.cancelled, isFalse);
      a.cancelled = true;
      expect(a.cancelled, isTrue);
    });

    test('mergeHomeItems 去重保序（经新文件直达）', () {
      const base = [VodItem(id: '1', name: '甲', action: 'a')];
      const extra = [
        VodItem(id: '2', name: '甲', action: 'a'),
        VodItem(id: '3', name: '乙', action: 'b'),
      ];
      final merged = mergeHomeItems(base, extra);
      expect(merged.map((e) => e.id), ['1', '3']);
    });
  });
}
