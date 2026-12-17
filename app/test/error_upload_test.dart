import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/errors/error_log.dart';
import 'package:deadbug/errors/error_upload.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ErrorLog log;
  late List<List<dynamic>> posted;
  late bool online;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    log = ErrorLog(
      SharedPreferencesAsync(),
      () => DateTime.utc(2026, 12, 8, 17),
    );
    posted = [];
    online = true;
  });

  ApiClient api() => ApiClient(
    baseUrl: 'http://api',
    apiKey: 'key',
    httpClient: MockClient((request) async {
      if (!online) throw http.ClientException('No signal');
      expect((request.method, request.url.path), ('POST', '/app-errors'));
      posted.add(jsonDecode(request.body) as List<dynamic>);
      return http.Response('', 204);
    }),
  );

  test('sends new lines once, with the build', () async {
    await log.seen('/workouts');
    await log.record('async', 'boom', null);
    expect(await uploadErrors(api(), log, appBuild: '212'), 1);
    final [line] = posted.single;
    expect(line, {
      'id': isNotEmpty,
      'time': '2026-12-08T17:00:00.000Z',
      'kind': 'async',
      'message': 'boom',
      'route': '/workouts',
      'stack': null,
      'count': 1,
      'app_build': '212',
    });

    expect(await uploadErrors(api(), log), 0);
    expect(posted, hasLength(1));
  });

  test('a line that counts up goes again with the same id', () async {
    await log.record('async', 'boom', null);
    await uploadErrors(api(), log);
    await log.record('async', 'boom', null);
    await uploadErrors(api(), log);
    expect(posted[1].single['id'], posted[0].single['id']);
    expect(posted[1].single['count'], 2);
  });

  test('an over-long line goes cut to what the API takes', () async {
    // Code points, as the API counts them: an emoji is one, not two.
    await log.seen('/${'🏃' * 3000}');
    await log.record(
      'flutter',
      'x' * 30000,
      StackTrace.fromString('🏃' * 30000),
    );
    await uploadErrors(api(), log);
    final line = posted.single.single as Map;
    expect((line['message'] as String).runes.length, 20000);
    expect((line['route'] as String).runes.length, 2000);
    expect((line['stack'] as String).runes.length, 20000);
    expect(await log.unsent(), isEmpty);
    // The phone keeps the whole line.
    expect((await log.entries()).single.message, hasLength(30000));
  });

  test('half an emoji goes replaced, as the database refuses it', () async {
    await log.record('async', 'a\uD83Cb', null);
    await uploadErrors(api(), log);
    expect(posted.single.single['message'], 'a\uFFFDb');
  });

  test('NUL goes without, as the database refuses it', () async {
    await log.seen('/a\u0000b');
    await log.record(
      'async',
      'bad \u0000byte',
      StackTrace.fromString('x\u0000y'),
    );
    await uploadErrors(api(), log);
    final line = posted.single.single as Map;
    expect(line['message'], 'bad byte');
    expect(line['route'], '/ab');
    expect(line['stack'], 'xy');
  });

  test('times go as UTC', () async {
    log = ErrorLog(SharedPreferencesAsync(), () => DateTime(2026, 12, 8, 9));
    await log.record('async', 'boom', null);
    await uploadErrors(api(), log);
    final sent = DateTime.parse(posted.single.single['time'] as String);
    expect(sent.isAtSameMomentAs(DateTime(2026, 12, 8, 9)), isTrue);
    expect(posted.single.single['time'], endsWith('Z'));
  });

  test('without signal, lines wait for next time', () async {
    await log.record('async', 'boom', null);
    online = false;
    expect(await uploadErrors(api(), log), 0);
    expect(await log.entries(), hasLength(1)); // no line about the failure
    online = true;
    expect(await uploadErrors(api(), log), 1);
  });
}
