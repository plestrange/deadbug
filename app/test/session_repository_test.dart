import 'dart:async';
import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/sessions/dropped.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// A fake API that can lose signal, refuse uploads, or hold an upload open.
class FakeServer {
  bool online = true;
  int? refuseWith;

  /// What a refusal ([refuseWith]) says.
  String refuseBody = '{"detail": "Refused"}';

  /// Refuse uploads of these sessions only, with this status; 0 for no
  /// signal.
  final refuseSession = <String, int>{};

  /// The session of every upload that reached the server, refused or not.
  final putsTo = <String>[];
  Completer<void>? holdUploads;

  /// Save the next upload, then lose its answer and the signal, as a timeout
  /// on a weak signal does.
  bool loseReply = false;

  /// Completes when an upload reaches the server (while it's being held).
  Completer<void> uploadArrived = Completer();
  final uploads = <String, Map<String, dynamic>>{};

  /// Each session's save count and the device that saved last, as the API
  /// keeps them.
  final revisions = <String, int>{};
  final savedBy = <String, String?>{};
  int templateFetches = 0;

  /// Another device saves [session]: what this device will find on the server.
  void savedElsewhere(Map<String, dynamic> session) {
    final id = session['id'] as String;
    uploads[id] = session;
    revisions[id] = (revisions[id] ?? 0) + 1;
    savedBy[id] = 'other device';
  }

  late final api = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      if (!online) throw http.ClientException('no signal');
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/session-template')) {
        templateFetches++;
        return http.Response(jsonEncode(template), 200);
      }
      if (request.method == 'PUT' && path.startsWith('/sessions/')) {
        if (!uploadArrived.isCompleted) uploadArrived.complete();
        final sessionId = path.split('/').last;
        if (refuseSession[sessionId] == 0) {
          throw http.ClientException('no signal');
        }
        putsTo.add(sessionId);
        await holdUploads?.future;
        if (refuseWith != null) {
          return http.Response(refuseBody, refuseWith!);
        }
        final id = path.split('/').last;
        if (refuseSession[id] case final status?) {
          return http.Response('{"detail": "Workout not found"}', status);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final base = body['base_revision'];
        final device = body['device_id'];
        // As the API's _stale: without a base, stale when another known
        // device saved last.
        final stale = base != null
            ? base != revisions[id] && device != savedBy[id]
            : device != null && savedBy[id] != null && device != savedBy[id];
        if (uploads.containsKey(id) && stale) {
          return http.Response('{"detail": "Changed elsewhere"}', 412);
        }
        uploads[id] = body;
        revisions[id] = (revisions[id] ?? 0) + 1;
        savedBy[id] = device as String?;
        if (loseReply) {
          loseReply = false;
          online = false;
          throw http.ClientException('timed out');
        }
        return http.Response(
          jsonEncode({...body, 'revision': revisions[id]}),
          200,
        );
      }
      if (request.method == 'GET' && path == '/sessions') {
        return http.Response(
          jsonEncode([
            for (final MapEntry(key: id, value: s) in uploads.entries)
              if (s['status'] == 'in_progress' || s['status'] == 'paused')
                {'id': id, 'status': s['status'], 'revision': revisions[id]},
          ]),
          200,
        );
      }
      if (request.method == 'GET' && path.endsWith('/resume')) {
        final id = path.split('/')[2];
        final s = uploads[id];
        return s == null
            ? http.Response('{"detail": "Session not found"}', 404)
            : http.Response(
                jsonEncode({...s, 'id': id, 'revision': revisions[id]}),
                200,
              );
      }
      if (request.method == 'DELETE' && path.startsWith('/sessions/')) {
        final removed = uploads.remove(path.split('/').last);
        return removed == null
            ? http.Response('{"detail": "Session not found"}', 404)
            : http.Response('', 204);
      }
      return http.Response('{"detail": "unexpected"}', 500);
    }),
  );

  static const template = {
    'workout_id': 'w1',
    'name': 'PT routine',
    'blocks': [
      {
        'source_block_id': 'b1',
        'position': 0,
        'name': 'Core',
        'flow': 'circuit',
        'rounds': 2,
        'rest_between_rounds_s': 60,
        'rest_after_block_s': 90,
        'exercises': [
          {
            'source_block_exercise_id': 'be1',
            'exercise_id': 'e1',
            'exercise_name': 'Dead bug',
            'position': 0,
            'tracks_reps': true,
            'tracks_duration': false,
            'tracks_weight': false,
            'tracks_distance': false,
            'target_reps': 10,
            'target_reps_max': null,
            'target_duration_s': null,
            'target_weight': null,
            'target_weight_unit': null,
            'sides': 'alternating',
            'lead_in_s': 5,
            'switch_sides_s': 5,
            'rest_after_exercise_s': 30,
            'notes': null,
          },
        ],
      },
    ],
  };
}

