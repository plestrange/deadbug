import 'dart:async';
import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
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
  Completer<void>? holdUploads;

  /// Completes when an upload reaches the server (while it's being held).
  Completer<void> uploadArrived = Completer();
  final uploads = <String, Map<String, dynamic>>{};
  int templateFetches = 0;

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
        await holdUploads?.future;
        if (refuseWith != null) {
          return http.Response('{"detail": "Refused"}', refuseWith!);
        }
        uploads[path.split('/').last] = jsonDecode(request.body);
        return http.Response(request.body, 200);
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
      isA<Map>().having((s) => s['round'], 'round', 1),
    ]);
    expect(await repo.pending(), isEmpty);
  });

  test('a workout seen once starts without waiting for the API', () async {
    await repo.cacheTemplates(['w1']);
    final fetches = server.templateFetches;
    await repo.start('w1');
    expect(server.templateFetches, fetches);
  });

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
      expect(DateTime.parse(uploaded['started_at']), startedAt);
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
}
