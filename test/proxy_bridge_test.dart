import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:juju/core/net/proxy_config.dart';
import 'package:juju/core/net/proxy_runtime_io.dart';

/// ProxyBridge CONNECT 隧道：任一方向提前关闭（上游 #27 的 read/close
/// 竞态）不能让桥崩掉或抛未捕获异常，之后的新隧道仍能正常服务。
/// 全程 loopback，不发外网。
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
      try {
        socket.add(
          utf8.encode(
            'CONNECT 127.0.0.1:${echo.port} HTTP/1.1\r\n'
            'Host: 127.0.0.1:${echo.port}\r\n\r\n',
          ),
        );
        await socket.flush();
        final head = await socket.first.timeout(const Duration(seconds: 5));
        final headText = utf8.decode(head, allowMalformed: true);
        expect(headText, contains('200'));
        socket.add(utf8.encode(payload));
        await socket.flush();
        final echoed = await socket.first.timeout(const Duration(seconds: 5));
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
