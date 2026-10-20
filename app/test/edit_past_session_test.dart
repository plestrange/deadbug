import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/edit_past_session_screen.dart';
import 'package:deadbug/history/history.dart';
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

/// A server holding sessions, which can lose signal.
class Server {
  bool online = true;
  final sessions = <String, Map<String, dynamic>>{};

  late final api = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      if (!online) throw http.ClientException('no signal');
      final id = request.url.pathSegments.last;
      if (request.method == 'PUT') {
        sessions[id] = jsonDecode(request.body);
        return http.Response(request.body, 200);
      }
      final found = sessions[id];
      return found == null
          ? http.Response('{"detail": "Session not found"}', 404)
          : http.Response(jsonEncode(found), 200);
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
    });

    test('this device\'s while it has changes to upload', () async {
      server.online = false;
      final mine = clamshells()..name = 'Changed here';
      await repo.save(mine, sync: false);
      server.sessions['s1'] = clamshells().toJson();
      server.online = true;
      final shown = await container().read(pastSessionProvider('s1').future);
      expect(shown.name, 'Changed here');
    });

    test('this device\'s without signal', () async {
      await store.saveSession(clamshells().toJson());
      server.online = false;
      final shown = await container().read(pastSessionProvider('s1').future);
      expect(shown.name, 'PT routine');
    });
  });

  Future<void> openEditor(WidgetTester tester) async {
    setUpStorage();
    server.sessions['s1'] = clamshells().toJson();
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
            initialLocation: '/history/s1/edit',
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
