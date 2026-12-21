import '../core/logging/app_log.dart';
import '../services/lan/lan_discovery.dart';
import '../services/lan/lan_server.dart';
import '../services/local_store.dart';
import 'app_exception.dart';

/// [FlowDomain] 需要从宿主（AppState）读取的信息。
abstract interface class FlowDomainHost {
  String get flowDevicePlatform;
  void notifyListeners();
}

/// 设备流转域：局域网同步服务的启停、接收端开关、临时流转的开 / 收。
/// 原 AppState 尾段，B5 抽出；行为与通知语义保持不变。
class FlowDomain {
  FlowDomain(
    this._host, {
    required this.store,
    required this.lanServer,
    required this.lanDiscovery,
  });

  final FlowDomainHost _host;
  final LocalStore store;
  final LanServer lanServer;
  final LanDiscovery lanDiscovery;

  Future<int> startLanSyncServer() async {
    final port = await lanServer.start();
    _lanServerRunning = true;
    // 端口可用后立刻进入「被动就绪」：只应答别人的流转探测，不广播。
    // 这样即使本机从没点过流转，别的设备也能在列表里看到本机。
    lanDiscovery
      ..localPort = port
      ..platform = _host.flowDevicePlatform;
    // 必须等绑定结果：bind 失败时 UI 仍显示「已开启」，别的设备却永远找不到，
    // 这是之前最难排查的一种状态。
    final discoveryReady = await lanDiscovery.listenOnly();
    if (!discoveryReady) {
      AppLog.w('lan', 'UDP ${LanDiscovery.discoveryPort} 绑定失败：本机无法被自动发现');
    }
    _host.notifyListeners();
    return port;
  }

  Future<void> stopLanSyncServer() async {
    await lanServer.stop();
    _lanServerRunning = false;
    // HTTP 端点已经关了，UDP 侧必须一起停：否则本机仍会应答别人的 probe
    // 并报出一个已关闭的端口，推送方连上来只会超时。
    //
    // 注意顺序：这里**不能**只调 lanDiscovery.stop()（那个是「收起主动寻找」，
    // 故意保留 socket 以便继续被动应答）。端口没了就要彻底关闭。
    await lanDiscovery.close();
    _host.notifyListeners();
  }

  // ---- 设备流转 ----

  /// 设备流转是否已就绪（发现服务在跑）。
  bool get flowReady => lanDiscovery.running;

  /// 本机是否正在**接收**别的设备推来的流转。
  ///
  /// 接收与「推送」是两件事：推送必须打开播放器（要有正在播的那一集），
  /// 而接收只是一个 HTTP 端点 + UDP 被动应答，不需要播放器。
  /// 以前这个端点随启动常驻、界面上完全看不到，用户想确认「我这台能不能被推」
  /// 只能靠猜；现在它由功能页显式开关，状态一眼可见。
  bool get flowReceiveEnabled => _lanServerRunning;

  bool _lanServerRunning = false;

  /// 用户上次保存的「允许被找到」偏好。启动时 main 据此决定是否拉起接收端。
  bool flowReceiveWanted = false;

  /// 打开 / 关闭接收端。
  ///
  /// 关掉后本机不再应答别人的 probe，也不会再收到流转推送（推送方会超时）。
  Future<void> setFlowReceiveEnabled(bool enabled) async {
    if (enabled == flowReceiveWanted && enabled == flowReceiveEnabled) return;
    if (enabled) {
      try {
        final port = await startLanSyncServer();
        if (!lanDiscovery.running) {
          throw AppException(
            'UDP ${LanDiscovery.discoveryPort} 绑定失败，本机暂时无法被自动发现；'
            '请在推送端手动填写本机地址，或检查端口占用/防火墙',
          );
        }
        flowReceiveWanted = true;
        await store.setFlowReceiveEnabled(true);
        AppLog.i('lan', '设备流转接收已开启：端口 $port');
      } catch (e) {
        await stopLanSyncServer();
        flowReceiveWanted = false;
        await store.setFlowReceiveEnabled(false);
        rethrow;
      }
    } else {
      await stopLanSyncServer();
      flowReceiveWanted = false;
      await store.setFlowReceiveEnabled(false);
      AppLog.i('lan', '设备流转接收已关闭');
    }
    _host.notifyListeners();
  }

  /// 临时开启设备流转：启动局域网服务 + UDP 发现。
  ///
  /// 流转是**一次性**的（像投屏），不持久化开关。每次打开流转面板时调用，
  /// 面板关闭或流转完成后由 [stopFlow] 收起，不留后台广播。
  ///
  /// 复用局域网同步服务的 HTTP 端口（`/flow` 与 `/sync` 同一个服务），
  /// 所以这里只需要保证服务起来，并把端口告诉发现模块用于公告。
  Future<void> startFlow() async {
    try {
      // 先让 HTTP 端口可用（否则对端 probe 过来时本机应答里没有端口，
      // 或者对端连不上），再启动 UDP 侧去广播「谁在？」。
      final port = await startLanSyncServer();
      lanDiscovery
        ..localPort = port
        ..platform = _host.flowDevicePlatform;
      await lanDiscovery.start();
      AppLog.i('lan', '设备流转已临时开启：端口 $port');
      _host.notifyListeners();
    } catch (e) {
      AppLog.w('lan', '设备流转启动失败', e);
      rethrow;
    }
  }

  /// 收起「主动寻找」（面板关闭 / 流转完成 / 用户取消）。
  ///
  /// 只停 UDP 广播与设备列表：HTTP 接收端点是常驻的，不受这里影响。
  Future<void> stopFlow() async {
    if (!lanDiscovery.running) return;
    // 只停 UDP（不再广播 / 不再刷新设备列表）。
    //
    // **不停 HTTP 服务**：那是接收端点，别的设备要能随时推过来。
    // 只监听本机端口、不产生任何广播，开销可以忽略；停了会导致本机
    // 既发现不了别人、也收不到推送。
    await lanDiscovery.stop();
    // 用户关掉了「允许被找到」：推送面板用完顺带把临时拉起的接收端也收掉，
    // 保持功能页开关与实际监听状态一致。
    if (!flowReceiveWanted && _lanServerRunning) {
      await stopLanSyncServer();
    }
    AppLog.i('lan', '设备流转已收起');
    _host.notifyListeners();
  }
}
