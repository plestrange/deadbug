import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/history/history.dart' show clockProvider;
import 'package:deadbug/plan/reminders.dart';
import 'package:deadbug/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// The background job's refresh of the morning reminder's texts.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const seven = TimeOfDay(hour: 7, minute: 0);

  group('when to fetch', () {
    final dec7 = DateTime(2026, 12, 7);
    test('only in the few hours before the reminder', () {
      expect(
        dueForRefresh(dec7.add(const Duration(hours: 5)), seven, null),
        isTrue,
      );
      expect(
        dueForRefresh(dec7.add(const Duration(hours: 2)), seven, null),
        isFalse,
      ); // overnight
      expect(
        dueForRefresh(dec7.add(const Duration(hours: 12)), seven, null),
        isFalse,
      ); // after it went off
      // Just before midnight for a reminder just after.
      expect(
        dueForRefresh(
          DateTime(2026, 12, 6, 23),
          const TimeOfDay(hour: 0, minute: 30),
          null,
        ),
        isTrue,
      );
    });

    test('and not again soon after the last fetch', () {
      final five = dec7.add(const Duration(hours: 5));
      final last = five.subtract(const Duration(minutes: 30));
      expect(dueForRefresh(five, seven, last), isFalse);
      expect(
        dueForRefresh(five.add(const Duration(hours: 1)), seven, last),
        isTrue,
      );
    });
  });

  group('refreshing', () {
    late List<MethodCall> sent;
    late int fetches;
    late bool offline;
    var now = DateTime(2026, 12, 7, 5); // Monday, two hours before

    setUp(() async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      sent = [];
      fetches = 0;
      offline = false;
      now = DateTime(2026, 12, 7, 5);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('deadbug/plan'), (
            call,
          ) async {
            sent.add(call);
            return null;
          });
    });

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(() => now),
          distanceUnitProvider.overrideWith((ref) async => 'km'),
          apiClientProvider.overrideWithValue(
            ApiClient(
              baseUrl: 'http://api',
              apiKey: 'key',
              httpClient: MockClient((request) async {
                fetches++;
                if (offline) throw http.ClientException('no signal');
                expect(request.url.queryParameters['from'], '2026-12-07');
                return http.Response(
                  jsonEncode({
                    'slots': [
                      {
                        'id': 's1',
                        'weekday': 0,
                        'position': 0,
                        'kind': 'running',
                        'target_distance_m': 5000,
                        'active_from': '2026-12-01',
                        'active_until': null,
                      },
                    ],
                    'days': <dynamic>[],
                  }),
                  200,
                );
              }),
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<void> remindAt(int minute) =>
        SharedPreferencesAsync().setInt('plan_reminder_minute', minute);

    test('nothing with the reminder off', () async {
      await refreshReminders(container());
      expect(fetches, 0);
      expect(sent, isEmpty);
    });

    test('hands Android the plan as the API has it, once', () async {
      await remindAt(7 * 60);
      await refreshReminders(container());
      expect(fetches, 1);
      final args = sent.single.arguments as Map;
      expect(args['minute'], 7 * 60);
      expect((args['days'] as Map)['2026-12-07'], 'Run · 5.00 km');
      // A quarter of an hour later: no second fetch.
      now = now.add(const Duration(minutes: 15));
      await refreshReminders(container());
      expect(fetches, 1);
    });

    test('offline leaves Android\'s copy alone', () async {
      await remindAt(7 * 60);
      offline = true;
      await expectLater(refreshReminders(container()), throwsA(anything));
      expect(sent, isEmpty);
    });
  });
}
