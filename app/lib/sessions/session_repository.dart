import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import 'flow.dart';
import 'local_store.dart';
import 'session.dart';

/// Thrown when a workout can't start: no signal and no cached copy of it.
class CantStart implements Exception {
  CantStart(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Sessions on the phone: every change is saved locally first, then uploaded
/// from the outbox when there's signal. Only the phone edits a session, so an
/// upload never conflicts with anything; it just has to arrive.
class SessionRepository {
  SessionRepository(this._api, this._store);

  final ApiClient _api;
  final LocalStore _store;
  final _uploaded = StreamController<String>.broadcast();
  Future<void>? _syncing;
  bool _syncAgain = false;
  Future<void> _outboxTurn = Future.value();

  /// Change the outbox one caller at a time, so a save during an upload can't
  /// be lost between another caller's read and write.
  Future<void> _changeOutbox(void Function(Map<String, OutboxEntry>) change) {
    final turn = _outboxTurn.then((_) async {
      final outbox = await _store.outbox();
      change(outbox);
      await _store.saveOutbox(outbox);
    });
    _outboxTurn = turn.catchError((_) {});
    return turn;
  }

  // Starting

  /// Starts still under way, by workout version.
  final _starting = <String, Future<Session>>{};

  /// Start the workout version [workoutId], from the phone's copy of its
  /// template when there is one. Pauses the running session, if any. A
  /// second tap while it's starting gets the same session, not another.
  Future<Session> start(String workoutId, {DateTime? now}) =>
      _starting[workoutId] ??= _start(workoutId, now: now).whenComplete(() {
        // A block body: returning the removed future would wait on itself.
        _starting.remove(workoutId);
      });

  Future<Session> _start(String workoutId, {DateTime? now}) async {
    final template = await _template(workoutId);
    for (final other in await unfinished()) {
      if (other.isRunning) {
        other.status = 'paused';
        await save(other, sync: false);
      }
    }
    final session = Session.start(template, now: now);
    await save(session);
    return session;
  }

  /// Log the workout version [workoutId] as done as planned, started at
  /// [startedAt]. Unlike [start], it leaves any running session alone.
  Future<Session> logAsPlanned(String workoutId, DateTime startedAt) async {
    final session = Session.start(await _template(workoutId), now: startedAt)
      ..completeAsPlanned();
    await save(session);
    return session;
  }

  /// The phone's copy of a template if it has one, else fetched and kept.
  /// The copy is used even when online, so starting never waits for the API
  /// to wake up. A version never changes, and the copies are re-saved each
  /// time the workouts list loads, which picks up new timer defaults.
  Future<Map<String, dynamic>> _template(String workoutId) async =>
      await _store.template(workoutId) ?? await _fetchTemplate(workoutId);

  Future<Map<String, dynamic>> _fetchTemplate(String workoutId) async {
    try {
      final fresh = await _api.get('/workouts/$workoutId/session-template');
      await _store.saveTemplate(fresh);
      return fresh;
    } on ApiException catch (e) {
      throw CantStart(
        e.statusCode == 0
            ? 'No signal, and this workout isn\'t saved on the phone yet. '
                  'Open it once with signal first.'
            : e.message,
      );
    }
  }

  /// A workout version's template, for showing what's in it. Null when it's
  /// neither on the phone nor reachable.
  Future<Map<String, dynamic>?> templateFor(String workoutId) async {
    try {
      return await _template(workoutId);
    } on CantStart {
      return null;
    }
  }

  /// Cache templates for these workout versions, so they can start offline.
  /// Best effort: stops quietly at the first failure.
  Future<void> cacheTemplates(Iterable<String> workoutIds) async {
    try {
      for (final id in workoutIds) {
        await _store.saveTemplate(
          await _api.get('/workouts/$id/session-template'),
        );
      }
    } on ApiException {
      // Try again next time.
    }
  }

  /// Carry on with a paused session; pauses whichever one was running.
  Future<void> resume(Session session) async {
    for (final other in await unfinished()) {
      if (other.isRunning && other.id != session.id) {
        other.status = 'paused';
        await save(other, sync: false);
      }
    }
    session.status = 'in_progress';
    await save(session);
  }

  // Reading and saving

  Future<Session?> session(String id) async {
    final json = await _store.session(id);
    return json == null ? null : Session.fromJson(json);
  }

  /// Running and paused sessions, the one last worked on first: by the
  /// latest set logged, else when it started.
  Future<List<Session>> unfinished() async =>
      (await _sessions((s) => s.isUnfinished))
        ..sort((a, b) => b.lastActive.compareTo(a.lastActive));

  /// Finished sessions on this phone, most recent first.
  Future<List<Session>> finished() => _sessions((s) => !s.isUnfinished);

  Future<List<Session>> _sessions(bool Function(Session) test) async {
    final all = [
      for (final json in await _store.sessions()) Session.fromJson(json),
    ];
    return all.where(test).toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  /// The API's last list of finished sessions and runs, kept on this phone.
  Future<Map<String, dynamic>?> savedHistory() => _store.history();

  Future<void> saveHistory(Map<String, dynamic> history) =>
      _store.saveHistory(history);

  /// Save a change locally, queue it for upload, and try to upload.
  Future<void> save(Session session, {bool sync = true}) async {
    await _store.saveSession(session.toJson());
    await _changeOutbox((outbox) {
      outbox[session.id] = OutboxEntry(
        revision: (outbox[session.id]?.revision ?? 0) + 1,
      );
    });
    if (sync) unawaited(this.sync());
  }

  /// Delete a session from the server and this phone. Needs signal, so it
  /// can't come back from another device's copy; throws [ApiException]
  /// without it. A session the server never got is just removed here.
  Future<void> delete(String id) async {
    try {
      await _api.delete('/sessions/$id');
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
    }
    // After the server, so a failed delete leaves everything as it was. An
    // upload still in flight is refused now, and its outbox entry is gone.
    await _changeOutbox((outbox) => outbox.remove(id));
    await _store.deleteSession(id);
  }

  // Uploading

  /// Upload everything waiting in the outbox. Safe to call any time. If an
  /// upload is already running, this waits for it and then for one more pass,
  /// so everything saved before the call has been tried when it returns.
  Future<void> sync() {
    if (_syncing != null) {
      _syncAgain = true;
      return _syncing!;
    }
    return _syncing = _syncUntilDone().whenComplete(() => _syncing = null);
  }

  Future<void> _syncUntilDone() async {
    do {
      _syncAgain = false;
      await _upload();
    } while (_syncAgain);
  }

  Future<void> _upload() async {
    for (final MapEntry(key: id, value: entry)
        in (await _store.outbox()).entries) {
      if (entry.error != null) continue; // refused; wait for the next change
      final json = await _store.session(id);
      if (json == null) {
        await _finish(id, entry.revision);
        continue;
      }
      try {
        await _api.put('/sessions/$id', json);
        await _finish(id, entry.revision);
      } on ApiException catch (e) {
        // Refused: the session itself is invalid, so retrying won't help.
        if (e.statusCode == 409 || e.statusCode == 422) {
          await _finish(id, entry.revision, error: e.message);
          continue;
        }
        return; // no signal, server trouble or signed out: try again later
      }
    }
  }

  /// Clear the entry, or record the server's refusal, unless the session
  /// changed again during the upload.
  Future<void> _finish(String id, int revision, {String? error}) =>
      _changeOutbox((outbox) {
        if (outbox[id]?.revision != revision) return;
        if (error == null) {
          outbox.remove(id);
          _uploaded.add(id);
        } else {
          outbox[id] = OutboxEntry(revision: revision, error: error);
        }
      });

  /// The id of each session as its latest change finishes uploading.
  Stream<String> get uploaded => _uploaded.stream;

  /// Sessions waiting to upload, and why any were refused.
  Future<Map<String, OutboxEntry>> pending() => _store.outbox();
}

final localStoreProvider = Provider<LocalStore>((ref) => LocalStore());

/// Running and paused sessions on this phone, the one last worked on first.
final unfinishedSessionsProvider = FutureProvider<List<Session>>(
  (ref) => ref.watch(sessionRepositoryProvider).unfinished(),
);

final sessionRepositoryProvider = Provider<SessionRepository>((ref) {
  final repository = SessionRepository(
    ref.watch(apiClientProvider),
    ref.watch(localStoreProvider),
  );
  // Retry uploads regularly while the app is open.
  final timer = Timer.periodic(
    const Duration(seconds: 30),
    (_) => repository.sync(),
  );
  ref.onDispose(timer.cancel);
  return repository;
});
