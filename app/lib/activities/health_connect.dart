/// Importing runs and rides from Health Connect, where Garmin Connect writes
/// them. Android only: elsewhere, imported activities just come from the API.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../errors/error_log.dart';
import '../history/history.dart' show historyProvider;
import '../providers.dart' show distanceUnitKey;
import 'activity.dart';

/// The phone's Health Connect, through MainActivity.kt.
class HealthConnect {
  const HealthConnect();

  static const _channel = MethodChannel('deadbug/health_connect');

  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// "available", "update_required" or "unavailable".
  Future<String> status() async =>
      supported ? await _channel.invokeMethod<String>('status') ?? '' : '';

  Future<bool> hasPermissions() async =>
      supported &&
      (await _channel.invokeMethod<bool>('hasPermissions') ?? false);

  /// Shows Health Connect's prompt; true if everything was allowed.
  Future<bool> requestPermissions() async =>
      await _channel.invokeMethod<bool>('requestPermissions') ?? false;

  /// Whether it can read with the app closed: "on", "off" (could be
  /// allowed) or "unavailable" on this phone.
  Future<String> backgroundStatus() async => supported
      ? await _channel.invokeMethod<String>('backgroundStatus') ?? ''
      : 'unavailable';

  /// Start the import every 15 minutes if it's allowed, else stop it.
  Future<void> scheduleBackground() async {
    if (supported) await _channel.invokeMethod('scheduleBackground');
  }

  /// One notification per item: id, title, text and route.
  Future<void> notifyImported(List<Map<String, String>> items) =>
      _channel.invokeMethod('notifyImported', items);

  /// Android's "allow notifications" prompt, if not allowed yet.
  Future<void> requestNotifications() async {
    if (await FlutterForegroundTask.checkNotificationPermission() !=
        NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
  }

  /// Calls [tapped] when a notification is tapped while the app is already
  /// open: Android may not resume it, so nothing else would look.
  void onRouteTapped(void Function() tapped) {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'routeTapped') tapped();
    });
  }

  /// Where a tapped notification wants to go, once; null if nowhere.
  Future<String?> takeRoute() async =>
      supported ? await _channel.invokeMethod<String>('takeRoute') : null;

  /// Runs and rides that ended after [since], as the API's ActivityIn.
  Future<List<Map<String, dynamic>>> read(DateTime since) async {
    final json = await _channel.invokeMethod<String>('read', {
      'since': since.millisecondsSinceEpoch,
    });
    return (jsonDecode(json ?? '[]') as List).cast<Map<String, dynamic>>();
  }
}

final healthConnectProvider = Provider((ref) => const HealthConnect());

/// Whether this phone imports from Health Connect: it's there and allowed.
final healthConnectConnectedProvider = FutureProvider<bool>((ref) async {
  final hc = ref.watch(healthConnectProvider);
  try {
    return await hc.status() == 'available' && await hc.hasPermissions();
  } on PlatformException {
    return false;
  }
});

const _importedUntilKey = 'health_connect_imported_until';

/// The activities you've been told about, or that were there before, so
/// each new one gets one notification.
const _seenKey = 'health_connect_seen';

/// How far back the first import looks.
const firstImport = Duration(days: 30);

/// Garmin can write an activity a while after it ends, and correct it later.
const _overlap = Duration(days: 7);

/// Sends activities from Health Connect to the API: everything since the last
/// import, with some overlap, since sending one again only updates it.
/// Anything the API hadn't sent back before gets a notification.
/// Returns how many were sent; 0 if Health Connect isn't connected.
Future<int> importActivities(ApiClient api, HealthConnect hc) async {
  if (!await hc.hasPermissions()) return 0;
  final prefs = SharedPreferencesAsync();
  final now = DateTime.now();
  final last = await prefs.getInt(_importedUntilKey);
  final since = last == null
      ? now.subtract(firstImport)
      : DateTime.fromMillisecondsSinceEpoch(last).subtract(_overlap);
  final activities = await hc.read(since);
  await _logTraces(prefs, activities);
  for (final a in activities) {
    if (a['heart_rate'] case final List<dynamic> readings) {
      a['heart_rate'] = thinHeartRate(readings);
    }
  }
  final imported = <ActivitySummary>[];
  for (var i = 0; i < activities.length; i += 100) {
    final batch = activities.sublist(i, (i + 100).clamp(0, activities.length));
    final dynamic saved;
    try {
      saved = await api.post('/activities/import', batch);
    } on ApiException catch (e) {
      throw refusedImport(e, batch) ?? e;
    }
    imported.addAll([
      for (final a in saved as List)
        ActivitySummary.fromJson(a as Map<String, dynamic>),
    ]);
  }
  await prefs.setInt(_importedUntilKey, now.millisecondsSinceEpoch);
  await prefs.remove(_failedKey);
  await _tell(prefs, hc, imported);
  return activities.length;
}

