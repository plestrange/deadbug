import 'dart:convert';

import 'package:deadbug/activities/activity.dart';
import 'package:deadbug/activities/health_connect.dart';
import 'package:deadbug/api/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Health Connect with [records] in it, and the notifications it was asked
/// to post.
class FakeHealthConnect extends HealthConnect {
  FakeHealthConnect();

  final records = <String>[];
  final notified = <Map<String, String>>[];

  @override
  Future<bool> hasPermissions() async => true;

  @override
  Future<List<Map<String, dynamic>>> read(DateTime since) async => [
    for (final id in records) {'source_record_id': id},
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
  // The API sends back each record as an activity with the same id.
  final api = ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      final sent = jsonDecode(request.body) as List;
      return http.Response(
        jsonEncode([for (final a in sent) summary(a['source_record_id'])]),
        200,
      );
    }),
  );

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    hc = FakeHealthConnect();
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
}
