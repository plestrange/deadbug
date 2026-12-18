import 'dart:convert';

import 'package:deadbug/activities/activity.dart';
import 'package:deadbug/activities/health_connect.dart';
import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/errors/error_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Health Connect with [records] in it, and the notifications it was asked
/// to post.
class FakeHealthConnect extends HealthConnect {
  FakeHealthConnect();

  final records = <String>[];

  /// TEMPORARY: the reader's trace for some records.
  final traces = <String, Map<String, String>>{};
  final heartRate = <String, List<dynamic>>{};
  final notified = <Map<String, String>>[];

  /// What backgroundStatus says before and after the permission prompt.
  String background = 'off';
  String backgroundIfAsked = 'on';
  bool asked = false;
  bool askedNotifications = false;
  bool scheduled = false;
  String? route;

  @override
  bool get supported => true;

  @override
  Future<String> status() async => 'available';

  @override
  Future<bool> hasPermissions() async => true;

  @override
  Future<bool> requestPermissions() async {
    asked = true;
    background = backgroundIfAsked;
    return true;
  }

  @override
  Future<String> backgroundStatus() async => background;

  @override
  Future<void> requestNotifications() async => askedNotifications = true;

  @override
  Future<void> scheduleBackground() async => scheduled = true;

  @override
  Future<String?> takeRoute() async {
    final r = route;
    route = null;
    return r;
  }

  @override
  Future<List<Map<String, dynamic>>> read(DateTime since) async => [
    for (final id in records)
      {
        'source_record_id': id,
        'sport': 'running',
        'source_app': 'app-$id',
        'started_at': '2026-12-01T07:00:00Z',
        '_trace': ?traces[id],
        'heart_rate': ?heartRate[id],
      },
  ];

  @override
  Future<void> notifyImported(List<Map<String, String>> items) async =>
      notified.addAll(items);
}

Map<String, dynamic> summary(String id) => {
  'id': id,
  'sport': 'running',
  'started_at': '2026-11-29T07:00:00Z',
  'ended_at': '2026-11-29T07:30:00Z',
  'utc_offset_s': 0,
  'duration_s': 1694,
  'distance_m': 5200.0,
  'distance_estimated': false,
  'heart_rate_avg': null,
  'feeling': null,
};

