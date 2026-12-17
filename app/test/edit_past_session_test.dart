import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/edit_past_session_screen.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/sessions/dropped.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'history_test.dart' show exercise, session, set;

/// A server holding sessions, which can lose signal. Like the API, each save
/// bumps a session's revision, and one built on an older revision gets a 412.
/// A store that fails to save revisions, as if the app were stopped just
/// before: after the session is written, before it's queued.
class StopsBeforeRevisions extends LocalStore {
  StopsBeforeRevisions(super.prefs);

  @override
  Future<void> saveRevisions(Map<String, int> revisions) =>
      throw StateError('stopped');
}

class Server {
  bool online = true;
  final sessions = <String, Map<String, dynamic>>{};

  /// Each session's revision; 1 for one put in [sessions] directly.
  final revisions = <String, int>{};

  /// The base_revision of each upload, in order.
  final bases = <int?>[];

  int revision(String id) => revisions[id] ?? 1;

  /// Another device saves [json] over what's there.
  void savedElsewhere(String id, Map<String, dynamic> json) {
    revisions[id] = sessions.containsKey(id) ? revision(id) + 1 : 1;
    sessions[id] = json;
  }

  late final api = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      if (!online) throw http.ClientException('no signal');
      final id = request.url.pathSegments[1]; // /sessions/{id}[/resume]
      if (request.method == 'PUT') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final base = body['base_revision'] as int?;
        bases.add(base);
        if (sessions.containsKey(id) && base != null && base != revision(id)) {
          return http.Response('{"detail": "Changed elsewhere"}', 412);
        }
        savedElsewhere(id, body);
        return http.Response(
          jsonEncode({...body, 'revision': revision(id)}),
          200,
        );
      }
      final found = sessions[id];
      return found == null
          ? http.Response('{"detail": "Session not found"}', 404)
          : http.Response(
              jsonEncode({...found, 'revision': revision(id)}),
              200,
            );
    }),
  );
}

Session clamshells() => session(
  's1',
  DateTime.utc(2026, 10, 18, 15),
  exercises: [
    exercise(
      'Clamshell',
      sides: 'each_side',
      sets: [
        set(1, side: 'left', reps: 12),
        set(1, side: 'right', reps: 12),
      ],
    ),
  ],
)..blocks.first.rounds = 1;

