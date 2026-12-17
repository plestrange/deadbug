import 'dart:async';

import 'package:deadbug/activities/activity.dart';

import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/history/history_screen.dart';
import 'package:deadbug/models/workout.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'session_repository_test.dart' show FakeServer;

SessionExercise exercise(
  String name, {
  String status = 'done',
  List<SetLog>? sets,
  String sides = 'both_together',
  bool tracksDistance = false,
}) => SessionExercise(
  id: newId(),
  exerciseId: 'e-$name',
  exerciseName: name,
  position: 0,
  sides: sides,
  leadInS: 0,
  switchSidesS: 0,
  restAfterExerciseS: 0,
  status: status,
  sets: sets,
  tracksDistance: tracksDistance,
);

SetLog set(int round, {String? side, int? reps, int? durationS}) => SetLog(
  id: newId(),
  round: round,
  side: side,
  reps: reps,
  durationS: durationS,
  completedAt: DateTime.utc(2026, 10, 19),
);

Session session(
  String id,
  DateTime startedAt, {
  String status = 'completed',
  List<SessionExercise>? exercises,
}) => Session(
  id: id,
  name: 'PT routine',
  status: status,
  startedAt: startedAt,
  endedAt: startedAt.add(const Duration(minutes: 32)),
  blocks: [
    SessionBlock(
      id: newId(),
      position: 0,
      name: 'Core',
      flow: 'circuit',
      rounds: 3,
      restBetweenRoundsS: 0,
      restAfterBlockS: 0,
      exercises: exercises ?? [exercise('Dead bug')],
    ),
  ],
);

Map<String, dynamic> summaryJson(String id, DateTime startedAt) => {
  'id': id,
  'workout_id': null,
  'name': 'From server',
  'status': 'completed',
  'started_at': startedAt.toIso8601String(),
  'ended_at': null,
  'exercise_count': 4,
  'exercises_done': 4,
};

SessionSummary summary(
  String id,
  DateTime startedAt, {
  String? name,
  bool cardio = false,
  bool pendingUpload = false,
  Refusal? refused,
}) => SessionSummary(
  id: id,
  name: name ?? 'PT routine',
  status: 'completed',
  startedAt: startedAt,
  endedAt: startedAt.add(const Duration(minutes: 32)),
  exerciseCount: 9,
  exercisesDone: 9,
  roundsPlanned: 27,
  roundsDone: 27,
  cardio: cardio,
  pendingUpload: pendingUpload,
  refused: refused,
);

