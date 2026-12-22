import 'dart:async';

import 'package:deadbug/screens/workout_screen.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:deadbug/sessions/session_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'session_repository_test.dart' show FakeServer;

/// Starts only when the test says so, as when the API is waking up.
class _SlowStart extends SessionRepository {
  _SlowStart(super.api, super.store);

  final started = Completer<Session>();
  var starts = 0;

  @override
  Future<Session> start(String workoutId, {DateTime? now}) {
    starts++;
    return started.future;
  }
}

void main() {
  late _SlowStart repo;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  // Made in the test, not setUp: its future must complete on the test's
  // fake clock.
  Future<void> open(WidgetTester tester) {
    repo = _SlowStart(FakeServer().api, LocalStore(SharedPreferencesAsync()));
    return tester.pumpWidget(
      ProviderScope(
        overrides: [sessionRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => Scaffold(
                  body: Consumer(
                    builder: (context, ref, _) => TextButton(
                      onPressed: () => startWorkout(context, ref, 'w1'),
                      child: const Text('Start'),
                    ),
                  ),
                ),
              ),
              GoRoute(
                path: '/session/:id',
                builder: (_, state) =>
                    Text('Session ${state.pathParameters['id']}'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('a quick start opens the workout without "Starting…"', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Start'));
    repo.started.complete(
      Session.start(FakeServer.template, now: DateTime(2026, 12, 21)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Starting…'), findsNothing);
    expect(find.textContaining('Session '), findsOneWidget);
  });

  testWidgets('a slow start says "Starting…", then opens the workout', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Start'));
    await tester.pump(startingDelay);
    await tester.pump();
    expect(find.text('Starting…'), findsOneWidget);

    // Back doesn't close it while the start is still under way.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Starting…'), findsOneWidget);

    final session = Session.start(
      FakeServer.template,
      now: DateTime(2026, 12, 21),
    );
    repo.started.complete(session);
    await tester.pumpAndSettle();
    expect(find.text('Starting…'), findsNothing);
    expect(find.text('Session ${session.id}'), findsOneWidget);
  });

  testWidgets('a slow start that fails closes "Starting…" and says why', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Start'));
    await tester.pump(startingDelay);
    await tester.pump();
    repo.started.completeError(CantStart('No signal'));
    await tester.pumpAndSettle();
    expect(find.text('Starting…'), findsNothing);
    expect(find.text('No signal'), findsOneWidget);
    expect(find.text('Start'), findsOneWidget);
  });

  testWidgets('a second tap before "Starting…" shows waits for the first', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Start'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Start'));
    await tester.pump(startingDelay);
    await tester.pump();
    expect(repo.starts, 1);
    expect(find.text('Starting…'), findsOneWidget);

    final session = Session.start(
      FakeServer.template,
      now: DateTime(2026, 12, 21),
    );
    repo.started.complete(session);
    await tester.pumpAndSettle();
    expect(find.text('Starting…'), findsNothing);
    expect(find.text('Session ${session.id}'), findsOneWidget);
  });
}
