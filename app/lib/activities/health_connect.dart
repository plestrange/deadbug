/// Importing runs and rides from Health Connect, where Garmin Connect writes
/// them. Android only: elsewhere, imported activities just come from the API.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../history/history.dart' show historyProvider;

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

/// How far back the first import looks.
const firstImport = Duration(days: 30);

/// Garmin can write an activity a while after it ends, and correct it later.
const _overlap = Duration(days: 7);

/// Sends activities from Health Connect to the API: everything since the last
/// import, with some overlap, since sending one again only updates it.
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
  for (var i = 0; i < activities.length; i += 100) {
    await api.post(
      '/activities/import',
      activities.sublist(i, (i + 100).clamp(0, activities.length)),
    );
  }
  await prefs.setInt(_importedUntilKey, now.millisecondsSinceEpoch);
  return activities.length;
}

/// Import, ignoring failures (no signal, not signed in): the next try
/// picks up where the last good one left off.
Future<int> tryImportActivities(ApiClient api, HealthConnect hc) async {
  try {
    return await importActivities(api, hc);
  } catch (e) {
    debugPrint('Health Connect import failed: $e');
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
    say(
      'Runs and rides from Health Connect come into History. Change access '
      'in Health Connect\'s settings.',
    );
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
