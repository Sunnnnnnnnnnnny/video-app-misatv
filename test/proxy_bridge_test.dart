import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/net/proxy_config.dart';
import 'package:juju/core/net/proxy_runtime_io.dart';

/// ProxyBridge CONNECT 隧道：任一方向提前关闭（上游 #27 的 read/close
/// 竞态）不能让桥崩掉或抛未捕获异常，之后的新隧道仍能正常服务。
/// 全程 loopback，不发外网。
/// 单次订阅的 Socket 缓冲读：`Socket` 是单订阅流，`socket.first` 调两次
/// 会抛 `Bad state: Stream has already been listened to`。这里只订阅一次，
/// 把字节攒进 buffer，再按分隔符 / 固定长度取。
class _BufferedSocketReader {
  _BufferedSocketReader(Socket socket) {
    _subscription = socket.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  late final StreamSubscription<List<int>> _subscription;
  final _buffer = <int>[];
  Completer<void>? _waiter;
  Object? _error;
  bool _done = false;

  void _onData(List<int> data) {
    _buffer.addAll(data);
    _wake();
  }

  void _onError(Object e) {
    _error = e;
    _wake();
  }

  void _onDone() {
    _done = true;
    _wake();
  }

  void _wake() {
    final waiter = _waiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
    _waiter = null;
  }

  Future<void> _waitForData() {
    if (_buffer.isNotEmpty || _error != null || _done) {
      return Future.value();
    }
    _waiter = Completer<void>();
    return _waiter!.future.timeout(const Duration(seconds: 5));
  }

  static int _indexOf(List<int> haystack, List<int> needle) {
    if (needle.isEmpty || haystack.length < needle.length) return -1;
    for (var i = 0; i <= haystack.length - needle.length; i++) {
      var match = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }

  /// 读到分隔符（含）为止。
  Future<List<int>> readUntil(List<int> delimiter) async {
    while (true) {
      final idx = _indexOf(_buffer, delimiter);
      if (idx >= 0) {
        final out = _buffer.sublist(0, idx + delimiter.length);
        _buffer.removeRange(0, idx + delimiter.length);
        return out;
      }
      if (_error != null) throw _error!;
      if (_done) throw StateError('连接已关闭');
      await _waitForData();
    }
  }

  /// 精确读满 count 字节。
  Future<List<int>> readExact(int count) async {
    while (_buffer.length < count) {
      if (_error != null) throw _error!;
      if (_done) throw StateError('连接已关闭');
      await _waitForData();
    }
    final out = _buffer.sublist(0, count);
    _buffer.removeRange(0, count);
    return out;
  }

  Future<void> close() => _subscription.cancel();
}

void main() {
  test('CONNECT 隧道一端提前关闭后，桥仍能继续服务', () async {
    // 本地 echo 服务器（直连目标）。
    final echo = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    echo.listen((client) {
      client.listen(
        (data) => client.add(data),
        onDone: () => client.destroy(),
        onError: (_) => client.destroy(),
      );
    });

    final bridge = await ProxyBridge.start(
      const ProxyConfig(
        enabled: true,
        type: 'http',
        host: '127.0.0.1',
        port: 1,
      ),
    );

    Future<String> connectAndEcho(
      String payload, {
      bool abruptClose = false,
    }) async {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        bridge.port,
      );
      final reader = _BufferedSocketReader(socket);
      try {
        socket.add(
          utf8.encode(
            'CONNECT 127.0.0.1:${echo.port} HTTP/1.1\r\n'
            'Host: 127.0.0.1:${echo.port}\r\n\r\n',
          ),
        );
        await socket.flush();
        final head = await reader.readUntil(utf8.encode('\r\n\r\n'));
        final headText = utf8.decode(head, allowMalformed: true);
        expect(headText, contains('200'));
        socket.add(utf8.encode(payload));
        await socket.flush();
        final echoed = await reader.readExact(utf8.encode(payload).length);
        final text = utf8.decode(echoed);
        if (abruptClose) {
          // 不优雅关闭：直接 destroy，模拟对端在读/写中途拆隧道。
          socket.destroy();
        } else {
          await socket.close();
        }
        return text;
      } catch (_) {
        socket.destroy();
        rethrow;
      } finally {
        await reader.close();
      }
    }

    try {
      expect(await connectAndEcho('hello-1'), contains('hello-1'));
      // 第一条隧道被粗暴拆掉后，第二条仍能正常建连回显。
      expect(
        await connectAndEcho('hello-2', abruptClose: true),
        contains('hello-2'),
      );
      expect(await connectAndEcho('hello-3'), contains('hello-3'));
    } finally {
      await bridge.stop();
      await echo.close();
    }
  });
}
