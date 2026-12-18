import 'package:deadbug/errors/error_log.dart';
import 'package:deadbug/errors/error_log_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late DateTime now;
  late ErrorLog log;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    now = DateTime(2026, 12, 3, 10);
    log = ErrorLog(SharedPreferencesAsync(), () => now);
  });

  test('keeps an error with the screen it happened on', () async {
    await log.seen('/plan');
    await log.record('async', StateError('boom'), StackTrace.current);
    final [e] = await log.entries();
    expect(e.kind, 'async');
    expect(e.message, 'Bad state: boom');
    expect(e.route, '/plan');
    expect(e.stack, isNotNull);
  });

  test('the same error again counts up instead of adding a line', () async {
    await log.record('flutter', 'overflow', null);
    now = now.add(const Duration(seconds: 1));
    await log.record('flutter', 'overflow', null);
    await log.record('flutter', 'other', null);
    final entries = await log.entries();
    expect(
      [for (final e in entries) (e.message, e.count)],
      [('overflow', 2), ('other', 1)],
    );
    expect(entries.first.time, now);
  });

  test('a burst of errors loses none', () async {
    for (var i = 0; i < 5; i++) {
      log.record('async', 'error $i', null);
    }
    await log.record('async', 'last', null);
    expect((await log.entries()).length, 6);
  });

  test('keeps only the newest ones', () async {
    for (var i = 0; i < ErrorLog.limit + 5; i++) {
      await log.record('async', 'error $i', null);
    }
    final entries = await log.entries();
    expect(entries.length, ErrorLog.limit);
    expect(entries.first.message, 'error 5');
  });

  test(
    'lines stay unsent until marked, and again when they count up',
    () async {
      await log.record('async', 'boom', null);
      await log.record('async', 'other', null);
      final first = await log.unsent();
      expect([for (final e in first) e.message], ['boom', 'other']);

      await log.record('async', 'other', null); // counts up while uploading
      await log.markSent(first);
      final [left] = await log.unsent();
      expect((left.message, left.count, left.id), ('other', 2, first.last.id));
    },
  );

  test('lines kept before uploads began get an id that stays', () async {
    await SharedPreferencesAsync().setString(
      'error_log',
      '[{"time": "2026-12-03T09:00:00.000", "kind": "async", "message": "old"}]',
    );
    final [old] = await log.unsent();
    await log.markSent([old]);
    expect(await log.unsent(), isEmpty);
    expect((await log.entries()).single.id, old.id);
  });

  test(
    'the open app and the background import both keep their lines',
    () async {
      // Two engines, each with its own log, writing at the same moment.
      final background = ErrorLog(SharedPreferencesAsync(), () => now);
      await Future.wait([
        for (var i = 0; i < 5; i++) ...[
          log.record('async', 'app $i', null),
          background.record('async', 'background $i', null),
        ],
      ]);
      final messages = {for (final e in await log.entries()) e.message};
      expect(messages, hasLength(10));
      expect(await background.entries(), hasLength(10));
    },
  );

  test('a clock that goes back still keeps the new line, last', () async {
    for (var i = 0; i < ErrorLog.limit; i++) {
      await log.record('async', 'error $i', null);
    }
    now = now.subtract(const Duration(hours: 1)); // a network time fix
    await log.record('async', 'after the fix', null);
    final entries = await log.entries();
    expect(entries, hasLength(ErrorLog.limit));
    expect(entries.last.message, 'after the fix');
    await log.record(
      'async',
      'after the fix',
      null,
    ); // counts up the right line
    expect((await log.entries()).last.count, 2);
  });

  test(
    'a count-up from the other engine while uploading stays unsent',
    () async {
      final background = ErrorLog(SharedPreferencesAsync(), () => now);
      await log.record('async', 'boom', null);
      final uploading = await log.unsent();
      await background.record('async', 'boom', null); // meanwhile, count 2
      await log.markSent(uploading); // the upload had count 1
      final [left] = await log.unsent();
      expect((left.message, left.count), ('boom', 2));
    },
  );

  test('an old one-list log moves over once, even from both at once', () async {
    await SharedPreferencesAsync().setString(
      'error_log',
      '[{"time": "2026-12-03T09:00:00.000", "kind": "async", "message": "a"},'
          '{"time": "2026-12-03T09:00:00.000", "kind": "async", "message": "b"}]',
    );
    final background = ErrorLog(SharedPreferencesAsync(), () => now);
    final [mine, theirs] = await Future.wait([
      log.entries(),
      background.entries(),
    ]);
    expect([for (final e in mine) e.message], ['a', 'b']);
    expect([for (final e in theirs) e.message], ['a', 'b']);
    await log.record('async', 'c', null);
    expect([for (final e in await log.entries()) e.message], ['a', 'b', 'c']);
  });

  test('opening says where it was last time and when', () async {
    await log.seen('/session/abc');
    now = DateTime(2026, 12, 3, 11);
    final next = ErrorLog(SharedPreferencesAsync(), () => now);
    await next.opened();
    final [e] = await next.entries();
    expect(e.opened, isTrue);
    expect(
      e.message,
      'App opened · last time on /session/abc, still running at '
      '2026-12-03T10:00:00.000',
    );
  });

  test('the first opening has nothing to say about last time', () async {
    await log.opened();
    expect((await log.entries()).single.message, 'App opened');
  });

  test('clear', () async {
    await log.record('async', 'boom', null);
    await log.clear();
    expect(await log.entries(), isEmpty);
  });

  testWidgets('the screen lists errors newest first', (tester) async {
    await tester.runAsync(() async {
      await log.opened();
      await log.seen('/plan');
      await log.record('async', 'first problem', null);
      await log.record('flutter', 'second problem', null);
    });
    await tester.pumpWidget(MaterialApp(home: ErrorLogScreen(log: log)));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final first = tester.getTopLeft(find.text('first problem')).dy;
    final second = tester.getTopLeft(find.text('second problem')).dy;
    expect(second, lessThan(first));
    expect(find.text('App opened'), findsOneWidget);
    expect(find.byTooltip('Copy'), findsOneWidget);
  });

  testWidgets('an empty log says so', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ErrorLogScreen(log: log)));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('Nothing logged'), findsOneWidget);
  });
}