/// When the API refuses one activity, it refuses the whole batch, and the
/// same activity is sent again on every try. Say which one and what's wrong
/// with it, so it can be found in Health Connect.
@visibleForTesting
ApiException? refusedImport(ApiException e, List<Map<String, dynamic>> batch) {
  if (e.statusCode != 422) return null;
  final where = e.where;
  if (where == null || where.length < 2 || where[0] != 'body') return null;
  final index = where[1];
  if (index is! int || index < 0 || index >= batch.length) return null;
  final a = batch[index];
  final field = where.skip(2).join('.');
  return ApiException(
    e.statusCode,
    '${e.message} (${field.isEmpty ? 'activity' : field}) in the '
    '${a['sport']} from ${a['source_app']} started ${a['started_at']}',
    where: where,
  );
}

/// The fewest seconds between heart-rate readings sent: the chart is a few
/// hundred points wide, and a watch can write one a second.
const heartRateGap = 5;

/// At most one reading every [heartRateGap] seconds, so a long ride stays
/// well inside what the API keeps (a day is 17,280).
@visibleForTesting
List<dynamic> thinHeartRate(List<dynamic> readings) {
  final out = <dynamic>[];
  int? last;
  for (final r in readings) {
    final t = (r as List)[0] as int;
    if (last != null && t - last < heartRateGap) continue;
    out.add(r);
    last = t;
  }
  return out;
}

/// TEMPORARY (Dec 2026): the last trace logged for each recent run.
const _tracedKey = 'health_connect_traced';

/// TEMPORARY (Dec 2026): the reader adds a trace for runs that just ended, to
/// see how Garmin fills them in. Strip it, as the API doesn't take it, and log
/// it when it differs from last time, so the Error log's 50 lines aren't
/// filled with repeats.
Future<void> _logTraces(
  SharedPreferencesAsync prefs,
  List<Map<String, dynamic>> activities,
) async {
  final saved = await prefs.getString(_tracedKey);
  final last = saved == null
      ? <String, dynamic>{}
      : jsonDecode(saved) as Map<String, dynamic>;
  final now = <String, String>{};
  for (final a in activities) {
    if (a.remove('_trace') case {
      'id': final String id,
      'read': final String read,
      'state': final String state,
    }) {
      now[id] = state;
      if (last[id] != state) {
        await errorLog.record(
          'async',
          'Health Connect trace (temporary): $id read $read | $state',
          null,
        );
      }
    }
  }
  await prefs.setString(_tracedKey, jsonEncode(now));
}

/// Notify about the ones not seen before. The first time, everything
/// already there counts as seen: no flood of old runs.
Future<void> _tell(
  SharedPreferencesAsync prefs,
  HealthConnect hc,
  List<ActivitySummary> imported,
) async {
  final seen = await prefs.getStringList(_seenKey);
  final fresh = seen == null
      ? const <ActivitySummary>[]
      : [
          for (final a in imported)
            if (!seen.contains(a.id)) a,
        ];
  // Only the last few weeks come back each time, so a few hundred is plenty.
  await prefs.setStringList(
    _seenKey,
    {for (final a in imported) a.id, ...?seen}.take(500).toList(),
  );
  if (fresh.isEmpty) return;
  final unit = await prefs.getString(distanceUnitKey) ?? 'km';
  await hc.notifyImported([for (final a in fresh) importNotice(a, unit)]);
}

/// e.g. "Run imported", "5.20 km in 28:14"
@visibleForTesting
Map<String, String> importNotice(ActivitySummary a, String unit) => {
  'id': a.id,
  'title': '${a.name} imported',
  'text': a.distanceM == null
      ? formatDuration(a.durationS)
      : '${formatDistance(a.distanceM!, unit)} in ${formatDuration(a.durationS)}',
  'route': '/history/activities/${a.id}',
};

