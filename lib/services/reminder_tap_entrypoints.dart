import 'package:flutter/services.dart';
import 'package:inkpaper/services/reminder_tap_payload.dart';

/// 原生侧两条通知点击通道的生产入口。
///
/// 热启动直推（`openNote`）与冷启动补投（`getInitialPayload`）以前各自写着
/// 「解析 → 延迟 → 导航 → 清提醒」：两套延迟回调互不知情，冷启动那次因为要
/// 等首页加载（1s），反而可能比后来的热启动点击（500ms）更晚落地，把用户从
/// 刚打开的新笔记拽回旧笔记。
///
/// 现在两条通道都只做一件事：把载荷和自己的等待时间交给同一个
/// [ReminderTapCoordinator]。令牌去重、先后顺序、导航与提醒清理全在
/// coordinator 内部完成，`main.dart` 与测试调用的是同一份逻辑。
class ReminderTapEntrypoints {
  ReminderTapEntrypoints({
    required this.coordinator,
    required this.channel,
  });

  final ReminderTapCoordinator coordinator;

  /// 原生闹钟 / 通知通道（`Config.AppConfig.channelNativeAlarm`）。
  final MethodChannel channel;

  /// 冷启动载荷的通道方法名；原生侧把它一次取走并清空。
  static const String initialPayloadMethod = 'getInitialPayload';

  /// 热启动：用户点通知，原生直推 `openNote`。
  ///
  /// 等待界面就绪的时长由 [ReminderTapCoordinator.hotTapDelay] 决定。
  Future<bool> handleOpenNote(Object? arguments) {
    return coordinator.handle(
      arguments,
      delay: ReminderTapCoordinator.hotTapDelay,
    );
  }

  /// 冷启动：进程被通知点起来，原生把这次点击缓存下来，由这里取走一次。
  ///
  /// 等待应用初始化的时长由 [ReminderTapCoordinator.coldStartTapDelay] 决定。
  /// 载荷取不到（平台不支持、通道异常）时按「没有点击」处理，返回 `false`。
  Future<bool> handleColdStartPayload() async {
    final payload = await channel.invokeMethod<Object?>(initialPayloadMethod);
    return coordinator.handle(
      payload,
      delay: ReminderTapCoordinator.coldStartTapDelay,
    );
  }
}