void main() {
  late FakeHealthConnect hc;
  final sentKeys = <String>{};
  var offline = false;
  var refuse = false;
  List<dynamic>? sentHeartRate;
  // The API sends back each record as an activity with the same id.
  final api = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      if (offline) return http.Response('Service unavailable', 503);
      if (refuse) {
        return http.Response(jsonEncode({'detail': 'Too many readings'}), 422);
      }
      final sent = jsonDecode(request.body) as List;
      sentHeartRate = (sent.firstOrNull as Map?)?['heart_rate'] as List?;
      sentKeys.addAll([
        for (final a in sent) ...(a as Map).keys.cast<String>(),
      ]);
      return http.Response(
        jsonEncode([
          for (final a in sent) summary(a['source_record_id'] as String),
        ]),
        200,
      );
    }),
  );

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    hc = FakeHealthConnect();
    offline = false;
    refuse = false;
    sentHeartRate = null;
  });

  test('one notification per new activity, none for old ones', () async {
    hc.records.addAll(['a', 'b']);
    await importActivities(api, hc); // the first import: all already there
    expect(hc.notified, isEmpty);

    hc.records.add('c');
    await importActivities(api, hc);
    expect([for (final n in hc.notified) n['id']], ['c']);

    await importActivities(api, hc); // c comes back again in the overlap
    expect(hc.notified, hasLength(1));
  });

  test('says what came in, in your units, and opens it', () {
    final run = ActivitySummary.fromJson(summary('r1'));
    expect(importNotice(run, 'mi'), {
      'id': 'r1',
      'title': 'Run imported',
      'text': '3.23 mi in 28:14',
      'route': '/history/activities/r1',
    });
  });

  test('a failed upload still notifies on the next try', () async {
    await importActivities(api, hc); // nothing yet: the first import
    hc.records.add('a');
    offline = true;
    expect(await tryImportActivities(api, hc), 0);
    expect(hc.notified, isEmpty);
    offline = false;
    await importActivities(api, hc);
    expect([for (final n in hc.notified) n['id']], ['a']);
  });

  test('remembers at most 500, newest first', () async {
    hc.records.addAll([for (var i = 0; i < 600; i++) 'old$i']);
    await importActivities(api, hc);
    hc.records
      ..clear()
      ..add('new');
    await importActivities(api, hc);
    expect([for (final n in hc.notified) n['id']], ['new']);
    final seen = await SharedPreferencesAsync().getStringList(
      'health_connect_seen',
    );
    expect(seen, hasLength(500));
    expect(seen!.first, 'new');
  });

  test('without a distance, just the time', () {
    final ride = ActivitySummary.fromJson({
      ...summary('r2'),
      'sport': 'cycling',
      'distance_m': null,
    });
    expect(importNotice(ride, 'km')['title'], 'Ride imported');
    expect(importNotice(ride, 'km')['text'], '28:14');
  });

  test('a tapped notification opens its activity, once', () async {
    final went = <String>[];
    hc.route = '/history/activities/r1';
    await followNotification(hc, went.add);
    await followNotification(hc, went.add); // e.g. coming back to the app
    expect(went, ['/history/activities/r1']);
  });

  test('a notification tapped with the app open is followed at once', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var tapped = 0;
    const HealthConnect().onRouteTapped(() => tapped++);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'deadbug/health_connect',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('routeTapped'),
          ),
          (_) {},
        );
    expect(tapped, 1);
  });

  group('the background import', () {
    test('skips the import when no one is signed in', () async {
      final calls = <String>[];
      await backgroundImportWith(
        signIn: () async => calls.add('sign in'),
        signedIn: () => false,
        import: () async => calls.add('import'),
        done: () async => calls.add('done'),
      );
      expect(calls, ['sign in', 'done']);
    });

    test('says done even when something fails', () async {
      final calls = <String>[];
      await backgroundImportWith(
        signIn: () async => calls.add('sign in'),
        signedIn: () => true,
        import: () async => throw Exception('no signal'),
        done: () async => calls.add('done'),
      );
      expect(calls, ['sign in', 'done']);
    });

    test(
      'hands over the plan for the reminder, even if the import fails',
      () async {
        for (final fails in [false, true]) {
          final calls = <String>[];
          await backgroundImportWith(
            signIn: () async => calls.add('sign in'),
            signedIn: () => true,
            import: () async {
              calls.add('import');
              if (fails) throw Exception('no signal');
            },
            reminders: () async => calls.add('reminders'),
            done: () async => calls.add('done'),
          );
          expect(calls, ['sign in', 'import', 'reminders', 'done']);
        }
      },
    );

    test('not when no one is signed in', () async {
      final calls = <String>[];
      await backgroundImportWith(
        signIn: () async => calls.add('sign in'),
        signedIn: () => false,
        import: () async => calls.add('import'),
        reminders: () async => calls.add('reminders'),
        done: () async => calls.add('done'),
      );
      expect(calls, ['sign in', 'done']);
    });
  });

  group('tapping "Health Connect connected"', () {
    Future<void> tapConnected(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthConnectProvider.overrideWithValue(hc),
            healthConnectConnectedProvider.overrideWith((ref) async => true),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => connectHealthConnect(context, ref),
                  child: const Text('Connect'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
    }

    testWidgets('asks for background access, then notifications', (
      tester,
    ) async {
      await tapConnected(tester);
      expect(hc.asked, isTrue);
      expect(hc.askedNotifications, isTrue);
      expect(hc.scheduled, isTrue);
      expect(find.textContaining('get a notification'), findsOneWidget);
    });

    testWidgets('says what turning it down means', (tester) async {
      hc.backgroundIfAsked = 'off';
      await tapConnected(tester);
      expect(hc.askedNotifications, isFalse);
      expect(hc.scheduled, isFalse);
      expect(find.textContaining('Without background access'), findsOneWidget);
    });

    testWidgets('already on: nothing to ask', (tester) async {
      hc.background = 'on';
      await tapConnected(tester);
      expect(hc.asked, isFalse);
      expect(find.textContaining('get a notification'), findsOneWidget);
    });

    testWidgets('a phone that can\'t check in the background says so', (
      tester,
    ) async {
      hc.background = 'unavailable';
      await tapConnected(tester);
      expect(hc.asked, isFalse);
      expect(hc.scheduled, isFalse);
      expect(
        find.textContaining('can\'t check in the background'),
        findsOneWidget,
      );
    });
  });

  test('TEMPORARY: a trace goes to the Error log when it changes', () async {
    Future<List<String>> traced() async => [
      for (final e in await errorLog.entries())
        if (e.message.startsWith('Health Connect trace')) e.message,
    ];
    hc.records.addAll(['a', 'b']);
    hc.traces['a'] = {'id': 'a', 'read': 'end+60s', 'state': 'no distance'};
    await importActivities(api, hc);
    expect(sentKeys, isNot(contains('_trace')));
    expect(await traced(), [
      'Health Connect trace (temporary): a read end+60s | no distance',
    ]);

    // The same again later: not logged twice.
    hc.traces['a'] = {'id': 'a', 'read': 'end+960s', 'state': 'no distance'};
    await importActivities(api, hc);
    expect(await traced(), hasLength(1));

    hc.traces['a'] = {'id': 'a', 'read': 'end+1860s', 'state': 'sent 5000 m'};
    await importActivities(api, hc);
    expect(await traced(), hasLength(2));
    expect((await traced()).last, contains('end+1860s | sent 5000 m'));
  });

  test('a long ride sends one heart-rate reading every 5 seconds', () async {
    // Six hours at one a second: more than the API keeps.
    hc.records.add('ride');
    hc.heartRate['ride'] = [
      for (var t = 0; t < 6 * 3600; t++) [t, 120],
    ];
    await importActivities(api, hc);
    expect(sentHeartRate, hasLength(6 * 3600 ~/ 5));
    expect(sentHeartRate!.take(3), [
      [0, 120],
      [5, 120],
      [10, 120],
    ]);
  });

  test('thinning keeps uneven readings that are far enough apart', () {
    expect(
      thinHeartRate([
        [0, 100],
        [3, 101],
        [6, 102],
        [7, 103],
        [20, 104],
      ]),
      [
        [0, 100],
        [6, 102],
        [20, 104],
      ],
    );
  });

  group('a failed import', () {
    // The Error log is one for the whole app, so earlier tests' lines stay.
    setUp(() => errorLog.clear());

    Future<List<String>> logged() async => [
      for (final e in await errorLog.entries())
        if (e.message.startsWith('Run import failed')) e.message,
    ];

    test('goes in the Error log once while it keeps failing', () async {
      hc.records.add('a');
      refuse = true;
      expect(await tryImportActivities(api, hc), 0);
      await tryImportActivities(api, hc);
      expect(await logged(), ['Run import failed: Too many readings']);
      final lines = await errorLog.entries();
      expect(lines.last.count, 1);
    });

    test('is logged again after a good import', () async {
      hc.records.add('a');
      refuse = true;
      await tryImportActivities(api, hc);
      refuse = false;
      await tryImportActivities(api, hc);
      refuse = true;
      await tryImportActivities(api, hc);
      expect((await errorLog.entries()).last.count, 2);
    });

    test('is logged again if its line went missing', () async {
      // e.g. the open app rewrote the log while the background import wrote.
      hc.records.add('a');
      refuse = true;
      await tryImportActivities(api, hc);
      await errorLog.clear();
      await tryImportActivities(api, hc);
      expect(await logged(), ['Run import failed: Too many readings']);
    });

    test('names the activity the API refused', () {
      final e = refusedImport(
        ApiException(
          422,
          'Input should be greater than or equal to 0',
          where: ['body', 1, 'calories_kcal'],
        ),
        [
          {'source_record_id': 'a'},
          {
            'sport': 'cycling',
            'source_app': 'com.garmin.android.apps.connectmobile',
            'started_at': '2026-12-14T08:00:00Z',
          },
        ],
      );
      expect(
        e?.message,
        'Input should be greater than or equal to 0 (calories_kcal) in the '
        'cycling from com.garmin.android.apps.connectmobile started '
        '2026-12-14T08:00:00Z',
      );
      expect(
        refusedImport(ApiException(422, 'x', where: ['body']), []),
        isNull,
      );
      expect(refusedImport(ApiException(500, 'x'), []), isNull);
    });

    test('the line names the activity the API refused', () async {
      // 101 activities go in two batches; the first activity of the second
      // is refused, and its index counts from that batch's start.
      hc.records.addAll([for (var i = 0; i < 101; i++) 'r$i']);
      final batches = <int>[];
      final refusing = ApiClient(
        baseUrl: 'http://api',
        apiKey: 'key',
        httpClient: MockClient((request) async {
          final sent = jsonDecode(request.body) as List;
          batches.add(sent.length);
          if (batches.length == 1) {
            return http.Response(
              jsonEncode([
                for (final a in sent) summary(a['source_record_id'] as String),
              ]),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'detail': [
                {
                  'msg': 'Input should be greater than or equal to 0',
                  'loc': ['body', 0, 'calories_kcal'],
                },
              ],
            }),
            422,
          );
        }),
      );
      await tryImportActivities(refusing, hc);
      expect(batches, [100, 1]);
      expect(await logged(), [
        'Run import failed: Input should be greater than or equal to 0 '
            '(calories_kcal) in the running from app-r100 started '
            '2026-12-01T07:00:00Z',
      ]);
    });

    test('no signal passes quietly', () async {
      hc.records.add('a');
      offline = true;
      await tryImportActivities(api, hc);
      expect(await logged(), isEmpty);
    });
  });
}
