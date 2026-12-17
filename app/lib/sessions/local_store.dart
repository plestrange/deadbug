import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// Everything the phone keeps for working without signal, as JSON documents:
/// cached workouts and session templates, sessions, and the upload outbox.
///
/// Backed by shared_preferences: Jetpack DataStore on Android (atomic writes,
/// so a crash can't leave a half-written session) and localStorage on the web.
class LocalStore {
  LocalStore([SharedPreferencesAsync? prefs])
    : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  static const _sessionPrefix = 'session:';
  static const _templatePrefix = 'template:';
  static const _outboxKey = 'outbox';
  static const _workoutsKey = 'workouts';
  static const _exercisesKey = 'exercises';
  static const _scheduleKey = 'schedule';
  static const _bandsKey = 'bands';
  static const _historyKey = 'history';
  static const _noRunPlanDismissedKey = 'no_run_plan_dismissed';
  static const _revisionsKey = 'session_revisions';
  static const _syncedPrefix = 'synced:';
  static const _deviceIdKey = 'device_id';
  static const _knownUnsentKey = 'finished_without_revision';
  static const _pendingSavePrefix = 'pending_save:';

  Future<Map<String, dynamic>?> _read(String key) async {
    final text = await _prefs.getString(key);
    return text == null ? null : jsonDecode(text) as Map<String, dynamic>;
  }

  Future<void> _write(String key, Object value) =>
      _prefs.setString(key, jsonEncode(value));

  // Sessions

  Future<Map<String, dynamic>?> session(String id) =>
      _read('$_sessionPrefix$id');

  Future<void> saveSession(Map<String, dynamic> session) =>
      _write('$_sessionPrefix${session['id']}', session);

  Future<List<Map<String, dynamic>>> sessions() async {
    final keys = await _prefs.getKeys();
    return [
      for (final key in keys.where((k) => k.startsWith(_sessionPrefix)))
        ?await _read(key),
    ];
  }

  Future<void> deleteSession(String id) => _prefs.remove('$_sessionPrefix$id');

  /// Remove these sessions and their [synced] records in one write: DataStore
  /// rewrites its whole file on every change, so one per key would be slow.
  Future<void> deleteSessions(Iterable<String> ids) async {
    final keys = {
      for (final id in ids) ...['$_sessionPrefix$id', '$_syncedPrefix$id'],
    };
    // Never clear() without an allow-list: that removes everything.
    if (keys.isEmpty) return;
    await _prefs.clear(allowList: keys);
  }

  // Session templates, by workout version

  Future<Map<String, dynamic>?> template(String workoutId) =>
      _read('$_templatePrefix$workoutId');

  Future<void> saveTemplate(Map<String, dynamic> template) =>
      _write('$_templatePrefix${template['workout_id']}', template);

  // The workout list, for showing plans without signal

  Future<List<dynamic>?> workouts() async {
    final text = await _prefs.getString(_workoutsKey);
    return text == null ? null : jsonDecode(text) as List<dynamic>;
  }

  Future<void> saveWorkouts(List<dynamic> workouts) =>
      _write(_workoutsKey, workouts);

  // The exercise list, for showing it before the API answers

  Future<List<dynamic>?> exercises() async {
    final text = await _prefs.getString(_exercisesKey);
    return text == null ? null : jsonDecode(text) as List<dynamic>;
  }

  Future<void> saveExercises(List<dynamic> exercises) =>
      _write(_exercisesKey, exercises);

  // The plan (template and changed days), for the Plan tab without signal

  Future<Map<String, dynamic>?> schedule() => _read(_scheduleKey);

  Future<void> saveSchedule(Map<String, dynamic> schedule) =>
      _write(_scheduleKey, schedule);

  /// The ended running plan whose "No running plan" notice was dismissed.
  Future<String?> noRunPlanDismissed() =>
      _prefs.getString(_noRunPlanDismissedKey);

