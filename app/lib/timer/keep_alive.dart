/// Keeps the workout running with the screen locked.
///
/// Android stops apps it thinks are idle. A foreground service, shown as an
/// ongoing notification with the current timer, tells it this one is in use,
/// and holds a wake lock so timers and sounds keep going. The timer itself
/// runs in the app; the service only keeps it alive.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

bool get _supported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Call once at app start.
void initKeepAlive() {
  if (!_supported) return;
  FlutterForegroundTask.initCommunicationPort();
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'workout_timer',
      channelName: 'Workout timer',
      channelDescription: 'Shows the timer while a workout is running.',
      onlyAlertOnce: true,
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      allowWakeLock: true,
    ),
  );
}

/// Start (or update) the ongoing notification. Failing quietly: the timer
/// still works on screen without it.
Future<void> keepAlive(String title, String text) async {
  if (!_supported) return;
  try {
    await _keepAlive(title, text);
  } catch (e) {
    debugPrint('Keep-alive notification unavailable: $e');
  }
}

Future<void> _keepAlive(String title, String text) async {
  if (await FlutterForegroundTask.isRunningService) {
    await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
    return;
  }
  if (await FlutterForegroundTask.checkNotificationPermission() !=
      NotificationPermission.granted) {
    await FlutterForegroundTask.requestNotificationPermission();
  }
  await FlutterForegroundTask.startService(
    serviceId: 1,
    serviceTypes: [ForegroundServiceTypes.specialUse],
    notificationTitle: title,
    notificationText: text,
    // The beetle cropped to fill the status bar slot; the app icon looks tiny there.
    notificationIcon: const NotificationIcon(
      metaDataName: 'com.plestrange.deadbug.NOTIFICATION_ICON',
    ),
    callback: _startHandler,
  );
}

bool? _screenOn;

/// Keep the screen from dimming while [on], e.g. during a hold, so the
/// countdown stays in view. Failing quietly, like the notification.
Future<void> keepScreenOn(bool on) async {
  if (_screenOn == on) return;
  _screenOn = on;
  try {
    await WakelockPlus.toggle(enable: on);
  } catch (e) {
    debugPrint('Keeping the screen on unavailable: $e');
  }
}

/// Stop the notification, e.g. when the workout is paused or finished.
Future<void> letGo() async {
  if (!_supported) return;
  try {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  } catch (e) {
    debugPrint('Keep-alive notification unavailable: $e');
  }
}

@pragma('vm:entry-point')
void _startHandler() => FlutterForegroundTask.setTaskHandler(_Handler());

/// The service's own handler: nothing to do except bring the app back when
/// the notification is tapped.
class _Handler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
}
