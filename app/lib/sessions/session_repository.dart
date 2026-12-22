import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../errors/error_log.dart';
import '../messenger.dart';
import 'dropped.dart';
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

/// Sessions on this device: every change is saved locally first, then
/// uploaded from the outbox when there's signal.
///
/// A workout can be handed between devices (started on the web, carried on
/// on the phone), one device at a time. Each upload says which server
/// revision it builds on; if another device saved since, the server refuses
/// it and this device takes the server's copy instead. [pull] brings in
/// workouts started, carried on or finished elsewhere.
class SessionRepository {
  SessionRepository(
    this._api,
    this._store, {
    this.onRefused,
    this.onDropped,
    this.sharedWithOtherTabs = kIsWeb,
    this.otherTabGrace = const Duration(seconds: 10),
  });

  /// How long another tab's save could still be going.
  final Duration otherTabGrace;

  /// On the web, other tabs use the same storage, each with its own lock.
  final bool sharedWithOtherTabs;

  final ApiClient _api;
  final LocalStore _store;

  /// Told when the server refuses a session, with a line for the error log.
  final void Function(String message)? onRefused;

  /// Told when another device's copy replaces changes here not yet uploaded.
  final void Function(Dropped dropped)? onDropped;

  final _dropped = <String, Dropped>{};

  /// What the last replacement of [id] by the server's copy dropped, if it
  /// dropped anything.
  Dropped? lastDropped(String id) => _dropped[id];
  final _uploaded = StreamController<String>.broadcast();
  final _replaced = StreamController<String>.broadcast();
  Future<void>? _syncing;
  bool _syncAgain = false;
  Future<void> _turn = Future.value();
  var _closing = false;
  var _closed = false;

  /// Stop for good, before another account's data takes this one's place: no
  /// new uploads, and once what's running has finished (writing to this
  /// account's keys, while they're still its), nothing more is written.
  Future<void> close() async {
    _closing = true;
    Future<void>? seen;
    while (_syncing != null || !identical(seen, _turn)) {
      seen = _turn;
      await _syncing?.catchError((_) {});
      await seen;
    }
    _closed = true;
  }

  /// Run [body] one caller at a time, so a save during an upload or a pull
  /// can't be lost between another caller's read and write.
  Future<void> _locked(Future<void> Function() body) {
    if (_closed) {
      return Future.error(
        StateError('Not saved: the account it belonged to has signed out.'),
      );
    }
    final turn = _turn.then((_) => body());
    _turn = turn.catchError((_) {});
    return turn;
  }