  Future<void> saveNoRunPlanDismissed(String planId) =>
      _prefs.setString(_noRunPlanDismissedKey, planId);

  /// Finished sessions and runs ("sessions", "activities"), as the API last
  /// listed them.
  Future<Map<String, dynamic>?> history() => _read(_historyKey);

  Future<void> saveHistory(Map<String, dynamic> history) =>
      _write(_historyKey, history);

  /// Your sets of bands, as the API last sent them.
  Future<Map<String, dynamic>?> bands() => _read(_bandsKey);

  Future<void> saveBands(Map<String, dynamic> bands) =>
      _write(_bandsKey, bands);

  // Outbox: session id -> the revision waiting to upload, and any error

  Future<Map<String, OutboxEntry>> outbox() async {
    final json = await _read(_outboxKey) ?? {};
    return json.map(
      (id, e) => MapEntry(id, OutboxEntry.fromJson(e as Map<String, dynamic>)),
    );
  }

  Future<void> saveOutbox(Map<String, OutboxEntry> outbox) =>
      _write(_outboxKey, outbox.map((id, e) => MapEntry(id, e.toJson())));

  // Session id -> the server's revision this device last had

  Future<Map<String, int>> revisions() async =>
      ((await _read(_revisionsKey)) ?? {}).cast<String, int>();

  Future<void> saveRevisions(Map<String, int> revisions) =>
      _write(_revisionsKey, revisions);

  /// Each set of session [id] as the server last had it, as far as this phone
  /// knows: set id to [Dropped.fingerprint]. Null if it doesn't know.
  Future<Map<String, String>?> synced(String id) async =>
      (await _read('$_syncedPrefix$id'))?.cast<String, String>();

  Future<void> saveSynced(String id, Map<String, String> sets) =>
      _write('$_syncedPrefix$id', sets);

  Future<void> deleteSynced(String id) => _prefs.remove('$_syncedPrefix$id');

  /// Finished sessions with no server revision when the never-sent check
  /// first ran; null before that.
  Future<Set<String>?> knownUnsent() async =>
      (await _prefs.getStringList(_knownUnsentKey))?.toSet();

  Future<void> saveKnownUnsent(Set<String> ids) =>
      _prefs.setStringList(_knownUnsentKey, ids.toList());

  /// A save not yet finished: everything it writes, in one write, so a save
  /// the app is stopped in the middle of can be finished next time.
  /// One per session, so a save of one can't clear another's.
  Future<List<Map<String, dynamic>>> pendingSaves() async {
    final keys = await _prefs.getKeys();
    return [
      for (final key in keys.where((k) => k.startsWith(_pendingSavePrefix)))
        ?await _read(key),
    ];
  }

  Future<void> savePendingSave(String id, Map<String, dynamic> save) =>
      _write('$_pendingSavePrefix$id', save);

  Future<void> clearPendingSave(String id) =>
      _prefs.remove('$_pendingSavePrefix$id');

  /// This install's id, made the first time it's asked for.
  Future<String> deviceId() async {
    final known = await _prefs.getString(_deviceIdKey);
    if (known != null) return known;
    final made = newDeviceId();
    await _prefs.setString(_deviceIdKey, made);
    return made;
  }
}

String newDeviceId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// A session waiting to upload. [revision] counts local changes, so an upload
/// that finishes after a newer change doesn't clear the newer one.
class OutboxEntry {
  OutboxEntry({required this.revision, this.error, this.status});

  factory OutboxEntry.fromJson(Map<String, dynamic> json) => OutboxEntry(
    revision: json['revision'] as int,
    error: json['error'] as String?,
    status: json['status'] as int?,
  );

  final int revision;

  /// Set when the server refused the session; it won't be retried until the
  /// session changes again.
  final String? error;

  /// The HTTP status the server refused it with, beside [error]. Missing on
  /// refusals saved before it was kept.
  final int? status;

  Map<String, dynamic> toJson() => {
    'revision': revision,
    'error': error,
    'status': status,
  };
}
