/// App 层统一异常：message 直接展示给用户。
///
/// B5 门面外包时从 app_state.dart 挪到本地独有文件，供抽出的域类与
/// AppState 共用，避免域类反向 import app_state 形成循环依赖。
/// app_state.dart 已 re-export 本类，原有调用方 import 不变。
class AppException implements Exception {
  AppException(this.message);
  final String message;
  @override
  String toString() => message;
}