void main() {
  group('dates', () {
    test('weeks start on the locale\'s first day', () {
      final wednesday = DateTime(2026, 10, 21, 18);
      expect(weekOf(wednesday, 1), DateTime(2026, 10, 19)); // Monday
      expect(weekOf(wednesday, 0), DateTime(2026, 10, 18)); // Sunday
      final sunday = DateTime(2026, 10, 25);
      expect(weekOf(sunday, 1), DateTime(2026, 10, 19));
      expect(weekOf(sunday, 0), sunday);
    });
  });

  group('describeSets', () {
    test('repeats are counted', () {
      expect(
        describeSets(
          exercise('Squat', sets: [set(1, reps: 12), set(2, reps: 12)]),
        ),
        '12 reps × 2',
      );
      expect(
        describeSets(
          exercise(
            'Clamshell',
            sides: 'each_side',
            sets: [
              set(1, side: 'left', durationS: 30),
              set(1, side: 'right', durationS: 30),
              set(2, side: 'left', durationS: 30),
              set(2, side: 'right', durationS: 25),
            ],
          ),
        ),
        'Left 30 s × 2 · Right 30 s · Right 25 s',
      );
    });

    test('skipped and unfinished exercises say so', () {
      expect(describeSets(exercise('A', status: 'skipped')), 'Skipped');
      expect(describeSets(exercise('A', status: 'pending')), 'Not done');
      expect(describeSets(exercise('A', status: 'swapped_out')), 'Swapped out');
      expect(
        describeSets(exercise('A', status: 'skipped', sets: [set(1, reps: 8)])),
        '8 reps, then skipped',
      );
    });
  });

  test('summary labels', () {
    final s = SessionSummary.fromSession(
      session(
        's1',
        DateTime.utc(2026, 10, 19, 7),
        exercises: [
          exercise('A', sets: [set(1), set(2), set(3)]),
          exercise('B', status: 'skipped'), // counts against it
          exercise('C', status: 'swapped_out'), // replaced: not counted
          exercise(
            'D',
            status: 'pending',
            sides: 'each_side',
            // Round 1 both sides; round 2 only one side, so not done.
            sets: [
              set(1, side: 'left'),
              set(1, side: 'right'),
              set(2, side: 'left'),
            ],
          ),
        ],
      ),
      pendingUpload: false,
    );
    // 3 exercises x 3 rounds = 9; done: A's 3 and D's round 1.
    expect((s.roundsDone, s.roundsPlanned), (4, 9));
    // Not cardio, so no time.
    expect(s.detailLabel, '3 exercises · 44% done');

    final run = SessionSummary.fromSession(
      session(
        's2',
        DateTime.utc(2026, 10, 19, 7),
        exercises: [
          exercise('Run', tracksDistance: true, sets: [set(1), set(2), set(3)]),
        ],
      ),
      pendingUpload: false,
    );
    expect(run.detailLabel, '32 min · 1 exercise');
  });

  group('loadHistory', () {
    late bool online;
    late List<Map<String, dynamic>> fromServer;
    late Map<String, String> query;

    ApiClient api() => ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (!online) throw http.ClientException('no signal');
        if (request.url.path == '/activities') return http.Response('[]', 200);
        // The first page's; the next (after the last) is empty.
        if (request.url.queryParameters['after'] != null) {
          return http.Response('[]', 200);
        }
        query = request.url.queryParameters;
        return http.Response(jsonEncode(fromServer), 200);
      }),
    );

    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      online = true;
      fromServer = [];
    });

    test(
      'the server\'s list, with the phone\'s copy while it uploads',
      () async {
        final store = LocalStore(SharedPreferencesAsync());
        final repo = SessionRepository(api(), store);
        final uploaded = session('up', DateTime.utc(2026, 10, 17, 7));
        final waiting = session('wait', DateTime.utc(2026, 10, 19, 7));
        final running = session(
          'run',
          DateTime.utc(2026, 10, 19, 9),
          status: 'in_progress',
        );
        for (final s in [uploaded, waiting, running]) {
          await store.saveSession(s.toJson());
        }
        await store.saveOutbox({'wait': OutboxEntry(revision: 1)});
        fromServer = [
          summaryJson('wait', DateTime.utc(2026, 10, 19, 7)), // older revision
          summaryJson('up', DateTime.utc(2026, 10, 17, 7)),
          summaryJson('laptop', DateTime.utc(2026, 10, 18, 7)),
        ];

        final history = await loadHistory(api(), repo);
        expect(query, {'finished': 'true', 'limit': '500'});
        expect(history.offline, isFalse);
        expect(
          [for (final s in history.sessions) s.id],
          ['wait', 'laptop', 'up'],
        );
        expect(history.sessions[0].name, 'PT routine'); // the phone's copy
        expect(history.sessions[0].pendingUpload, isTrue);
        expect(history.sessions[2].name, 'From server');
      },
    );

    test('a refused one says why, and what\'s on the server', () async {
      final store = LocalStore(SharedPreferencesAsync());
      final repo = SessionRepository(api(), store);
      for (final id in [
        'new',
        'edited',
        'synced',
        'other',
        'deleted',
        'deletedBefore',
        'waiting',
      ]) {
        await store.saveSession(
          session(id, DateTime.utc(2026, 10, 19, 7)).toJson(),
        );
      }
      await store.saveRevisions({
        'synced': 3,
        'deleted': 1,
        'deletedBefore': 1,
      });
      await store.saveOutbox({
        'new': OutboxEntry(revision: 1, error: 'Logged twice', status: 409),
        'edited': OutboxEntry(revision: 1, error: 'Logged twice', status: 409),
        'synced': OutboxEntry(revision: 2, error: 'Logged twice', status: 422),
        'other': OutboxEntry(
          revision: 1,
          error: 'Workout not found',
          status: 404,
        ),
        'deleted': OutboxEntry(
          revision: 2,
          error: 'This session ID is already in use',
          status: 409,
        ),
        // Refused before the status was kept.
        'deletedBefore': OutboxEntry(
          revision: 2,
          error: 'This session ID is already in use',
        ),
        'waiting': OutboxEntry(revision: 1),
      });
      // Edited from History: the server has it, though this phone has no revision.
      fromServer = [summaryJson('edited', DateTime.utc(2026, 10, 19, 7))];

      final byId = {
        for (final s in (await loadHistory(api(), repo)).sessions) s.id: s,
      };
      String? said(String id) => byId[id]?.refused?.explanation;
      expect(
        said('new'),
        'The server refused it, so it\'s only on this phone: Logged twice. '
        'Changing it tries again.',
      );
      expect(
        said('edited'),
        'The server refused your latest change, so it still has an older '
        'copy: Logged twice. Changing it tries again.',
      );
      expect(said('synced'), startsWith('The server refused your latest'));
      expect(
        said('other'),
        'The server refused it, so it\'s only on this phone: '
        'Workout not found.',
      );
      // Deleted on the web since: not "an older copy", and editing won't help.
      expect(
        said('deleted'),
        'It was deleted on another device, so the server won\'t take it. '
        'Delete it here too if you don\'t need it.',
      );
      expect(said('deletedBefore'), said('deleted'));
      expect(byId['waiting']?.pendingUpload, isTrue);
      expect(byId['waiting']?.refused, isNull);
    });

    test('without signal, the phone\'s finished sessions', () async {
      final store = LocalStore(SharedPreferencesAsync());
      final repo = SessionRepository(api(), store);
      await store.saveSession(
        session('a', DateTime.utc(2026, 10, 17, 7)).toJson(),
      );
      await store.saveSession(
        session('b', DateTime.utc(2026, 10, 19, 7), status: 'paused').toJson(),
      );
      online = false;

      final history = await loadHistory(api(), repo);
      expect(history.offline, isTrue);
      expect([for (final s in history.sessions) s.id], ['a']);
    });

    test('without signal, also what the server listed last time', () async {
      final store = LocalStore(SharedPreferencesAsync());
      final repo = SessionRepository(api(), store);
      fromServer = [summaryJson('laptop', DateTime.utc(2026, 10, 18, 7))];
      await loadHistory(api(), repo);
      // Finished and uploaded since.
      await store.saveSession(
        session('a', DateTime.utc(2026, 10, 19, 7)).toJson(),
      );
      online = false;

      final history = await loadHistory(api(), repo);
      expect(history.offline, isTrue);
      expect([for (final s in history.sessions) s.id], ['a', 'laptop']);
    });

    test('one that uploads while the server answers isn\'t lost', () async {
      final store = LocalStore(SharedPreferencesAsync());
      final repo = SessionRepository(api(), store);
      await store.saveSession(
        session('a', DateTime.utc(2026, 10, 19, 7)).toJson(),
      );
      await store.saveOutbox({'a': OutboxEntry(revision: 1)});
      final slow = ApiClient(
        baseUrl: 'http://api',
        apiKey: 'key',
        httpClient: MockClient((request) async {
          await store.saveOutbox({}); // uploaded, just after the list was read
          return http.Response('[]', 200);
        }),
      );
      final history = await loadHistory(slow, repo);
      expect([for (final s in history.sessions) s.id], ['a']);
    });

    test('the saved copy shows until the server answers', () async {
      final store = LocalStore(SharedPreferencesAsync());
      await store.saveHistory({
        'sessions': [summaryJson('old', DateTime.utc(2026, 10, 18, 7))],
        'activities': <dynamic>[],
      });
      final answer = Completer<http.Response>();
      final slow = ApiClient(
        baseUrl: 'http://api',
        apiKey: 'key',
        httpClient: MockClient(
          (request) async => request.url.path == '/activities'
              ? http.Response('[]', 200)
              : answer.future,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(slow),
          localStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      container.listen(shownHistoryProvider, (_, _) {});
      await container.read(savedHistoryProvider.future);
      final saved = container.read(shownHistoryProvider).requireValue;
      expect((saved.sessions.single.id, saved.upToDate), ('old', false));

      answer.complete(
        http.Response(
          jsonEncode([summaryJson('new', DateTime.utc(2026, 10, 19, 7))]),
          200,
        ),
      );
      await container.read(historyProvider.future);
      final fresh = container.read(shownHistoryProvider).requireValue;
      expect((fresh.sessions.single.id, fresh.upToDate), ('new', true));
    });
  });

  test('the not-uploaded mark goes once the upload happens', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    var online = false;
    final onServer = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (!online) throw http.ClientException('no signal');
        if (request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          onServer.add(
            summaryJson(
              body['id'] as String,
              DateTime.parse(body['started_at'] as String),
            ),
          );
          return http.Response(request.body, 200);
        }
        if (request.url.path == '/activities') return http.Response('[]', 200);
        return http.Response(jsonEncode(onServer), 200);
      }),
    );
    final store = LocalStore(SharedPreferencesAsync());
    final repo = SessionRepository(api, store);
    final container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        sessionRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    final s = session('past', DateTime.utc(2026, 10, 16, 14));
    await repo.save(s, sync: false); // logged with no signal
    final sub = container.listen(historyProvider, (_, _) {});
    addTearDown(sub.close);
    expect(
      (await container.read(historyProvider.future))
          .sessions
          .single
          .pendingUpload,
      isTrue,
    );

    online = true;
    await repo.sync(); // e.g. the 30-second retry
    await Future<void>.delayed(Duration.zero);
    final history = await container.read(historyProvider.future);
    expect(history.offline, isFalse);
    expect(history.sessions.single.pendingUpload, isFalse);
  });

  group('screen', () {
    final today = DateTime(2026, 10, 21); // a Wednesday
    final sessions = [
      summary('s3', DateTime(2026, 10, 20, 7), name: 'Tuesday PT'),
      summary('s4', DateTime(2026, 10, 19, 7), name: 'Run', cardio: true),
      summary('s2', DateTime(2026, 10, 13, 7), name: 'Last week PT'),
      summary('s1', DateTime(2026, 9, 29, 7), name: 'September PT'),
    ];

    Future<void> pump(
      WidgetTester tester,
      Size size, {
      List<SessionSummary>? shown,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            historyProvider.overrideWith((ref) => History(shown ?? sessions)),
            pastSessionProvider.overrideWith(
              (ref, id) => session(
                id,
                DateTime(2026, 10, 20, 7),
                exercises: [
                  exercise('Dead bug', sets: [set(1, reps: 10)]),
                ],
              ),
            ),
          ],
          child: MaterialApp(home: HistoryScreen(today: today)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('not uploaded yet, or refused and why', (tester) async {
      await pump(
        tester,
        const Size(360, 740),
        shown: [
          summary('s3', DateTime(2026, 10, 20, 7), pendingUpload: true),
          summary(
            's2',
            DateTime(2026, 10, 19, 7),
            pendingUpload: true,
            refused: const Refusal(
              'Round 2 is logged twice',
              onServer: false,
              fixable: true,
            ),
          ),
        ],
      );
      expect(find.text('Not uploaded'), findsOneWidget);
      expect(find.text('Not saved'), findsOneWidget);

      await tester.tap(find.text('Not saved'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('only on this phone: Round 2 is logged twice.'),
        findsOneWidget,
      );
      expect(find.text('PT routine'), findsNWidgets(2)); // didn't open it
      await tester.pumpAndSettle(const Duration(seconds: 2));
    });

    testWidgets('a phone shows the list by week', (tester) async {
      await pump(tester, const Size(360, 740));
      expect(find.text('This week · 2 workouts'), findsOneWidget);
      expect(find.text('Last week · 1 workout'), findsOneWidget);
      expect(find.text('Week of Sep 27 · 1 workout'), findsOneWidget);
      // Time only for cardio, also in the week's total.
      expect(find.text('32 min · 9 exercises'), findsOneWidget);
      expect(find.text('9 exercises'), findsNWidgets(3));
      expect(find.text('Cardio this week'), findsOneWidget);
      expect(find.text('32 min'), findsOneWidget);

      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(find.text('October 2026'), findsOneWidget);
      expect(
        find.text('No workouts on Wednesday, October 21, 2026.'),
        findsOne,
      );
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      expect(find.text('Tuesday PT'), findsOneWidget);
    });

    testWidgets('a computer opens on the calendar, the day below it', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800));
      expect(find.text('October 2026'), findsOneWidget);
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      expect(find.text('Tuesday PT'), findsOneWidget);

      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(find.text('September 2026'), findsOneWidget);

      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(find.text('This week · 2 workouts'), findsOneWidget);
    });
    testWidgets('runs show their stats and add up in the week', (tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ActivitySummary run(String id, DateTime start, double m, int s) =>
          ActivitySummary(
            id: id,
            sport: 'running',
            startedAt: start,
            endedAt: start.add(Duration(seconds: s)),
            durationS: s,
            distanceM: m,
          );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            distanceUnitProvider.overrideWith((ref) => 'mi'),
            historyProvider.overrideWith(
              (ref) => History(
                sessions,
                activities: [
                  run('r2', DateTime(2026, 10, 21, 9), 804.672, 330),
                  run('r1', DateTime(2026, 10, 20, 18), 1609.344, 600),
                ],
              ),
            ),
          ],
          child: MaterialApp(home: HistoryScreen(today: today)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('This week · 4 workouts'), findsOneWidget);
      expect(find.text('47 min'), findsOneWidget); // 32 + 10 + 5.5
      // Each run: distance, time, pace per mile.
      expect(find.text('1.00 mi'), findsOneWidget);
      expect(find.text('10:00'), findsNWidgets(2));
      expect(find.text('0.50 mi'), findsOneWidget);
      expect(find.text('5:30'), findsOneWidget);
      expect(find.text('11:00'), findsOneWidget);
      // The week's running.
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('1.50 mi'), findsOneWidget);
      expect(find.text('Runs'), findsOneWidget);
      expect(find.text('10:20'), findsOneWidget);
      expect(find.text('Avg pace /mi'), findsOneWidget);
    });

    testWidgets('rides show speed and get their own row', (tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final start = DateTime(2026, 10, 21, 7);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            distanceUnitProvider.overrideWith((ref) => 'mi'),
            historyProvider.overrideWith(
              (ref) => History(
                sessions,
                activities: [
                  ActivitySummary(
                    id: 'b1',
                    sport: 'cycling',
                    startedAt: start,
                    endedAt: start.add(const Duration(hours: 1)),
                    durationS: 3600,
                    distanceM: 24140.16, // 15 mi
                  ),
                ],
              ),
            ),
          ],
          child: MaterialApp(home: HistoryScreen(today: today)),
        ),
      );
      await tester.pumpAndSettle();

      // The ride's tile and the week's riding both say 15 mph.
      expect(find.text('Ride'), findsOneWidget);
      expect(find.text('15.0'), findsNWidgets(2));
      expect(find.text('mph'), findsOneWidget);
      expect(find.text('Riding'), findsOneWidget);
      expect(find.text('Rides'), findsOneWidget);
      expect(find.text('Avg mph'), findsOneWidget);
      // No runs yet, so no running row.
      expect(find.text('Running'), findsNothing);
    });

    testWidgets('no running or riding before your first', (tester) async {
      await pump(tester, const Size(360, 740));
      expect(find.text('Running'), findsNothing);
      expect(find.text('Riding'), findsNothing);
    });
  });

  testWidgets('log a past workout as planned', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final server = FakeServer();
    final repo = SessionRepository(
      server.api,
      LocalStore(SharedPreferencesAsync()),
    );
    final today = DateTime(2026, 10, 21, 18, 30);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          historyProvider.overrideWith((ref) => History([])),
          workoutsProvider.overrideWith(
            (ref) =>
                Stream.value([WorkoutSummary(id: 'w1', name: 'PT routine')]),
          ),
          sessionRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(home: HistoryScreen(today: today)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Run or ride'), findsOneWidget);
    await tester.tap(find.text('Past workout'));
    await tester.pumpAndSettle();
    expect(find.text('Tuesday, October 20, 2026'), findsOneWidget); // yesterday
    expect(find.text('6:30 PM'), findsOneWidget);
    await tester.tap(find.byType(DropdownMenu<WorkoutSummary>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PT routine').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log it'));
    await tester.pumpAndSettle();

    expect(find.text('Logged PT routine on Tue, Oct 20'), findsOneWidget);
    final [logged] = await tester.runAsync(repo.finished) ?? [];
    expect(logged.startedAt, DateTime(2026, 10, 20, 18, 30).toUtc());
    expect(logged.status, 'completed');
  });

  group('all pages', () {
    /// A newest-first list of [count] items, as the API pages it; [oldApi]
    /// ignores `after`, as the API did before pages.
    ApiClient pagedApi(int count, List<Uri> asked, {bool oldApi = false}) {
      final items = [
        for (var i = 0; i < count; i++) {'id': 'i$i'},
      ];
      return ApiClient(
        baseUrl: 'http://api',
        apiKey: 'key',
        httpClient: MockClient((request) async {
          asked.add(request.url);
          final limit = int.parse(request.url.queryParameters['limit']!);
          final after = oldApi ? null : request.url.queryParameters['after'];
          final start = after == null
              ? 0
              : items.indexWhere((i) => i['id'] == after) + 1;
          return http.Response(
            jsonEncode(items.skip(start).take(limit).toList()),
            200,
          );
        }),
      );
    }

    test('asks for the next page until an empty one', () async {
      final asked = <Uri>[];
      final all = await allPages(pagedApi(12, asked), '/sessions', {
        'finished': 'true',
      }, pageSize: 5);
      expect(all, hasLength(12));
      expect(
        [for (final u in asked) u.queryParameters['after']],
        [null, 'i4', 'i9', 'i11'],
      );
      expect(asked.first.queryParameters['finished'], 'true');
    });

    test('an API from before pages: stops at the repeat', () async {
      final asked = <Uri>[];
      final all = await allPages(
        pagedApi(12, asked, oldApi: true),
        '/a',
        const {},
        pageSize: 5,
      );
      expect(
        [for (final i in all) (i as Map)['id']],
        [for (var i = 0; i < 5; i++) 'i$i'],
      );
      expect(asked, hasLength(2));
    });

    test(
      'a row that moves between pages doesn\'t cut the list short',
      () async {
        // i1 is edited elsewhere after the first page: it now sorts after i5.
        final order = [for (var i = 0; i < 9; i++) 'i$i'];
        var calls = 0;
        final api = ApiClient(
          baseUrl: 'http://api',
          apiKey: 'key',
          httpClient: MockClient((request) async {
            if (calls++ == 1) {
              order
                ..remove('i1')
                ..insert(5, 'i1');
            }
            final after = request.url.queryParameters['after'];
            final start = after == null ? 0 : order.indexOf(after) + 1;
            return http.Response(
              jsonEncode([
                for (final id in order.skip(start).take(3)) {'id': id},
              ]),
              200,
            );
          }),
        );
        final all = await allPages(api, '/a', const {}, pageSize: 3);
        expect({for (final i in all) (i as Map)['id']}, order.toSet());
        expect(all, hasLength(9));
      },
    );

    test('a page of only rows seen before doesn\'t end the list', () async {
      // After two pages, the cursor row (i3) is edited elsewhere and jumps
      // to the top: the next page from it is i0 and i1 again.
      final order = [for (var i = 0; i < 9; i++) 'i$i'];
      var calls = 0;
      final api = ApiClient(
        baseUrl: 'http://api',
        apiKey: 'key',
        httpClient: MockClient((request) async {
          if (calls++ == 2) {
            order
              ..remove('i3')
              ..insert(0, 'i3');
          }
          final after = request.url.queryParameters['after'];
          final start = after == null ? 0 : order.indexOf(after) + 1;
          return http.Response(
            jsonEncode([
              for (final id in order.skip(start).take(2)) {'id': id},
            ]),
            200,
          );
        }),
      );
      final all = await allPages(api, '/a', const {}, pageSize: 2);
      expect({for (final i in all) (i as Map)['id']}, order.toSet());
    });
  });
}
