// B2 断环（2026-12-21 审计）：AppScope 与两个全局 Notifier 原定义在
// lib/app.dart，而 app.dart 又组装 shell/页面，页面为取 AppScope 反向
// import app.dart，形成 26 文件循环依赖。三者挪到本独立文件（本地独有
// 新文件），页面改 import 这里，环即断；app.dart 留 export 兼容既有
// 测试 import 与上游对位。行为零变化。
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found');
    return scope!.notifier!;
  }
}

/// 是否显示自绘窗口标题栏：只在首页 / 底部导航各页显示。
///
/// 进入详情、播放器、直播播放等**带返回按钮**的二级页面时隐藏，让内容铺满整个
/// 窗口；返回上一层后自动恢复。只统计 [PageRoute]，对话框 / 底部弹层不影响。
final ValueNotifier<bool> appTitleBarVisible = ValueNotifier<bool>(true);

/// 全局 Navigator：流转接收等需要在任意位置执行返回 / 导航时使用。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'app-navigator',
);
