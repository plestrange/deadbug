/// The morning reminder of today's plan: a time set on this phone, and each
/// upcoming day's text handed to Android, which shows it with the app closed.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers.dart';
import 'plan.dart';
import 'plan_providers.dart';

/// How many days ahead are handed over: if the app isn't opened for longer,
/// the reminders stop until it is.
const reminderDays = 14;

const _key = 'plan_reminder_minute';

/// When to remind, on this phone; null for off (the default).
class ReminderTime extends AsyncNotifier<TimeOfDay?> {
  @override
  Future<TimeOfDay?> build() async {
    try {
      final minute = await SharedPreferencesAsync().getInt(_key);
      return minute == null
          ? null
          : TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
    } catch (_) {
      return null;
    }
  }

  Future<void> set(TimeOfDay? time) async {
    state = AsyncData(time);
    if (time != null) await _askToNotify();
    try {
      final prefs = SharedPreferencesAsync();
      time == null
          ? await prefs.remove(_key)
          : await prefs.setInt(_key, time.hour * 60 + time.minute);
    } catch (_) {
      // Not remembered; still right while the app is open.
    }
  }

  Future<void> _askToNotify() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      if (await FlutterForegroundTask.checkNotificationPermission() !=
          NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
    } on MissingPluginException {
      // Tests.
    }
  }
}

final reminderTimeProvider = AsyncNotifierProvider<ReminderTime, TimeOfDay?>(
  ReminderTime.new,
);

/// e.g. "PT + Legs · Run 5.00 km"; null with nothing planned.
String? reminderText(List<PlanItem> items, String unit) {
  final active = [
    for (final i in items)
      if (i.active) i.planned.label(unit),
  ];
  return active.isEmpty ? null : active.join(' · ');
}

/// Each day's text from [today], by yyyy-mm-dd, leaving out empty days.
Map<String, String> reminderTexts(
  Schedule schedule,
  DateTime today,
  String unit,
) => {
  for (var n = 0; n < reminderDays; n++)
    formatDate(addDays(today, n)): ?reminderText(
      schedule.itemsOn(addDays(today, n)),
      unit,
    ),
};

const _channel = MethodChannel('deadbug/plan');

/// Keeps Android's copy up to date whenever the plan, the time or the unit
/// changes. Watched by the tabs, so it runs while the app is open.
final reminderSyncProvider = Provider<void>((ref) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  final time = ref.watch(reminderTimeProvider);
  final schedule = ref.watch(scheduleProvider).value;
  final today = ref.watch(todayProvider);
  final unit = ref.watch(distanceUnitProvider).value ?? 'km';
  if (!time.hasValue || (time.value != null && schedule == null)) return;
  unawaited(
    _sendReminders(time.value, schedule, today, unit).catchError((_) => null),
  );
});

Future<void> _sendReminders(
  TimeOfDay? t,
  Schedule? schedule,
  DateTime today,
  String unit,
) => _channel.invokeMethod('setReminders', {
  'minute': t == null ? null : t.hour * 60 + t.minute,
  'days': t == null || schedule == null
      ? <String, String>{}
      : reminderTexts(schedule, today, unit),
});

/// From the 15-minute background job, with the app closed: hand Android the
/// plan as the API has it now, so the morning reminder shows changes made on
/// another device. Nothing to do with the reminder off.
Future<void> refreshReminders(ProviderContainer c) async {
  final t = await c.read(reminderTimeProvider.future);
  if (t == null) return;
  await c.read(scheduleProvider.future); // the phone's copy first
  await c.read(scheduleProvider.notifier).refresh(); // then the API's
  final schedule = c.read(scheduleProvider).value;
  final unit = await c.read(distanceUnitProvider.future);
  await _sendReminders(t, schedule, c.read(todayProvider), unit);
}
