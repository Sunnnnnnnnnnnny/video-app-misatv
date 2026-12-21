// 字幕时间偏移 B2（上游 1f69c60 选择性合并）：文本变换/副本落盘/偏移记忆/
// 菜单编辑器。纯逻辑与真实文件用例裁剪自上游
// test/player_03c_03b_tools_test.dart（L371–482），包名换 juju、删成员
// 隔离断言；偏移菜单预览/取消/确定（上游 L605–946 的 PlayerPage 全流程）
// 因流光不拿 PlayerKernelHooks、直调 fvp controller 扩展（单测会碰原生
// 内核），改在菜单层验证编辑器契约：预览回调、取消返回 null、确定返回
// {'mode':'offset','ms':...}、内嵌轨时禁用。PlayerPage 侧的预览落盘/
// 取消恢复/重启恢复/无痕清理靠真机验证。
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/services/local_store.dart';
import 'package:juju/services/player/player_assistant_prefs.dart';
import 'package:juju/services/player/subtitle_offset_files.dart';
import 'package:juju/services/player/subtitle_shift.dart';
import 'package:juju/ui/pages/player/subtitle_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory supportDir;
  late Directory tempRoot;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempRoot = await Directory.systemTemp.createTemp('juju-b2-subtitle-');
    supportDir = Directory('${tempRoot.path}/support')
      ..createSync(recursive: true);
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => supportDir.path);
    SubtitleOffsetFiles.resetHooks();
  });

  tearDown(() async {
    SubtitleOffsetFiles.resetHooks();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await tempRoot.exists()) {
      try {
        await tempRoot.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('字幕毫秒偏移：文本边界与真实文件', () {
    const srt =
        '1\n00:00:01,000 --> 00:00:02,000\n第一句\n\n'
        '2\n00:00:00,100 --> 00:00:00,200\n极短句\n';
    test('SRT 0/+500/-250ms 边界、丢弃越界条目、不改源文本', () {
      expect(shiftSubtitleText(srt, 0), srt);
      final plus = shiftSubtitleText(srt, 500);
      expect(plus, contains('00:00:01,500 --> 00:00:02,500'));
      expect(plus, contains('00:00:00,600 --> 00:00:00,700'));
      final minus = shiftSubtitleText(srt, -250);
      expect(minus, contains('00:00:00,750 --> 00:00:01,750'));
      expect(minus, isNot(contains('极短句')), reason: '结束时间 <=0 的条目丢弃');
      final clamp = shiftSubtitleText(
        '1\n00:00:00,100 --> 00:00:01,000\nA\n',
        -300,
      );
      expect(clamp, contains('00:00:00,000 --> 00:00:00,700'));
      expect(srt, contains('00:00:01,000 --> 00:00:02,000'));
    });

    test('WebVTT 与 ASS 偏移', () {
      const vtt = 'WEBVTT\n\n00:01.000 --> 00:02.000\nHello\n';
      final vttPlus = shiftSubtitleText(vtt, 500);
      expect(vttPlus, contains('WEBVTT'));
      expect(vttPlus, contains('00:01.500 --> 00:02.500'));
      final vttMinus = shiftSubtitleText(vtt, -250);
      expect(vttMinus, contains('00:00.750 --> 00:01.750'));

      const ass =
          '[Events]\n'
          'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n'
          'Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,你好\n';
      final assPlus = shiftSubtitleText(ass, 500);
      expect(
        assPlus,
        contains('Dialogue: 0,0:00:01.50,0:00:02.50,Default,,0,0,0,,你好'),
      );
      final assMinus = shiftSubtitleText(ass, -250);
      expect(
        assMinus,
        contains('Dialogue: 0,0:00:00.75,0:00:01.75,Default,,0,0,0,,你好'),
      );
    });

    test('真实文件写出偏移副本：源文件不变、文件名带偏移、内容可读', () async {
      final source = File('${tempRoot.path}/movie.srt');
      await source.writeAsString(srt);
      final before = await source.readAsString();
      final p1 = await SubtitleOffsetFiles.writeShifted(
        text: before,
        offsetMs: 500,
        originalName: 'movie.srt',
        seq: 1,
      );
      expect(p1, isNot(source.path));
      expect(p1, startsWith(supportDir.path), reason: '副本写应用支持目录');
      expect(p1, endsWith('.srt'));
      expect(p1, contains('offset_p500'));
      final out1 = await File(p1).readAsString();
      expect(out1, contains('00:00:01,500 --> 00:00:02,500'));
      expect(await source.readAsString(), before, reason: '不得覆盖源字幕');
      final p2 = await SubtitleOffsetFiles.writeShifted(
        text: before,
        offsetMs: -250,
        originalName: 'movie.srt',
        seq: 2,
      );
      expect(p2, contains('offset_n250'));
      expect(
        await File(p2).readAsString(),
        contains('00:00:00,750 --> 00:00:01,750'),
      );
    });

    test('无痕副本写系统临时目录、文件名不含原字幕名；读原文', () async {
      final source = File('${tempRoot.path}/secret-name.srt');
      await source.writeAsString(srt);
      expect(await SubtitleOffsetFiles.readSubtitleText(source.path), srt);
      final path = await SubtitleOffsetFiles.writeEphemeral(
        text: srt,
        offsetMs: 500,
        originalName: 'secret-name.srt',
        seq: 7,
      );
      addTearDown(() async {
        final f = File(path);
        if (await f.exists()) await f.delete();
      });
      expect(path, startsWith(Directory.systemTemp.path));
      expect(path, isNot(contains('secret-name')));
      expect(path, isNot(startsWith(supportDir.path)));
      expect(
        await File(path).readAsString(),
        contains('00:00:01,500 --> 00:00:02,500'),
      );
    });

    test('偏移记忆：订阅/集/版本键隔离、归零覆盖、钳制、无痕不写', () async {
      final store = await LocalStore.create();
      final s = SubtitleOffsetStore(store);
      final k1 = SubtitleOffsetStore.keyFor(
        resource: 'p1|siteA|X',
        episode: '第1集@0',
      );
      final k2 = SubtitleOffsetStore.keyFor(
        resource: 'p1|siteA|X',
        episode: '第2集@1',
      );
      final k3 = SubtitleOffsetStore.keyFor(
        resource: 'p2|siteA|X',
        episode: '第1集@0',
      );
      final k4 = SubtitleOffsetStore.keyFor(
        resource: 'p1|siteA|X',
        episode: '第1集@0',
        versionId: 'director',
      );
      expect({k1, k2, k3, k4}.length, 4);
      expect(k1, endsWith('|vunknown'), reason: 'versionId 恒 null → vunknown');
      expect(await s.setOffset(k1, 500), isTrue);
      expect(s.offsetMsFor(k1), 500);
      expect(s.offsetMsFor(k2), 0, reason: '不同集不串');
      expect(s.offsetMsFor(k3), 0, reason: '不同订阅不串');
      expect(s.offsetMsFor(k4), 0, reason: '不同版本键不串');
      expect(await s.setOffset(k1, 0), isTrue);
      expect(s.offsetMsFor(k1), 0, reason: '归零以新时间戳覆盖旧值');
      expect(await s.setOffset(k1, 999999), isTrue);
      expect(s.offsetMsFor(k1), 60000, reason: '钳制 +60s');
      expect(await s.setOffset(k1, -999999), isTrue);
      expect(s.offsetMsFor(k1), -60000, reason: '钳制 -60s');
      expect(await s.setOffset(k2, 250, incognito: true), isFalse);
      expect(s.offsetMsFor(k2), 0, reason: '无痕不写入');
      // 文档 version 2 + 键名 juju.*（将来合并备份可直接接）。
      final raw = store.readString(LocalStore.kSubtitleOffset)!;
      expect(LocalStore.kSubtitleOffset, 'juju.subtitleOffset');
      expect((jsonDecode(raw) as Map)['version'], 2);
    });
  });

  group('字幕菜单偏移编辑器', () {
    Future<void> openMenu(
      WidgetTester tester, {
      required bool offsetEnabled,
      required int offsetMs,
      required List<int> previews,
      required void Function(Map<String, String>?) onResult,
    }) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  onResult(
                    await showPlayerSubtitleMenu(
                      context,
                      tracks: const [],
                      mode: 'online',
                      activeIndex: null,
                      status: 'movie.srt',
                      offsetMs: offsetMs,
                      offsetEnabled: offsetEnabled,
                      onOffsetPreview: previews.add,
                    ),
                  );
                },
                child: const Text('展开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      final editor = find.byKey(const ValueKey('subtitle-offset-value'));
      await tester.ensureVisible(editor);
      await tester.pumpAndSettle();
    }

    testWidgets('+500/精确输入/归零即时预览，非法输入报错，确定返回 offset 契约', (tester) async {
      final previews = <int>[];
      Map<String, String>? result;
      var returned = false;
      await openMenu(
        tester,
        offsetEnabled: true,
        offsetMs: 0,
        previews: previews,
        onResult: (r) {
          result = r;
          returned = true;
        },
      );
      expect(find.textContaining('当前偏移：0 ms'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('subtitle-offset-scope')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('subtitle-offset-plus-500')));
      await tester.pumpAndSettle();
      expect(previews, [500]);
      expect(find.textContaining('当前偏移：+500 ms'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('subtitle-offset-input')),
        '-250',
      );
      await tester.tap(
        find.byKey(const ValueKey('subtitle-offset-apply-input')),
      );
      await tester.pumpAndSettle();
      expect(previews, [500, -250]);

      await tester.enterText(
        find.byKey(const ValueKey('subtitle-offset-input')),
        'abc',
      );
      await tester.tap(
        find.byKey(const ValueKey('subtitle-offset-apply-input')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('subtitle-offset-error')),
        findsOneWidget,
      );
      expect(previews, [500, -250], reason: '非法输入不改预览');

      await tester.tap(find.byKey(const ValueKey('subtitle-offset-zero')));
      await tester.pumpAndSettle();
      expect(previews, [500, -250, 0]);

      await tester.tap(find.byKey(const ValueKey('subtitle-offset-plus-100')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('subtitle-offset-confirm')));
      await tester.pumpAndSettle();
      expect(returned, isTrue);
      expect(result, {'mode': 'offset', 'ms': '100'});
    });

    testWidgets('取消返回 null（调用方据此恢复原偏移），预览不落盘', (tester) async {
      final previews = <int>[];
      Map<String, String>? result = {'sentinel': 'x'};
      await openMenu(
        tester,
        offsetEnabled: true,
        offsetMs: 300,
        previews: previews,
        onResult: (r) => result = r,
      );
      expect(find.textContaining('当前偏移：+300 ms'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('subtitle-offset-plus-500')));
      await tester.pumpAndSettle();
      expect(previews, [800]);
      await tester.tap(find.byKey(const ValueKey('subtitle-offset-cancel')));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('内嵌/未加载外挂字幕时编辑器禁用并说明', (tester) async {
      final previews = <int>[];
      await openMenu(
        tester,
        offsetEnabled: false,
        offsetMs: 0,
        previews: previews,
        onResult: (_) {},
      );
      expect(find.textContaining('当前未加载外挂字幕'), findsOneWidget);
      expect(find.textContaining('内嵌/未加载字幕暂不支持偏移'), findsOneWidget);
      final plusBtn = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('subtitle-offset-plus-500')),
      );
      expect(plusBtn.onPressed, isNull, reason: '无外挂字幕时不放无效动作');
      final confirmBtn = tester.widget<FilledButton>(
        find.byKey(const ValueKey('subtitle-offset-confirm')),
      );
      expect(confirmBtn.onPressed, isNull);
      expect(previews, isEmpty);
    });
  });
}