  Future<void> _changeOutbox(void Function(Map<String, OutboxEntry>) change) =>
      _locked(() async {
        final outbox = await _store.outbox();
        change(outbox);
        await _store.saveOutbox(outbox);
      });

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
      final fresh = await _api.get(
        '/workouts/$workoutId/session-template',
      ) as Map<String, dynamic>;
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
          (await _api.get('/workouts/$id/session-template'))
              as Map<String, dynamic>,
        );
      }
    } on ApiException {
      // Try again next time.
    }
  }

  /// Like [cacheTemplates], but only for workout versions not yet on the
  /// phone: a version's copy changes only with timer defaults, which the
  /// workouts list picks up.
  Future<void> cacheMissingTemplates(Iterable<String> workoutIds) async {
    final missing = [
      for (final id in workoutIds)
        if (await _store.template(id) == null) id,
    ];
    if (missing.isNotEmpty) await cacheTemplates(missing);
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
  ///
  /// [basedOn] is the copy fetched from the server that the change was made
  /// to (editing a past workout), when it wasn't this phone's own; its
  /// [Session.serverRevision] and sets become what the upload builds on. The upload then builds on that copy: if another
  /// device saved since, the server refuses it, rather than this phone's
  /// older idea of the session deciding, or no idea at all overwriting it.
  Future<void> save(
    Session session, {
    bool sync = true,
    Session? basedOn,
  }) async {
    // The write and its outbox entry together, inside the lock: a reload
    // between them would see nothing queued and replace this change with the
    // server's copy, which the queued upload would then send. And all of it
    // noted in one write first: if the app is stopped partway, the next open
    // finishes it ([finishStoppedSave]).
    await _locked(() async {
      final save = {
        'at': DateTime.now().toUtc().toIso8601String(),
        'session': session.toJson(),
        if (basedOn?.serverRevision case final revision?) ...{
          'revision': revision,
          'synced': Dropped.fingerprints(basedOn!),
        },
      };
      await _store.savePendingSave(session.id, save);
      try {
        await _apply(save);
      } finally {
        // Done, or failed with the app still running (which the caller
        // hears about): either way not one to finish at the next open, by
        // when it could be older than what's here.
        await _store.clearPendingSave(session.id);
      }
    });
    if (sync) unawaited(this.sync());
  }

  /// Write what [save] noted. Each write is safe to repeat.
  Future<void> _apply(Map<String, dynamic> save) async {
    final session = save['session'] as Map<String, dynamic>;
    final id = session['id'] as String;
    await _store.saveSession(session);
    if (save['revision'] case final int revision) {
      final revisions = await _store.revisions();
      revisions[id] = revision;
      await _store.saveRevisions(revisions);
      await _store.saveSynced(
        id,
        (save['synced'] as Map<String, dynamic>).cast<String, String>(),
      );
    }
    final outbox = await _store.outbox();
    outbox[id] = OutboxEntry(revision: (outbox[id]?.revision ?? 0) + 1);
    await _store.saveOutbox(outbox);
  }

  /// Sessions with a save stopped partway, not yet finished.
  Future<Set<String>> _halfSaved() async => {
    for (final save in await _store.pendingSaves())
      (save['session'] as Map<String, dynamic>)['id'] as String,
  };

  /// Finish a save the app was stopped in the middle of, at app open: the
  /// change would otherwise sit on this phone, never queued to upload.
  ///
  /// On the web a recent one may be another tab's, still saving: each is
  /// given until [otherTabGrace] after it was made (at most that long from
  /// now, whatever the clock says), then looked at again outside the lock, so
  /// saves here go on meanwhile. One its tab finished by then is gone; one
  /// still there, unchanged, is finished here.
  Future<void> finishStoppedSave() async {
    final waitedFor = <String, Object?>{}; // session id -> its save's 'at'
    while (true) {
      var wait = Duration.zero;
      await _locked(() async {
        for (final save in await _store.pendingSaves()) {
          final id = (save['session'] as Map<String, dynamic>)['id'] as String;
          if (sharedWithOtherTabs && waitedFor[id] != save['at']) {
            final at = DateTime.tryParse(save['at'] as String? ?? '');
            var left = at == null
                ? Duration.zero
                : otherTabGrace - DateTime.now().difference(at);
            if (left > otherTabGrace) left = otherTabGrace;
            if (left > Duration.zero) {
              waitedFor[id] = save['at'];
              if (left > wait) wait = left;
              continue;
            }
          }
          await _apply(save);
          await _store.clearPendingSave(id);
        }
      });
      if (wait == Duration.zero) return;
      await Future<void>.delayed(wait);
    }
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
    // The session goes first: if the app stops in between, an entry with no
    // session is cleared by the next upload, but a finished session with no
    // entry would look never sent ([queueNeverSent]) and come back.
    await _locked(() async {
      await _store.deleteSession(id);
      await _store.deleteSynced(id);
      await _store.clearPendingSave(id);
      final outbox = await _store.outbox();
      if (outbox.remove(id) != null) await _store.saveOutbox(outbox);
    });
  }

  /// Queue finished sessions the server has never had: nothing queued and no
  /// revision from the server. Log as planned saves a session already
  /// finished, so if the app was stopped between saving one and queueing it,
  /// nothing else would ever send it. (One finished on the server's
  /// unfinished list is caught by [pull].)
  ///
  /// Sessions from before revisions were kept have none either, and could be
  /// ones the server has since deleted: the first run notes every finished
  /// session without a revision, queues none of them, and skips them from
  /// then on. A session's dates can't tell them apart: a past workout can be
  /// logged for any day.
  Future<void> queueNeverSent() async {
    var queued = false;
    await _locked(() async {
      final outbox = await _store.outbox();
      final revisions = await _store.revisions();
      // A save stopped partway ([finishStoppedSave]'s, which on the web may
      // still be waiting) gets its revision and queue entry when finished.
      final halfSaved = await _halfSaved();
      final unsent = {
        for (final json in await _store.sessions())
          if (Session.fromJson(json) case final s
              when !s.isUnfinished &&
                  !outbox.containsKey(s.id) &&
                  !revisions.containsKey(s.id) &&
                  !halfSaved.contains(s.id))
            s.id,
      };
      final known = await _store.knownUnsent();
      if (known == null) {
        await _store.saveKnownUnsent(unsent);
        return;
      }
      for (final id in unsent.difference(known)) {
        outbox[id] = OutboxEntry(revision: 1);
        queued = true;
      }
      if (queued) await _store.saveOutbox(outbox);
    });
    if (queued) unawaited(sync());
  }

  /// How long a finished workout stays on this phone once the server has it.
  /// After that it's only in the server's history, which History keeps a copy
  /// of for without signal; this phone's copy would only make every save
  /// slower, since all local data is one file rewritten on each.
  static const keepFinished = Duration(days: 30);

  /// Remove finished sessions that ended over [keepFinished] ago, that the
  /// server has (nothing waiting to upload or refused, since a refused one is
  /// only on this phone), and that the saved History list has: without
  /// signal, History shows one it doesn't have from this phone's copy.
  Future<void> pruneFinished({DateTime? now}) => _locked(() async {
    final before = (now ?? DateTime.now()).subtract(keepFinished);
    final outbox = await _store.outbox();
    final listed = {
      for (final s
          in (await _store.history())?['sessions'] as List? ?? const [])
        (s as Map<String, dynamic>)['id'] as String,
    };
    final old = [
      for (final json in await _store.sessions())
        if (Session.fromJson(json) case final s
            when !s.isUnfinished &&
                !outbox.containsKey(s.id) &&
                listed.contains(s.id) &&
                (s.endedAt ?? s.lastActive).isBefore(before))
          s.id,
    ];
    if (old.isEmpty) return;
    await _store.deleteSessions(old);
    final revisions = await _store.revisions();
    revisions.removeWhere((id, _) => old.contains(id));
    await _store.saveRevisions(revisions);
  });

  // Uploading

  /// Upload everything waiting in the outbox. Safe to call any time. If an
  /// upload is already running, this waits for it and then for one more pass,
  /// so everything saved before the call has been tried when it returns.
  Future<void> sync() {
    if (_closing) return Future.value();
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
      if (_closing) return;
      // Another tab switched this device to someone else: not ours to send.
      if (!await _store.isOwn()) return;
      if (entry.error != null) continue; // refused; wait for the next change
      final json = await _store.session(id);
      if (json == null) {
        await _finish(id, entry.revision);
        continue;
      }
      try {
        final saved = await _api.put('/sessions/$id', {
          ...json,
          'base_revision': (await _store.revisions())[id],
          'device_id': await _store.deviceId(),
        });
        await _finish(
          id,
          entry.revision,
          serverRevision: saved is Map ? saved['revision'] as int? : null,
          uploaded: json,
        );
      } on ApiException catch (e) {
        // Carried on with on another device since: take its copy.
        if (e.statusCode == 412) {
          await _reload(id);
          continue;
        }
        // Refused: the session itself is invalid, so retrying won't help. It
        // stays on this phone, marked in History, until it changes again.
        if (refusal(e)) {
          await _finish(
            id,
            entry.revision,
            error: e.message,
            status: e.statusCode,
          );
          onRefused?.call(
            'Upload refused (${e.statusCode}): ${json['name']}, started '
            '${json['started_at']} (session $id): ${e.message}',
          );
          continue;
        }
        // No signal, signed out, too many requests, or the server down or
        // starting up (502–504, e.g. during a deploy): everything waits.
        if (_stopsUploads.contains(e.statusCode)) return;
        // Anything else, such as a 500, may be about this session alone: one
        // the server fails on every time mustn't hold up the rest. It stays
        // queued, to try again next time, and the others go on.
        continue;
      }
    }
  }

  /// Clear the entry, or record the server's refusal, unless the session
  /// changed again during the upload. The server's new revision is kept
  /// either way: the next upload builds on it.
  Future<void> _finish(
    String id,
    int revision, {
    String? error,
    int? status,
    int? serverRevision,
    Map<String, dynamic>? uploaded,
  }) => _locked(() async {
    if (serverRevision != null) {
      final revisions = await _store.revisions();
      revisions[id] = serverRevision;
      await _store.saveRevisions(revisions);
    }
    // The server has what was sent, whatever changed here since.
    if (uploaded != null && error == null) {
      await _store.saveSynced(
        id,
        Dropped.fingerprints(Session.fromJson(uploaded)),
      );
    }
    final outbox = await _store.outbox();
    if (outbox[id]?.revision != revision) return;
    if (error == null) {
      outbox.remove(id);
      _uploaded.add(id);
    } else {
      outbox[id] = OutboxEntry(
        revision: revision,
        error: error,
        status: status,
      );
    }
    await _store.saveOutbox(outbox);
  });

  // Other devices

  DateTime? _lastPull;
  Future<bool>? _pulling;

  /// Bring in unfinished workouts from the server: ones started or carried on
  /// on another device, and ones finished or deleted there. A session with
  /// changes here still to upload is left alone. True if anything changed.
  /// At most every 15 seconds unless [force]d; quietly does nothing offline.
  Future<bool> pull({bool force = false}) {
    if (_pulling != null) return _pulling!;
    final now = DateTime.now();
    if (!force &&
        _lastPull != null &&
        now.difference(_lastPull!) < const Duration(seconds: 15)) {
      return Future.value(false);
    }
    _lastPull = now;
    return _pulling = _pull().whenComplete(() => _pulling = null);
  }

  Future<bool> _pull() async {
    final List<dynamic> listed;
    try {
      listed = await _api.get(
        '/sessions',
        query: {'finished': 'false', 'limit': '50'},
      ) as List<dynamic>;
    } on ApiException {
      return false;
    }
    final onServer = {
      for (final s in listed) s['id'] as String: s['revision'] as int?,
    };
    final outbox = await _store.outbox();
    final revisions = await _store.revisions();
    // Stopped partway through saving: [finishStoppedSave]'s to finish.
    final halfSaved = await _halfSaved();
    var changed = false;
    final finishedHere = <String>[];
    for (final MapEntry(key: id, value: revision) in onServer.entries) {
      // Changes here still to upload.
      if (outbox.containsKey(id) || halfSaved.contains(id)) continue;
      final local = await _store.session(id);
      // Finished here, unfinished there, nothing queued: the app was stopped
      // between saving the finish and queueing it. A finished workout is
      // never reopened, so this copy is the newer one: queue it, rather than
      // taking the server's and losing the finish.
      if (local != null && !Session.fromJson(local).isUnfinished) {
        finishedHere.add(id);
        continue;
      }
      final upToDate =
          revision != null && revisions[id] == revision && local != null;
      if (!upToDate) changed |= await _reload(id, unlessChangedHere: true);
    }
    if (finishedHere.isNotEmpty) {
      await _changeOutbox((outbox) {
        for (final id in finishedHere) {
          outbox.putIfAbsent(id, () => OutboxEntry(revision: 1));
        }
      });
      unawaited(sync());
    }
    // Unfinished here but not there: finished, ended or deleted elsewhere.
    for (final s in await unfinished()) {
      if (onServer.containsKey(s.id) ||
          outbox.containsKey(s.id) ||
          halfSaved.contains(s.id)) {
        continue;
      }
      changed |= await _reload(s.id, unlessChangedHere: true);
    }
    return changed;
  }

  /// Replace this device's copy of [id] with the server's, or remove it if
  /// the server no longer has it. Changes here not yet uploaded are dropped,
  /// unless [unlessChangedHere], when any leave it alone. True if replaced.
  Future<bool> _reload(String id, {bool unlessChangedHere = false}) async {
    Map<String, dynamic>? fresh;
    try {
      fresh = await _api.get('/sessions/$id/resume') as Map<String, dynamic>;
    } on ApiException catch (e) {
      if (e.statusCode != 404) return false; // try again next time
    }
    final copy = fresh;
    var replaced = false;
    Dropped? dropped;
    await _locked(() async {
      final outbox = await _store.outbox();
      // A save stopped partway is a change here too, waiting to be finished
      // ([finishStoppedSave], on the web after a wait).
      if (unlessChangedHere &&
          (outbox.containsKey(id) || (await _halfSaved()).contains(id))) {
        return;
      }
      // Changes here not yet uploaded go: say which.
      final mine = outbox.containsKey(id) ? await _store.session(id) : null;
      if (mine != null) {
        dropped = Dropped.between(
          Session.fromJson(mine),
          copy == null ? null : Session.fromJson(copy),
          synced: await _store.synced(id),
        );
      }
      outbox.remove(id);
      await _store.saveOutbox(outbox);
      // A save stopped partway goes too: finished later, it would put back
      // what's being replaced.
      await _store.clearPendingSave(id);
      final revisions = await _store.revisions();
      if (copy == null) {
        await _store.deleteSession(id);
        await _store.deleteSynced(id);
        revisions.remove(id);
      } else {
        await _store.saveSession(copy);
        await _store.saveSynced(
          id,
          Dropped.fingerprints(Session.fromJson(copy)),
        );
        revisions[id] = copy['revision'] as int;
      }
      await _store.saveRevisions(revisions);
      replaced = true;
    });
    if (!replaced) return false;
    if (dropped case final d?) {
      _dropped[id] = d;
      onDropped?.call(d);
    } else {
      _dropped.remove(id);
    }
    _replaced.add(id);
    return true;
  }

  /// The id of a session replaced by the server's copy, because it was
  /// carried on, finished or deleted on another device.
  Stream<String> get replaced => _replaced.stream;

  /// The id of each session as its latest change finishes uploading.
  Stream<String> get uploaded => _uploaded.stream;

  /// Sessions waiting to upload, and why any were refused.
  Future<Map<String, OutboxEntry>> pending() => _store.outbox();

  /// Sessions this phone knows the server has a copy of.
  Future<Set<String>> onServer() async =>
      (await _store.revisions()).keys.toSet();

  /// Statuses that hold up every upload, not just this session's: no signal,
  /// signed out, too many requests, or the server down or starting up.
  static const _stopsUploads = {0, 401, 403, 408, 429, 502, 503, 504};

  /// The server won't take the session as it is, so sending it again unchanged
  /// won't help. A 404 counts only when it's the API saying the workout isn't
  /// this user's: any other (a Wi-Fi sign-in page, a wrong address) has nothing
  /// to do with the session.
  static bool refusal(ApiException e) =>
      e.statusCode == 409 ||
      e.statusCode == 422 ||
      (e.statusCode == 404 && e.message == 'Workout not found');
}