void main() {
  late Server server;
  late LocalStore store;
  late SessionRepository repo;

  void setUpStorage() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    server = Server();
    store = LocalStore(SharedPreferencesAsync());
    repo = SessionRepository(server.api, store);
  }

  group('which copy is shown', () {
    setUp(setUpStorage);

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(server.api),
          sessionRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('the server\'s, since another device may have edited it', () async {
      final mine = clamshells();
      await store.saveSession(mine.toJson());
      server.sessions['s1'] = mine.toJson()..['name'] = 'Edited on laptop';
      final shown = await container().read(pastSessionProvider('s1').future);
      expect(shown.name, 'Edited on laptop');
      expect(shown.serverRevision, 1); // so an edit builds on this copy
    });

    test('this device\'s while it has changes to upload', () async {
      server.online = false;
      final mine = clamshells()..name = 'Changed here';
      await repo.save(mine, sync: false);
      server.sessions['s1'] = clamshells().toJson();
      server.online = true;
      final shown = await container().read(pastSessionProvider('s1').future);
      expect(shown.name, 'Changed here');
      expect(shown.serverRevision, isNull); // this phone's own
    });

    test('this device\'s without signal', () async {
      await store.saveSession(clamshells().toJson());
      server.online = false;
      final shown = await container().read(pastSessionProvider('s1').future);
      expect(shown.name, 'PT routine');
      expect(shown.serverRevision, isNull);
    });

    test(
      'saved elsewhere after it was opened: refused, not overwritten',
      () async {
        // This phone never had it, so it has no revision of its own to send.
        server.savedElsewhere('s1', clamshells().toJson());
        final shown = await container().read(pastSessionProvider('s1').future);
        server.savedElsewhere('s1', clamshells().toJson()..['name'] = 'Laptop');

        final edited = Session.fromJson(shown.toJson())..name = 'Phone';
        await repo.save(edited, basedOn: shown);
        await repo.sync();
        expect(server.bases, [1]);
        expect(server.sessions['s1']!['name'], 'Laptop'); // kept
        expect((await repo.session('s1'))!.name, 'Laptop'); // the phone took it
      },
    );

    test(
      'stopped partway through saving an edit: finished next open',
      () async {
        server.savedElsewhere('s1', clamshells().toJson());
        final shown = await container().read(pastSessionProvider('s1').future);
        final edited = Session.fromJson(shown.toJson())..name = 'Phone';
        final stopping = StopsBeforeRevisions(SharedPreferencesAsync());
        await expectLater(
          SessionRepository(
            server.api,
            stopping,
          ).save(edited, basedOn: shown, sync: false),
          throwsStateError,
        );
        expect((await repo.session('s1'))!.name, 'Phone'); // written...
        expect(await repo.pending(), isEmpty); // ...but not queued
        // Opened again.
        await repo.finishStoppedSave();
        await repo.sync();
        expect(server.bases, [1]); // built on the copy it was edited from
        expect(server.sessions['s1']!['name'], 'Phone');
        expect(await store.pendingSave(), isNull);
      },
    );

    test(
      'what the laptop changed after it was opened isn\'t "not kept"',
      () async {
        final told = <Dropped>[];
        repo = SessionRepository(server.api, store, onDropped: told.add);
        server.savedElsewhere('s1', clamshells().toJson());
        final shown = await container().read(pastSessionProvider('s1').future);
        // The laptop corrects the left side...
        final laptop = clamshells().toJson();
        laptop['blocks'][0]['exercises'][0]['sets'][0]['reps'] = 10;
        server.savedElsewhere('s1', laptop);
        // ...while the phone changes the right.
        final edited = Session.fromJson(shown.toJson());
        edited.blocks.first.exercises.first.sets[1].reps = 11;
        await repo.save(edited, basedOn: shown);
        await repo.sync();
        expect(told.single.sets, ['Clamshell, round 1, right: 11 reps']);
      },
    );
  });

  /// [before] sets the scene once the phone and server are fresh.
  Future<void> openEditor(
    WidgetTester tester, {
    Future<void> Function()? before,
    String at = '/history/s1/edit',
  }) async {
    setUpStorage();
    server.sessions['s1'] = clamshells().toJson();
    if (before != null) await tester.runAsync(before);
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(server.api),
          sessionRepositoryProvider.overrideWithValue(repo),
          historyProvider.overrideWith((ref) => History([])),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: at,
            routes: [
              GoRoute(
                path: '/history/:id',
                builder: (_, _) => const Text('Workout'),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (_, state) =>
                        EditPastSessionScreen(id: state.pathParameters['id']!),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('change a set and save it', (tester) async {
    await openEditor(tester);
    expect(find.text('Round 1 · Left'), findsOneWidget);
    expect(find.text('12 reps'), findsNWidgets(2));

    await tester.tap(find.text('Round 1 · Left'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.remove).last); // 12 -> 11
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    expect(find.text('11 reps'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Workout'), findsOneWidget); // back on the workout

    final saved = (await tester.runAsync(() => repo.session('s1')))!;
    final left = saved.blocks.first.exercises.first.sets.firstWhere(
      (x) => x.side == 'left',
    );
    expect(left.reps, 11);
    await tester.runAsync(repo.sync);
    expect(
      server.sessions['s1']!['blocks'][0]['exercises'][0]['sets'][0]['reps'],
      11,
    );
  });

  testWidgets('an edit builds on the copy shown, not this phone\'s older one', (
    tester,
  ) async {
    await openEditor(
      tester,
      before: () async {
        // This phone recorded it (revision 1); then it was edited on the laptop.
        await store.saveSession(clamshells().toJson());
        await store.saveRevisions({'s1': 1});
        server.savedElsewhere('s1', clamshells().toJson()..['name'] = 'Laptop');
      },
    );

    await tester.tap(find.text('Round 1 · Left'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.remove).last); // 12 -> 11
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.runAsync(repo.sync);

    // Before, it said it built on revision 1: refused, and the edit was lost.
    expect(server.bases, [2]);
    final saved = server.sessions['s1']!;
    expect(saved['name'], 'Laptop');
    expect(saved['blocks'][0]['exercises'][0]['sets'][0]['reps'], 11);
  });

  testWidgets(
    'a copy viewed earlier, since changed elsewhere, isn\'t the base',
    (tester) async {
      await openEditor(tester, at: '/history/s1');
      final context = tester.element(find.text('Workout'));
      final container = ProviderScope.containerOf(context);
      await tester.runAsync(
        () => container.read(pastSessionProvider('s1').future), // revision 1
      );
      server.savedElsewhere('s1', clamshells().toJson()..['name'] = 'Laptop');

      GoRouter.of(context).go('/history/s1/edit');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Round 1 · Left'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.remove).last); // 12 -> 11
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      await tester.runAsync(repo.sync);

      expect(server.bases, [2]); // the editor's own, fresh copy
      final saved = server.sessions['s1']!;
      expect(saved['name'], 'Laptop');
      expect(saved['blocks'][0]['exercises'][0]['sets'][0]['reps'], 11);
    },
  );

  testWidgets('leaving with changes asks first', (tester) async {
    await openEditor(tester);
    await tester.tap(find.text('Round 1 · Right'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not done'));
    await tester.pumpAndSettle();
    expect(find.text('Not done'), findsOneWidget); // the row now

    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Not done'), findsOneWidget);
    expect(
      server.sessions['s1']!['blocks'][0]['exercises'][0]['sets'],
      hasLength(2),
    ); // nothing saved
  });
}
