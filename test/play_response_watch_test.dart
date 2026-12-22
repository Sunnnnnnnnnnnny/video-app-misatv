import 'package:flutter_test/flutter_test.dart';
import 'package:juju/services/diagnostics/play_diagnosis.dart';
import 'package:juju/services/relay/play_response_watch.dart';

void main() {
  group('PlayResponseWatch（上游 a2a82a2）', () {
    test('只观察 query 完全一致的 /play 请求', () {
      final watch = PlayResponseWatch.start(
        'http://127.0.0.1:9527/play?url=https%3A%2F%2Fcdn.example.com%2Fa.m3u8',
      );
      expect(watch, isNotNull);
      final other = PlayResponseWatch.onRequest(
        Uri.parse('http://127.0.0.1:9527/play?url=other'),
      );
      expect(other, isNull);
      final report = PlayResponseWatch.onRequest(
        Uri.parse(
          'http://127.0.0.1:9527/play?url=https%3A%2F%2Fcdn.example.com%2Fa.m3u8',
        ),
      );
      report?.call(403);
      expect(watch!.status, 403);
      watch.close();
    });

    test('close 后迟到上报不污染', () {
      final watch = PlayResponseWatch.start(
        'http://127.0.0.1:9527/play?p=token1',
      )!;
      final report = PlayResponseWatch.onRequest(
        Uri.parse('http://127.0.0.1:9527/play?p=token1'),
      );
      watch.close();
      report?.call(404);
      expect(watch.status, isNull);
    });

    test('非 /play 或无 query 不启动观察', () {
      expect(PlayResponseWatch.start('https://cdn.example.com/a.m3u8'), isNull);
      expect(PlayResponseWatch.start('http://127.0.0.1:9527/play'), isNull);
    });
  });

  group('classifyFailure 上游状态', () {
    test('403/401/其他 4xx 优先于文案猜测', () {
      expect(
        PlayDiagnosisRecorder.classifyFailure(
          upstreamStatus: 403,
          kind: 'init',
          message: 'invalid or unsupported media',
        ),
        DiagnoseFailure.upstreamForbidden,
      );
      expect(
        PlayDiagnosisRecorder.classifyFailure(upstreamStatus: 401),
        DiagnoseFailure.authExpired,
      );
      expect(
        PlayDiagnosisRecorder.classifyFailure(upstreamStatus: 404),
        DiagnoseFailure.linkFailed,
      );
      expect(
        PlayDiagnosisRecorder.classifyFailure(
          upstreamStatus: 206,
          kind: 'init',
        ),
        DiagnoseFailure.initFailed,
      );
    });
  });
}