/// A store that writes sessions in the order asked, as the real one does, and
/// can hold the next write until [hold] completes.
class HeldStore extends LocalStore {
  HeldStore(super.prefs);

  Completer<void>? hold;
  Future<void> _writes = Future.value();

  @override
  Future<void> saveSession(Map<String, dynamic> session) {
    final gate = hold;
    hold = null;
    final write = _writes.then((_) async {
      await gate?.future;
      await super.saveSession(session);
    });
    _writes = write.catchError((_) {});
    return write;
  }
}

/// A store whose outbox writes fail once [stopped], as if the app were
/// stopped just before them.
class StoppingStore extends LocalStore {
  StoppingStore(super.prefs);

  bool stopped = false;

  @override
  Future<void> saveOutbox(Map<String, OutboxEntry> outbox) {
    if (stopped) throw StateError('stopped');
    return super.saveOutbox(outbox);
  }
}

void main() {
  late FakeServer server;
  late LocalStore store;
  late SessionRepository repo;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    server = FakeServer();
    store = LocalStore(SharedPreferencesAsync());
    repo = SessionRepository(server.api, store);
  });

  void logRound(Session s, int round) =>
      s.blocks.first.exercises.first.sets.add(
        SetLog(
          id: newId(),
          round: round,
          reps: 10,
          completedAt: DateTime.now(),
        ),
      );

  test('starting online uploads the new session', () async {
    final session = await repo.start('w1');
    await repo.sync();
    expect(server.uploads[session.id]?['name'], 'PT routine');
    expect(server.uploads[session.id]?['status'], 'in_progress');
    expect(await repo.pending(), isEmpty);
  });

  test('a workout seen once can start without signal', () async {
    await repo.cacheTemplates(['w1']);
    server.online = false;

    final session = await repo.start('w1');
    logRound(session, 1);
    await repo.save(session);
    await repo.sync();
    expect(server.uploads, isEmpty);
    expect((await repo.pending()).keys, [session.id]);

    server.online = true; // signal is back
    await repo.sync();
    expect(server.uploads[session.id]?['blocks'][0]['exercises'][0]['sets'], [
      isA<Map<String, dynamic>>().having((s) => s['round'], 'round', 1),
    ]);
    expect(await repo.pending(), isEmpty);
  });

  test('a workout seen once starts without waiting for the API', () async {
    await repo.cacheTemplates(['w1']);
    final fetches = server.templateFetches;
    await repo.start('w1');
    expect(server.templateFetches, fetches);
  });

  test(
    'missing copies only: one already on the phone isn\'t fetched again',
    () async {
      await repo.cacheMissingTemplates(['w1']);
      expect(server.templateFetches, 1);
      await repo.cacheMissingTemplates(['w1']);
      expect(server.templateFetches, 1);
      server.online = false;
      await repo.start('w1'); // kept, so it starts without signal
    },
  );

  test('a workout never seen is fetched to start, and kept', () async {
    await repo.start('w1');
    expect(server.templateFetches, 1);
    expect(await store.template('w1'), isNotNull);
  });

  test('a workout never seen can\'t start without signal', () async {
    server.online = false;
    expect(
      repo.start('w1'),
      throwsA(
        isA<CantStart>().having(
          (e) => e.message,
          'message',
          contains('Open it once'),
        ),
      ),
    );
  });

  test('the workout survives an app restart', () async {
    server.online = false;
    await repo.cacheTemplates(['w1']); // fails quietly offline
    server.online = true;
    await repo.cacheTemplates(['w1']);
    server.online = false;
    final session = await repo.start('w1');
    logRound(session, 1);
    await repo.save(session);

    // A new repository over the same storage, as after the app is killed.
    final restarted = SessionRepository(
      server.api,
      LocalStore(SharedPreferencesAsync()),
    );
    final [resumed] = await restarted.unfinished();
    expect(resumed.id, session.id);
    expect(resumed.blocks.first.exercises.first.sets.single.reps, 10);
    expect((await restarted.pending()).keys, [session.id]);
  });

  test('tapping Start again while it starts makes one session', () async {
    final taps = await Future.wait([repo.start('w1'), repo.start('w1')]);
    await repo.sync();
    expect(taps[0].id, taps[1].id);
    expect((await repo.unfinished()).map((s) => s.id), [taps[0].id]);
    expect(server.uploads.keys, [taps[0].id]);
  });

  test('Resume offers the one last worked on, not the newest', () async {
    final worked = await repo.start('w1');
    final empty = await repo.start(
      'w1',
      now: DateTime.now().add(const Duration(seconds: 1)),
    );
    logRound(worked, 1);
    worked.blocks.first.exercises.first.sets.single.completedAt = DateTime.now()
        .add(const Duration(minutes: 5));
    await repo.save(worked, sync: false);
    expect((await repo.unfinished()).map((s) => s.id), [worked.id, empty.id]);
  });

  test('starting another workout pauses the running one', () async {
    final first = await repo.start('w1');
    final second = await repo.start('w1');
    await repo.sync();
    expect((await repo.session(first.id))!.status, 'paused');
    expect(server.uploads[first.id]?['status'], 'paused');
    expect(server.uploads[second.id]?['status'], 'in_progress');
  });

  test(
    'a past workout is logged as planned, leaving the running one',
    () async {
      final running = await repo.start('w1');
      final startedAt = DateTime.utc(2026, 10, 18, 15);
      final past = await repo.logAsPlanned('w1', startedAt);
      await repo.sync();
      expect((await repo.session(running.id))!.status, 'in_progress');
      final uploaded = server.uploads[past.id]!;
      expect(uploaded['status'], 'completed');
      expect(DateTime.parse(uploaded['started_at'] as String), startedAt);
      expect(uploaded['blocks'][0]['exercises'][0]['sets'], hasLength(2));
    },
  );

  test('a change made during an upload is uploaded too', () async {
    final session = await repo.start('w1', now: DateTime.utc(2026));
    await repo.sync();
    server.holdUploads = Completer();
    server.uploadArrived = Completer();

    logRound(session, 1);
    await repo.save(session); // upload of round 1 starts...
    await server.uploadArrived.future; // ...reaches the server and is held
    logRound(session, 2);
    await repo.save(session, sync: false); // round 2 saved meanwhile
    server.holdUploads!.complete();
    await repo.sync();

    // Round 2 went up too, and the outbox knows the newest version arrived.
    expect(
      server.uploads[session.id]?['blocks'][0]['exercises'][0]['sets'],
      hasLength(2),
    );
    expect(await repo.pending(), isEmpty);
  });

  test(
    'closing waits for a running upload, then nothing more is written',
    () async {
      final session = await repo.start('w1', now: DateTime.utc(2026));
      await repo.sync();
      server.holdUploads = Completer();
      server.uploadArrived = Completer();
      logRound(session, 1);
      await repo.save(session); // upload starts...
      await server.uploadArrived.future; // ...and is held

      var closed = false;
      final closing = repo.close().then((_) => closed = true);
      await pumpEventQueue();
      expect(closed, isFalse, reason: 'still uploading');
      server.holdUploads!.complete();
      await closing;

      // The upload finished under this account's keys, before close returned.
      expect(await store.outbox(), isEmpty);
      logRound(session, 2);
      await expectLater(repo.save(session), throwsStateError);
      final puts = server.putsTo.length;
      await repo.sync();
      expect(server.putsTo, hasLength(puts));
    },
  );

  test("nothing is sent once the device's data is another account's", () async {
    final prefs = SharedPreferencesAsync();
    final aRepo = SessionRepository(server.api, LocalStore(prefs, 'a'));
    final session = await aRepo.start('w1');
    await aRepo.sync();
    final sent = server.putsTo.length;
    server.online = false;
    logRound(session, 1);
    await aRepo.save(session); // queued, not sent
    server.online = true;
    await prefs.setString('local_owner', 'b'); // another tab switched
    await aRepo.sync();
    expect(server.putsTo, hasLength(sent));
  });

  test('one sync uploads changes saved while an upload was running', () async {
    final session = await repo.start('w1'); // starts an upload
    logRound(session, 1);
    await repo.save(session); // saved while it runs
    await repo.sync();
    expect(await repo.pending(), isEmpty);
    expect(
      server.uploads[session.id]?['blocks'][0]['exercises'][0]['sets'],
      hasLength(1),
    );
  });

  test('refused: kept with the reason, and told to the error log', () async {
    final told = <String>[];
    for (final (status, reason) in [
      (404, 'Workout not found'), // the API's own: the workout isn't theirs
      (409, 'Refused'),
      (422, 'Refused'),
    ]) {
      // A fresh phone each time: starting another would pause, so change, this one.
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      repo = SessionRepository(
        server.api,
        LocalStore(SharedPreferencesAsync()),
        onRefused: told.add,
      );
      server
        ..refuseWith = status
        ..refuseBody = jsonEncode({'detail': reason});
      final session = await repo.start('w1');
      await repo.sync();
      final entry = (await repo.pending())[session.id];
      expect((entry?.error, entry?.status), (reason, status));
      expect(told.last, startsWith('Upload refused ($status): PT routine'));
      expect(told.last, contains('(session ${session.id}): $reason'));
    }
    expect(told, hasLength(3));
    await repo.sync(); // a refused one isn't tried, or told, again
    expect(told, hasLength(3));
  });

  test('other 404s aren\'t about the session: it waits, not refused', () async {
    final told = <String>[];
    repo = SessionRepository(server.api, store, onRefused: told.add);
    final session = await repo.start('w1');
    server.refuseWith = 404;
    for (final body in [
      '{"detail": "Not Found"}', // no such route: a wrong address
      '<html>Sign in to the Wi-Fi</html>',
    ]) {
      server.refuseBody = body;
      logRound(session, 1);
      await repo.save(session);
      await repo.sync();
      expect((await repo.pending())[session.id]?.error, isNull, reason: body);
    }
    expect(told, isEmpty);

    server.refuseWith = null;
    await repo.sync();
    expect(server.uploads.keys, [session.id]);
  });

  test('no signal, signed out or the server down: the rest wait', () async {
    await repo.cacheTemplates(['w1']);
    server.online = false;
    final first = await repo.start('w1');
    await repo.sync();
    final second = await repo.start('w1');
    await repo.sync();
    server.online = true;
    for (final status in [0, 401, 403, 408, 429, 502, 503, 504]) {
      server
        ..putsTo.clear()
        ..refuseSession[first.id] = status;
      await repo.sync();
      // The second one isn't even tried.
      expect(
        server.putsTo,
        status == 0 ? isEmpty : [first.id],
        reason: '$status',
      );
      expect((await repo.pending()).keys, [first.id, second.id]);
    }
  });

  test('a session the server fails on doesn\'t hold up the rest', () async {
    await repo.cacheTemplates(['w1']);
    server.online = false;
    final first = await repo.start('w1');
    await repo.sync();
    final second = await repo.start('w1');
    await repo.sync();
    expect((await repo.pending()).keys, [first.id, second.id]);

    // The server fails on the first one every time, a bug on its side.
    server
      ..online = true
      ..refuseSession[first.id] = 500;
    await repo.sync();
    expect(server.uploads.keys, [second.id]);
    // The first one stays queued, not refused, to try again next time.
    expect((await repo.pending()).keys, [first.id]);
    expect((await repo.pending())[first.id]?.error, isNull);

    server.refuseSession.clear();
    await repo.sync();
    expect(await repo.pending(), isEmpty);
  });

  test('a refused session waits for the next change', () async {
    server.refuseWith = 409;
    final session = await repo.start('w1');
    await repo.sync();
    expect((await repo.pending())[session.id]?.error, 'Refused');

    server.refuseWith = null;
    await repo.sync(); // not retried as is
    expect(server.uploads, isEmpty);

    logRound(session, 1);
    await repo.save(session); // a fix
    await repo.sync();
    expect(server.uploads.keys, [session.id]);
    expect(await repo.pending(), isEmpty);
  });

  test(
    'a session the server won\'t take doesn\'t hold up the others',
    () async {
      // A status the app doesn't expect, e.g. a 400 from a proxy.
      await repo.cacheTemplates(['w1']); // so it can start without signal
      server.online = false;
      final stuck = await repo.start('w1');
      final other = await repo.start('w1'); // pauses the first
      server.refuseSession[stuck.id] = 400;
      server.online = true;
      await repo.sync();
      expect(server.uploads.keys, [other.id]);
      // Kept to try again, not marked refused: it goes up once the server takes it.
      expect((await repo.pending())[stuck.id]?.error, isNull);

      server.refuseSession.clear();
      await repo.sync();
      expect(server.uploads.keys, containsAll([stuck.id, other.id]));
      expect(await repo.pending(), isEmpty);
    },
  );

  test('signed out or the server down: nothing is refused', () async {
    for (final status in [401, 403, 500, 503]) {
      server.refuseWith = status;
      final session = await repo.start('w1');
      await repo.sync();
      expect(server.uploads, isEmpty, reason: '$status');
      expect((await repo.pending())[session.id]?.error, isNull);
    }
    server.refuseWith = null;
    await repo.sync();
    expect(server.uploads, hasLength(4));
  });

  test('deleting a session removes it from the server and the phone', () async {
    final session = await repo.start('w1');
    await repo.sync();
    expect(server.uploads.keys, [session.id]);

    await repo.delete(session.id);
    expect(server.uploads, isEmpty);
    expect(await repo.session(session.id), isNull);
    expect(await repo.pending(), isEmpty);
  });

  test('a session the server never got can be deleted', () async {
    server.refuseWith = 409;
    final session = await repo.start('w1');
    await repo.sync();
    expect((await repo.pending()).keys, [session.id]);

    await repo.delete(session.id); // the server says 404
    expect(await repo.session(session.id), isNull);
    expect(await repo.pending(), isEmpty);
  });

  test('deleting without signal keeps the session', () async {
    final session = await repo.start('w1');
    await repo.sync();
    server.online = false;

    await expectLater(
      repo.delete(session.id),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 0)),
    );
    expect(await repo.session(session.id), isNotNull);
    expect(server.uploads.keys, [session.id]);
  });

  test('stored sessions keep their ids', () async {
    final session = await repo.start('w1');
    final again = Session.fromJson(session.toJson());
    expect(again.toJson(), session.toJson());
  });

  group('handing off between devices', () {
    /// A workout started on another device, with round 1 logged.
    Map<String, dynamic> startedElsewhere() {
      final s = Session.start(FakeServer.template);
      logRound(s, 1);
      return s.toJson();
    }

    test('one started elsewhere is pulled in and can be resumed', () async {
      final web = startedElsewhere();
      server.savedElsewhere(web);
      expect(await repo.pull(force: true), isTrue);
      final here = await repo.unfinished();
      expect(here.map((s) => s.id), [web['id']]);
      expect(here.single.blocks.first.exercises.first.sets, hasLength(1));
      // Nothing new: nothing changes.
      expect(await repo.pull(force: true), isFalse);
    });

    test('carrying on builds on the server copy, and is taken', () async {
      final web = startedElsewhere();
      server.savedElsewhere(web);
      await repo.pull(force: true);
      final session = (await repo.unfinished()).single;
      logRound(session, 2);
      await repo.save(session);
      await repo.sync();
      expect(await repo.pending(), isEmpty);
      expect(server.uploads[session.id]?['base_revision'], 1);
      expect(server.revisions[session.id], 2);
    });

    test(
      'a save from an older copy is refused, and the server copy taken',
      () async {
        final told = <Dropped>[];
        repo = SessionRepository(server.api, store, onDropped: told.add);
        final session = await repo.start('w1');
        await repo.sync(); // revision 1
        // The web carries on with round 1 and 2...
        final web = Session.fromJson(session.toJson());
        logRound(web, 1);
        logRound(web, 2);
        server.savedElsewhere(web.toJson());
        // ...while this device, not knowing, logs something else.
        final replaced = repo.replaced.first;
        logRound(session, 1);
        await repo.save(session);
        await repo.sync();
        expect(await replaced, session.id);
        expect(await repo.pending(), isEmpty);
        final here = await repo.session(session.id);
        expect(here!.blocks.first.exercises.first.sets, hasLength(2));
        // The web's sets were kept on the server.
        expect(
          server.uploads[session.id]!['blocks'][0]['exercises'][0]['sets'],
          hasLength(2),
        );
        // What was dropped here is said, so it can be entered again.
        // The web's two rounds are its own: not "deleted here" or "from here".
        expect(told.single.sets, ['Dead bug, round 1: 10 reps']);
        expect(told.single.back, isEmpty);
        expect(
          told.single.message,
          'Another device saved PT routine first, so 1 set from this phone '
          'wasn\'t kept. Details are in the Error log.',
        );
        expect(repo.lastDropped(session.id), same(told.single));
      },
    );

    test(
      'a lost answer, then the web carries on: the retry takes its copy',
      () async {
        final told = <Dropped>[];
        repo = SessionRepository(server.api, store, onDropped: told.add);
        await repo.cacheTemplates(['w1']);
        server.online = false;
        final session = await repo.start('w1');
        logRound(session, 1);
        await repo.save(session);
        await repo.sync(); // without signal: waits
        server
          ..online = true
          ..loseReply = true;
        await repo.sync(); // reaches the server; the answer doesn't come back
        expect(server.uploads[session.id], isNotNull);
        expect(await repo.pending(), isNotEmpty);
        expect((await store.revisions())[session.id], isNull);
        // The web carries on from the server's copy and logs round 2...
        final web = Session.fromJson(server.uploads[session.id]!);
        logRound(web, 2);
        server.savedElsewhere(web.toJson());
        // ...while this phone logs its own round 2, then retries.
        server.online = true;
        logRound(session, 2);
        await repo.save(session);
        await repo.sync();
        expect(await repo.pending(), isEmpty);
        // The server kept the web's sets, and this phone now has them too.
        List<String> ids(Map<String, dynamic> json) => [
          for (final set in json['blocks'][0]['exercises'][0]['sets'] as List)
            set['id'] as String,
        ];
        final webSets = ids(web.toJson());
        expect(ids(server.uploads[session.id]!), webSets);
        expect(ids((await store.session(session.id))!), webSets);
        expect(
          (await store.revisions())[session.id],
          server.revisions[session.id],
        );
        // Round 1 reached the server: only the round 2 logged since is lost.
        expect(told.single.sets, ['Dead bug, round 2: 10 reps']);
      },
    );

    test(
      'a set the web corrected after the upload isn\'t "not kept"',
      () async {
        final told = <Dropped>[];
        repo = SessionRepository(server.api, store, onDropped: told.add);
        final session = await repo.start('w1');
        logRound(session, 1);
        await repo.save(session);
        await repo.sync(); // the phone's round 1, as synced
        // The web corrects round 1...
        final web = Session.fromJson(session.toJson());
        web.blocks.first.exercises.first.sets.last.reps = 12;
        server.savedElsewhere(web.toJson());
        // ...while the phone logs round 2.
        logRound(session, 2);
        await repo.save(session);
        await repo.sync();
        // Only round 2 was the phone's: round 1 is as it was synced here.
        expect(told.single.sets, ['Dead bug, round 2: 10 reps']);
      },
    );

    test(
      'taken from the server with nothing waiting: nothing dropped',
      () async {
        final told = <Dropped>[];
        repo = SessionRepository(server.api, store, onDropped: told.add);
        final session = await repo.start('w1');
        await repo.sync();
        final web = Session.fromJson(session.toJson());
        logRound(web, 1);
        server.savedElsewhere(web.toJson());
        expect(await repo.pull(force: true), isTrue);
        expect(told, isEmpty);
        expect(repo.lastDropped(session.id), isNull);
      },
    );

    test(
      'carried on elsewhere: a copy with nothing to upload is updated',
      () async {
        final session = await repo.start('w1');
        await repo.sync();
        final web = Session.fromJson(session.toJson());
        logRound(web, 1);
        server.savedElsewhere(web.toJson());
        expect(await repo.pull(force: true), isTrue);
        expect(
          (await repo.session(session.id))!.blocks.first.exercises.first.sets,
          hasLength(1),
        );
      },
    );

    test('one with a save stopped partway is left for it', () async {
      final session = await repo.start('w1');
      await repo.sync();
      // Stopped partway through saving a set here (on the web, still waiting
      // to be finished)...
      logRound(session, 1);
      await store.savePendingSave(session.id, {
        'at': DateTime.now().toUtc().toIso8601String(),
        'session': session.toJson(),
      });
      await store.saveSession(session.toJson());
      // ...while another device carries on with it.
      server.savedElsewhere(
        (Session.fromJson(session.toJson())..name = 'Elsewhere').toJson(),
      );
      await repo.pull(force: true);
      expect((await repo.session(session.id))!.name, isNot('Elsewhere'));
      await repo.finishStoppedSave();
      expect(await repo.pending(), contains(session.id)); // then it uploads
    });

    test('a 412 replaces a half save too, not just the session', () async {
      final session = await repo.start('w1');
      await repo.sync();
      server.savedElsewhere(Session.fromJson(session.toJson()).toJson());
      logRound(session, 1);
      await repo.save(session, sync: false); // built on revision 1: a 412
      // And a save of it stopped partway, waiting to be finished (web).
      await store.savePendingSave(session.id, {
        'at': DateTime.now().toUtc().toIso8601String(),
        'session': session.toJson(),
      });
      await repo.sync();
      expect(await store.pendingSaves(), isEmpty);
      await repo.finishStoppedSave();
      expect(await repo.pending(), isEmpty); // nothing put back to upload
    });

    test('a set saved while a pull brings in a newer copy is kept', () async {
      final held = HeldStore(SharedPreferencesAsync());
      final told = <Dropped>[];
      repo = SessionRepository(server.api, held, onDropped: told.add);
      final session = await repo.start('w1');
      await repo.sync(); // revision 1
      // Another device saves, so a pull will want this session reloaded...
      server.savedElsewhere(Session.fromJson(session.toJson()).toJson());
      // ...just as a set is logged here and its write is still going.
      logRound(session, 1);
      final gate = held.hold = Completer();
      final saving = repo.save(session, sync: false);
      final pulling = repo.pull(force: true);
      await pumpEventQueue();
      gate.complete();
      await saving;
      await pulling;
      expect(
        (await repo.session(session.id))!.blocks.first.exercises.first.sets,
        hasLength(1),
      );
      expect(await repo.pending(), contains(session.id));

      // Its upload builds on revision 1, so the server refuses it and its
      // copy is taken: the set isn't kept, but it's said, not lost silently.
      await repo.sync();
      expect(await repo.pending(), isEmpty);
      expect(told.single.sets, ['Dead bug, round 1: 10 reps']);
    });

    test('changes here still to upload are left for the upload', () async {
      final session = await repo.start('w1');
      await repo.sync();
      server.online = false;
      logRound(session, 1);
      await repo.save(session);
      server.online = true;
      // Pull before the upload: the pending change isn't overwritten here.
      server.savedElsewhere(Session.fromJson(session.toJson()).toJson());
      expect(await repo.pull(force: true), isFalse);
      expect(
        (await repo.session(session.id))!.blocks.first.exercises.first.sets,
        hasLength(1),
      );
    });

    test('finished elsewhere: no longer offered to resume', () async {
      final session = await repo.start('w1');
      await repo.sync();
      final web = Session.fromJson(session.toJson())
        ..status = 'completed'
        ..endedAt = DateTime.now();
      server.savedElsewhere(web.toJson());
      expect(await repo.pull(force: true), isTrue);
      expect(await repo.unfinished(), isEmpty);
      expect((await repo.session(session.id))!.status, 'completed');
    });

    test('deleted elsewhere: removed here', () async {
      final session = await repo.start('w1');
      await repo.sync();
      server.uploads.remove(session.id);
      expect(await repo.pull(force: true), isTrue);
      expect(await repo.session(session.id), isNull);
    });

    test('without signal, pulling changes nothing', () async {
      final session = await repo.start('w1');
      await repo.sync();
      server.online = false;
      expect(await repo.pull(force: true), isFalse);
      expect(await repo.session(session.id), isNotNull);
    });

    group('finished here but never queued (the app stopped in between)', () {
      Future<Session> finishedUnqueued() async {
        final session = await repo.start('w1');
        await repo.sync();
        logRound(session, 1);
        session
          ..status = 'completed'
          ..endedAt = DateTime.now();
        await store.saveSession(session.toJson()); // no outbox entry
        return session;
      }

      test('is queued and uploaded', () async {
        final session = await finishedUnqueued();
        await repo.pull(force: true);
        await repo.sync();
        expect(server.uploads[session.id]!['status'], 'completed');
        expect(await repo.pending(), isEmpty);
        expect((await repo.session(session.id))!.status, 'completed');
      });

      test(
        'even when the server has moved on (paused by another start)',
        () async {
          final session = await finishedUnqueued();
          // As when another device's start pauses it: a new revision, but
          // this phone is still the one that saved it last.
          server.revisions[session.id] = server.revisions[session.id]! + 1;
          server.uploads[session.id] = {
            ...server.uploads[session.id]!,
            'status': 'paused',
          };
          await repo.pull(force: true);
          await repo.sync();
          expect((await repo.session(session.id))!.status, 'completed');
          expect(server.uploads[session.id]!['status'], 'completed');
        },
      );

      test(
        'signal lost before it uploads: stays queued until it can',
        () async {
          final session = await finishedUnqueued();
          server.refuseSession[session.id] = 0; // no signal for the upload
          await repo.pull(force: true);
          await repo.sync();
          expect(await repo.pending(), contains(session.id));
          server.refuseSession.remove(session.id);
          await repo.sync();
          expect(server.uploads[session.id]!['status'], 'completed');
          expect(await repo.pending(), isEmpty);
        },
      );

      test(
        'carried on elsewhere since: the server\'s copy, and says what went',
        () async {
          final told = <Dropped>[];
          repo = SessionRepository(server.api, store, onDropped: told.add);
          final session = await finishedUnqueued();
          final web = Session.fromJson(server.uploads[session.id]!);
          logRound(web, 1);
          server.savedElsewhere(web.toJson());
          await repo.pull(force: true);
          await repo.sync();
          final here = (await repo.session(session.id))!;
          expect(here.status, 'in_progress');
          expect(told.single.sets, ['Dead bug, round 1: 10 reps']);
          expect(await repo.pending(), isEmpty); // not queued again
          expect(server.uploads[session.id]!['status'], 'in_progress');
        },
      );
    });

    group(
      'finished and never sent (Log as planned, app stopped in between)',
      () {
        /// Finished and saved on the phone with nothing queued.
        Future<Session> neverSent({DateTime? startedAt}) async {
          final session = Session.start(FakeServer.template, now: startedAt)
            ..status = 'completed'
            ..endedAt = DateTime.now();
          logRound(session, 1);
          await store.saveSession(session.toJson());
          return session;
        }

        test('is queued and uploaded when the app opens', () async {
          await repo.queueNeverSent(); // first run: nothing to note
          // Logged for a day long ago, as Log past workout can.
          final session = await neverSent(startedAt: DateTime.utc(2024, 3, 1));
          await repo.queueNeverSent();
          await repo.sync();
          expect(server.uploads[session.id]!['status'], 'completed');
          expect(await repo.pending(), isEmpty);
        });

        test(
          'not one already there the first time (from before revisions)',
          () async {
            // Maybe deleted on the server since, or past History's list.
            final old = await neverSent();
            await repo.queueNeverSent();
            await repo.queueNeverSent();
            expect(await repo.pending(), isEmpty);
            expect(server.uploads, isNot(contains(old.id)));
          },
        );

        test('a delete stopped half-way doesn\'t bring it back', () async {
          await repo.queueNeverSent();
          final session = Session.start(FakeServer.template)
            ..status = 'completed'
            ..endedAt = DateTime.now();
          server.refuseSession[session.id] = 0; // never reaches the server
          await repo.save(session);
          await repo.sync();
          final stopping = StoppingStore(SharedPreferencesAsync())
            ..stopped = true;
          await expectLater(
            SessionRepository(server.api, stopping).delete(session.id),
            throwsStateError,
          );
          // Opened again.
          server.refuseSession.remove(session.id);
          await repo.queueNeverSent();
          await repo.sync();
          expect(await repo.session(session.id), isNull);
          expect(server.uploads, isNot(contains(session.id)));
          expect(await repo.pending(), isEmpty);
        });

        test('not one the server has (with a revision)', () async {
          await repo.queueNeverSent();
          final uploaded = Session.start(FakeServer.template)
            ..status = 'completed'
            ..endedAt = DateTime.now();
          await repo.save(uploaded);
          await repo.sync();
          server.uploads.clear();
          await repo.queueNeverSent();
          expect(await repo.pending(), isEmpty);
        });
      },
    );

    test('pulls at most every 15 seconds unless forced', () async {
      server.savedElsewhere(startedElsewhere());
      expect(await repo.pull(force: true), isTrue);
      server.savedElsewhere(startedElsewhere());
      expect(await repo.pull(), isFalse); // too soon
      expect(await repo.pull(force: true), isTrue);
    });
  });

  group('pruning finished sessions', () {
    final now = DateTime(2026, 12, 17, 12);

    /// The saved History list, as History keeps it after loading with
    /// signal: the API's summaries.
    final listed = <Session>[];

    Future<Session> finished(
      DateTime startedAt, {
      bool sync = true,
      bool inHistory = true,
    }) async {
      final session = await repo.start('w1', now: startedAt);
      session
        ..status = 'completed'
        ..endedAt = startedAt.add(const Duration(hours: 1));
      await repo.save(session, sync: false);
      if (sync) await repo.sync();
      if (inHistory) {
        listed.add(session);
        await store.saveHistory({
          'sessions': [
            for (final s in listed)
              {
                'id': s.id,
                'workout_id': s.workoutId,
                'name': s.name,
                'status': s.status,
                'started_at': s.startedAt.toUtc().toIso8601String(),
                'ended_at': s.endedAt?.toUtc().toIso8601String(),
                'exercise_count': 1,
                'exercises_done': 0,
              },
          ],
          'activities': <Object>[],
        });
      }
      return session;
    }

    setUp(listed.clear);

    test('removes ones the server has, ended over 30 days ago', () async {
      final old = await finished(now.subtract(const Duration(days: 40)));
      final recent = await finished(now.subtract(const Duration(days: 10)));
      expect(await store.synced(old.id), isNotNull);
      await repo.pruneFinished(now: now);
      expect(await repo.session(old.id), isNull);
      expect(await store.synced(old.id), isNull);
      expect(await repo.onServer(), {recent.id});
      expect(await repo.session(recent.id), isNotNull);
      expect(await store.synced(recent.id), isNotNull);
      expect(await store.deviceId(), isNotEmpty);
      expect(await store.template('w1'), isNotNull); // other data stays
    });

    test('keeps ones still to upload or refused', () async {
      final refused = await finished(
        now.subtract(const Duration(days: 50)),
        sync: false,
      );
      server.refuseSession[refused.id] = 409;
      await repo.sync();
      server.online = false;
      final waiting = await finished(now.subtract(const Duration(days: 40)));
      expect((await repo.pending())[refused.id]?.error, isNotNull);
      expect((await repo.pending())[waiting.id]?.error, isNull);
      await repo.pruneFinished(now: now);
      expect(await repo.session(refused.id), isNotNull);
      expect(await repo.session(waiting.id), isNotNull);
    });

    test('keeps ones the saved History list lacks', () async {
      // Uploaded in the background; History hasn't loaded with signal since.
      final session = await finished(
        now.subtract(const Duration(days: 40)),
        inHistory: false,
      );
      await repo.pruneFinished(now: now);
      expect(await repo.session(session.id), isNotNull);
    });

    test('History without signal still lists a pruned one', () async {
      final session = await finished(now.subtract(const Duration(days: 40)));
      await repo.pruneFinished(now: now);
      expect(await repo.session(session.id), isNull);
      server.online = false;
      final history = await loadHistory(server.api, repo);
      expect(history.offline, isTrue);
      expect(history.sessions.map((s) => s.id), [session.id]);
    });

    test('the app prunes when it opens', () async {
      final session = await finished(
        DateTime.now().subtract(const Duration(days: 40)),
      );
      final container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(server.api),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      final opened = container.read(sessionRepositoryProvider);
      await pumpEventQueue();
      expect(await opened.session(session.id), isNull);
    });

    test('keeps unfinished ones, however old', () async {
      final session = await repo.start(
        'w1',
        now: now.subtract(const Duration(days: 90)),
      );
      await repo.sync();
      await repo.pruneFinished(now: now);
      expect(await repo.session(session.id), isNotNull);
    });

    test('nothing to remove leaves everything', () async {
      await finished(now.subtract(const Duration(days: 1)));
      await store.deleteSessions(const []);
      expect(await repo.finished(), hasLength(1));
      await repo.pruneFinished(now: now);
      expect(await repo.finished(), hasLength(1));
    });
  });
}
