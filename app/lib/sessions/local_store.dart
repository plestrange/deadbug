import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage_keys.dart';
import 'storage_lock_stub.dart'
    if (dart.library.js_interop) 'storage_lock_web.dart';

/// Everything the phone keeps for working without signal, as JSON documents:
/// cached workouts and session templates, sessions, and the upload outbox.
///
/// Backed by shared_preferences: Jetpack DataStore on Android (atomic writes,
/// so a crash can't leave a half-written session) and localStorage on the web.
class LocalStore {
  LocalStore([SharedPreferencesAsync? prefs, this._account])
    : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  /// Whose app writes through this store; null for no check.
  final String? _account;

  /// Whether the device's data is still [_account]'s. An app taken down for
  /// another account may still be finishing a fetch: what it would write
  /// belongs to the last account, so it's dropped.
  Future<bool> _ours() async {
    final owner = await _prefs.getString(_ownerKey);
    return owner == null || owner == _account;
  }

  /// Whether this device's data is [_account]'s, the app's own: nothing is sent
  /// for it otherwise. Always, for a store without an account.
  Future<bool> isOwn() async => _account == null || await _ours();

  /// The switch under way, if any: account writes wait for it.
  static Completer<void>? _switch;

  /// Account writes under way: a switch waits for them.
  static final _writing = <Future<void>>{};

  /// Run [write] if the device's data is still [_account]'s. No write can land
  /// between a switch's clear and its change of owner: one already going
  /// finishes before the switch starts, and one starting during it waits.
  /// [_switch] and [_writing] do that within this app; on the web, the tabs'
  /// storage lock does it across tabs.
  Future<void> _ifOurs(Future<void> Function() write) async {
    if (_account == null) return write();
    for (var running = _switch; running != null; running = _switch) {
      await running.future;
    }
    final writing = withStorageLock(exclusive: false, () async {
      if (await _ours()) await write();
    });
    _writing.add(writing);
    try {
      await writing;
    } finally {
      _writing.remove(writing);
    }
  }

  static const _sessionPrefix = 'session:';
  static const _templatePrefix = 'template:';
  static const _outboxKey = 'outbox';
  static const _workoutsKey = 'workouts';
  static const _exercisesKey = 'exercises';
  static const _scheduleKey = 'schedule';
  static const _bandsKey = 'bands';
  static const _historyKey = 'history';
  static const _loopsKey = 'loops';
  static const _mapKeyKey = 'map_key';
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

  Future<void> _write(String key, Object value) async {
    await _ifOurs(() => _prefs.setString(key, jsonEncode(value)));
  }

  Future<void> _remove(String key) async {
    await _ifOurs(() => _prefs.remove(key));
  }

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

  Future<void> deleteSession(String id) => _remove('$_sessionPrefix$id');

