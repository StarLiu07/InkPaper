import 'dart:async';

import 'package:flutter/services.dart';
import 'package:inkpaper/services/reminder_save_entrypoints.dart';
import 'package:inkpaper/services/reminder_tap_entrypoints.dart';
import 'package:inkpaper/services/reminder_tap_payload.dart';
import 'package:inkpaper/utils/shared_payload_utils.dart';

/// 首帧之后发出的三项冷启动载荷探测。
///
/// 三件事的代价差别很大：分享与深链只是取一次载荷、看一眼内容，几百微秒
/// 就结束；通知点击却要等首页把笔记加载出来（[ReminderTapCoordinator.
/// coldStartTapDelay]，1 秒）才导航，导航后还要回库清提醒。以前三者串在一
/// 起 `await`，通知点击那 1 秒会结结实实地叠在分享 / 深链的延迟之前——
/// 用户从微信分享进来，要等一秒多才看到编辑器。
///
/// 现在通知点击只是「发出去就不管」，分享与深链的载荷读取立刻开始；三者
/// 各自的延迟导航互不阻塞。
///
/// 深链的取用不在这里做：缓存是队列、取用期间推送进来的点击要排在缓存之后、
/// 单条跳转失败不能连累后面的，这些都在 `DeepLinkEntrypoints` 里。这里只负责
/// 按顺序触发它，避免两处各读一遍 `getInitialDeepLink`。
class ColdStartProbes {
  ColdStartProbes({
    required this.reminderTaps,
    required this.reminderSaves,
    required this.channel,
    required this.onSharedContent,
    required this.onColdStartDeepLink,
    this.shareDelay = defaultShareDelay,
  });

  /// 通知点击的两个入口（冷启动待取 / 就绪后直推）共用的那一个。
  final ReminderTapEntrypoints reminderTaps;

  /// 提醒记录保存的两个入口共用的那一个。与通知点击同理：这里只是把取用
  /// 发出去，不等它落库，免得旧触发记录拖慢分享与深链。
  final ReminderSaveEntrypoints reminderSaves;

  /// 原生闹钟 / 通知通道（`Config.AppConfig.channelNativeAlarm`），用于读
  /// 分享的冷启动载荷。
  final MethodChannel channel;

  /// 取到分享内容后怎么落地（生产里是跳首页并带上 `sharedContent`）。
  final void Function(String content) onSharedContent;

  /// 取用深链缓存并交付（生产里是 `DeepLinkEntrypoints.handleColdStartPayload`）。
  ///
  /// 返回实际交付了几条；本类不关心数字，只负责调用与吞掉异常。
  final Future<int> Function() onColdStartDeepLink;

  /// 分享内容读出来后等多久再跳，让首页有时间铺开。
  final Duration shareDelay;

  static const Duration defaultShareDelay = Duration(milliseconds: 700);

  static const String sharedPayloadMethod = 'getInitialSharedPayload';

  /// 依次发出三项探测。通知点击不 await，另外两项顺序取载荷。
  Future<void> run() async {
    // 通知点击：原生侧先缓存，由这里一次取走。载荷可能是新格式（带字符串
    // ID 与点击令牌）或老格式裸 int，老格式且内存映射已空时安全回退，不导航。
    // 与热启动入口共用 coordinator：同一令牌只处理一次，且先到但后跳的
    // 冷启动点击不会覆盖随后到达的新点击。
    //
    // 这里刻意不 await：它内部要等 1 秒才导航，等它会拖慢下面两项。
    unawaited(
      reminderTaps.handleColdStartPayload().catchError((Object _) => false),
    );

    // 提醒记录保存：同样是「发出去就不管」。闹钟可能是在应用被杀之后响的，
    // 那次触发的记录要等 Flutter 起来才补得上；让它挡在分享 / 深链前面，
    // 用户从分享进来就会多等一段完全没有必要的落库时间。
    unawaited(
      reminderSaves.handleColdStartPayload().catchError((Object _) => 0),
    );

    try {
      final initialSharedPayload =
          await channel.invokeMethod<Object?>(sharedPayloadMethod);
      final initialSharedContent = sharedPayloadToContent(initialSharedPayload);
      if (initialSharedContent != null &&
          initialSharedContent.trim().isNotEmpty) {
        unawaited(
          Future<void>.delayed(shareDelay, () {
            onSharedContent(initialSharedContent);
          }),
        );
      }
    } on Object catch (_) {
      // Cold-start share payload is optional and Android-only.
    }

    try {
      await onColdStartDeepLink();
    } on Object catch (_) {
      // Cold-start deep link is optional and may be unavailable on some platforms.
    }
  }
}
