// 02A 播放诊断采集与判定（纯 Dart，可注入单调时钟）。
//
// 边界：
// - 只记录固定枚举、相对耗时与安全匿名引用；不接受片名、URL、路径、请求头、
//   异常正文等自由文本进入报告；
// - 一次用户请求可以包含多次线路尝试；请求结果与线路结果分开；
// - 一次尝试只结束一次，旧请求/旧尝试的回调不能修改新结果；
// - 起播等待、暂停、拖动、用户退出不计为播放中卡顿；
// - 没有真实首帧事件时只记录「初始化完成」，首帧保持无法测量；
// - 中继实测吞吐与媒体标称码率分列；无法归属当前线路时如实标未知；
// - 无痕/临时会话不进入历史、近期聚合、队列或复制缓存。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart' show visibleForTesting;

import 'play_performance.dart';
import 'windows_render_stats.dart';

export 'play_performance.dart';
export 'windows_render_stats.dart';

part 'play_diagnosis_models_part.dart';
part 'play_diagnosis_recorder_part.dart';
part 'play_diagnosis_text_part.dart';