  /// Remove these sessions and their [synced] records in one write: DataStore
  /// rewrites its whole file on every change, so one per key would be slow.
  Future<void> deleteSessions(Iterable<String> ids) async {
    final keys = {
      for (final id in ids) ...['$_sessionPrefix$id', '$_syncedPrefix$id'],
    };
    // Never clear() without an allow-list: that removes everything.
    if (keys.isEmpty) return;
    await _ifOurs(() => _prefs.clear(allowList: keys));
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

  Future<void> saveNoRunPlanDismissed(String planId) async {
    await _ifOurs(() => _prefs.setString(_noRunPlanDismissedKey, planId));
  }

  /// Finished sessions and runs ("sessions", "activities"), as the API last
  /// listed them.
  Future<Map<String, dynamic>?> history() => _read(_historyKey);

  Future<void> saveHistory(Map<String, dynamic> history) =>
      _write(_historyKey, history);

  /// Your sets of bands, as the API last sent them.
  Future<Map<String, dynamic>?> bands() => _read(_bandsKey);

  Future<void> saveBands(Map<String, dynamic> bands) =>
      _write(_bandsKey, bands);

  /// Your running loops, as the API last sent them.
  Future<List<dynamic>?> loops() async {
    final text = await _prefs.getString(_loopsKey);
    return text == null ? null : jsonDecode(text) as List<dynamic>;
  }

  Future<void> saveLoops(List<dynamic> loops) => _write(_loopsKey, loops);

  /// The map company's key, as the API last gave it.
  Future<String?> mapKey() => _prefs.getString(_mapKeyKey);

  Future<void> saveMapKey(String? key) => key == null
      ? _remove(_mapKeyKey)
      : _ifOurs(() => _prefs.setString(_mapKeyKey, key));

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

  Future<void> deleteSynced(String id) => _remove('$_syncedPrefix$id');

  /// Finished sessions with no server revision when the never-sent check
  /// first ran; null before that.
  Future<Set<String>?> knownUnsent() async =>
      (await _prefs.getStringList(_knownUnsentKey))?.toSet();

  Future<void> saveKnownUnsent(Set<String> ids) async {
    await _ifOurs(() => _prefs.setStringList(_knownUnsentKey, ids.toList()));
  }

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

  Future<void> clearPendingSave(String id) => _remove('$_pendingSavePrefix$id');

  /// One of the account's settings from storage_keys.dart, as the server or a
  /// tap last set it.
  Future<void> saveSetting(String key, String value) async {
    await _ifOurs(() => _prefs.setString(key, value));
  }

  /// This install's id, made the first time it's asked for.
  Future<String> deviceId() async {
    final known = await _prefs.getString(_deviceIdKey);
    if (known != null) return known;
    final made = newDeviceId();
    await _prefs.setString(_deviceIdKey, made);
    return made;
  }

  // Whose data this is

  static const _ownerKey = 'local_owner';
  static const _asidePrefix = 'aside:';

  /// An account's own record of its workouts: kept aside for it while someone
  /// else is signed in, since some may not have uploaded yet.
  static bool _isAccountData(String key) =>
      key.startsWith(_sessionPrefix) ||
      key.startsWith(_syncedPrefix) ||
      key.startsWith(_pendingSavePrefix) ||
      const {_outboxKey, _revisionsKey, _knownUnsentKey}.contains(key);

  /// Copies of an account's things from the server, and settings tied to its
  /// exercises and folders: cleared on a switch, and fetched again.
  static bool _isAccountCopy(String key) =>
      key.startsWith(_templatePrefix) ||
      key.startsWith(foldedFoldersPrefix) ||
      const {
        _workoutsKey,
        _exercisesKey,
        _scheduleKey,
        _bandsKey,
        _historyKey,
        _loopsKey,
        _mapKeyKey,
        _noRunPlanDismissedKey,
        weightUnitKey,
        distanceUnitKey,
        weightSettingsKey,
        barsByExerciseKey,
      }.contains(key);

  /// Keys that belong to this device whoever is signed in: they stay through a
  /// switch. Prefixes end in ':' or '_'.
  @visibleForTesting
  static const deviceKeys = {
    _ownerKey,
    _asidePrefix,
    _deviceIdKey,
    'theme_mode',
    'plan_reminder_minute',
    'plan_reminder_refreshed_at',
    'cues_muted',
    'spoken_cues',
    'run_plan_view',
    'error_log',
    'error_log_line:',
    'error_log_last_seen',
    // Health Connect holds the phone's activities, not an account's.
    'health_connect_imported_until',
    'health_connect_seen',
    'health_connect_import_failed',
    'health_connect_traced',
  };

  /// What a switch does with [key]: keeps it aside, clears it, or leaves it.
  @visibleForTesting
  static String kindOf(String key) => _isAccountData(key)
      ? 'aside'
      : _isAccountCopy(key)
      ? 'cleared'
      : 'kept';

  /// Make this device's data [account]'s, before anything reads it.
  ///
  /// The first account to sign in owns what's here already. When another one
  /// signs in, the last one's workouts (unsent ones included) are kept aside
  /// under its id, its copies from the server are cleared, and anything kept
  /// aside for [account] earlier comes back, to upload now. Device settings
  /// ([deviceKeys]) stay.
  ///
  /// Each step can be repeated, so a crash part way is finished next time:
  /// keys are copied before the originals go, the owner changes only once the
  /// last account's data is put away, and putting [account]'s back runs every
  /// time.
  Future<void> useAccount(String account) async {
    for (var running = _switch; running != null; running = _switch) {
      await running.future;
    }
    final mine = _switch = Completer<void>();
    try {
      await Future.wait([for (final w in _writing) w.catchError((_) {})]);
      await withStorageLock(exclusive: true, () => _switchTo(account));
    } finally {
      _switch = null;
      mine.complete();
    }
  }

  Future<void> _switchTo(String account) async {
    final owner = await _prefs.getString(_ownerKey);
    if (owner != null && owner != account) {
      final all = await _prefs.getAll();
      final moved = <String>{};
      for (final MapEntry(:key, :value) in all.entries) {
        if (_isAccountData(key)) {
          await _set('$_asidePrefix$owner:$key', value);
          moved.add(key);
        }
      }
      final gone = {...moved, ...all.keys.where(_isAccountCopy)};
      if (gone.isNotEmpty) await _prefs.clear(allowList: gone);
    }
    if (owner != account) await _prefs.setString(_ownerKey, account);
    final mine = '$_asidePrefix$account:';
    final restored = <String>{};
    for (final MapEntry(:key, :value) in (await _prefs.getAll()).entries) {
      if (key.startsWith(mine)) {
        await _set(key.substring(mine.length), value);
        restored.add(key);
      }
    }
    if (restored.isNotEmpty) await _prefs.clear(allowList: restored);
  }

  Future<void> _set(String key, Object? value) => switch (value) {
    final String v => _prefs.setString(key, v),
    final bool v => _prefs.setBool(key, v),
    final int v => _prefs.setInt(key, v),
    final double v => _prefs.setDouble(key, v),
    final List<String> v => _prefs.setStringList(key, v),
    // Throw rather than lose it: the original is removed once copied.
    _ => throw StateError("Can't move $key: a ${value.runtimeType}"),
  };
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