/// The last import failure written to the Error log, so a stuck import
/// shows up once rather than every 15 minutes. Cleared by a good import;
/// logged again if its line is no longer in the log.
const _failedKey = 'health_connect_import_failed';

/// Import, carrying on after failures: the next try picks up where the last
/// good one left off. No signal is expected and passes quietly; anything
/// else may repeat on every try, so it goes in the Error log, once.
Future<int> tryImportActivities(ApiClient api, HealthConnect hc) async {
  try {
    return await importActivities(api, hc);
  } catch (e, stack) {
    debugPrint('Health Connect import failed: $e');
    if (e is ApiException && e.isTemporary) return 0;
    final message = 'Run import failed: $e';
    final prefs = SharedPreferencesAsync();
    try {
      // The background import has an engine of its own, and a write from the
      // open app at the same moment can drop its line: only skip it when it
      // really is in the log.
      final noted =
          await prefs.getString(_failedKey) == message &&
          (await errorLog.entries()).any((e) => e.message == message);
      if (!noted) {
        await errorLog.record('async', message, stack);
        await prefs.setString(_failedKey, message);
      }
    } catch (e) {
      debugPrint('Could not note the failed import: $e');
    }
    return 0;
  }
}

/// Asks for Health Connect access, then imports straight away.
Future<void> connectHealthConnect(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));
  final hc = ref.read(healthConnectProvider);
  if (await ref.read(healthConnectConnectedProvider.future)) {
    var background = await hc.backgroundStatus();
    if (background == 'off') {
      await hc.requestPermissions();
      background = await hc.backgroundStatus();
      if (background == 'on') await _startNotifying(hc);
    }
    say(switch (background) {
      'on' =>
        'Runs and rides from Health Connect come into History, and you get a '
            'notification when one arrives. Change access in Health Connect\'s '
            'settings.',
      'off' =>
        'Without background access, runs and rides only come in when you '
            'open Dead Bug.',
      _ =>
        'Runs and rides from Health Connect come into History when you open '
            'Dead Bug. This phone can\'t check in the background.',
    });
    return;
  }
  switch (await hc.status()) {
    case 'available':
      break;
    case 'update_required':
      return say('Update Health Connect first, then try again.');
    default:
      return say('Health Connect isn\'t on this phone.');
  }
  final allowed = await hc.requestPermissions();
  ref.invalidate(healthConnectConnectedProvider);
  if (!allowed) {
    return say('Deadbug needs every Health Connect permission to import runs.');
  }
  if (await hc.backgroundStatus() == 'on') await _startNotifying(hc);
  say('Connected. Importing runs and rides…');
  try {
    final n = await importActivities(ref.read(apiClientProvider), hc);
    ref.invalidate(historyProvider);
    say(
      n == 0
          ? 'Connected. No runs or rides in the last 30 days yet.'
          : 'Imported $n ${n == 1 ? 'activity' : 'activities'} into History.',
    );
  } catch (e) {
    say('Connected, but the import failed. It\'ll try again next time.');
  }
}

/// The import every 15 minutes, and permission to say what it found.
Future<void> _startNotifying(HealthConnect hc) async {
  await hc.requestNotifications();
  await hc.scheduleBackground();
}

/// Go where a tapped "Run imported" notification points, if anywhere.
Future<void> followNotification(
  HealthConnect hc,
  void Function(String route) go,
) async {
  final route = await hc.takeRoute();
  if (route != null) go(route);
}

/// The background import, with what it needs passed in: [signIn] restores
/// whoever is signed in; [reminders] then hands over the latest plan for the
/// morning reminder. Always ends with [done], or ImportWorker.kt waits
/// out its 5 minutes.
Future<void> backgroundImportWith({
  required Future<void> Function() signIn,
  required bool Function() signedIn,
  required Future<void> Function() import,
  required Future<void> Function() done,
  Future<void> Function()? reminders,
}) async {
  try {
    await signIn();
    if (!signedIn()) return;
    try {
      await import();
    } catch (e) {
      debugPrint('Background import failed: $e');
    }
    // A failed import doesn't stop the reminder's refresh.
    if (reminders != null) await reminders();
  } catch (e) {
    debugPrint('Background import failed: $e');
  } finally {
    await done();
  }
}