/// Writes only while the device's data is still this app's account's.
final localStoreProvider = Provider<LocalStore>(
  (ref) => LocalStore(null, ref.watch(accountProvider)),
);

/// Running and paused sessions on this device, the one last worked on first.
/// Shows this device's copies straight away, then picks up any started or
/// carried on elsewhere.
final unfinishedSessionsProvider = FutureProvider<List<Session>>((ref) {
  final repository = ref.watch(sessionRepositoryProvider);
  unawaited(
    repository.pull().then((changed) {
      if (changed) ref.invalidateSelf();
    }),
  );
  return repository.unfinished();
});

final sessionRepositoryProvider = Provider<SessionRepository>((ref) {
  final repository = SessionRepository(
    ref.watch(apiClientProvider),
    ref.watch(localStoreProvider),
    onRefused: (message) => errorLog.record('async', message, null),
    onDropped: (dropped) {
      errorLog.record('async', dropped.logLine, null);
      appMessenger.currentState?.showSnackBar(
        SnackBar(
          content: Text(dropped.message),
          duration: const Duration(seconds: 10),
        ),
      );
    },
  );
  // First: the lock runs these in turn, so nothing else sees a half save.
  unawaited(repository.finishStoppedSave());
  unawaited(repository.queueNeverSent());
  unawaited(repository.pruneFinished());
  // Retry uploads regularly while the app is open.
  final timer = Timer.periodic(
    const Duration(seconds: 30),
    (_) => repository.sync(),
  );
  ref.onDispose(() {
    timer.cancel();
    _beingClosed.add(repository.close());
  });
  return repository;
});

/// Repositories of apps taken down, still finishing what they'd started.
final _beingClosed = <Future<void>>[];

/// Wait until every repository of an app taken down has stopped writing.
Future<void> repositoriesClosed() async {
  while (_beingClosed.isNotEmpty) {
    await _beingClosed.removeLast();
  }
}
