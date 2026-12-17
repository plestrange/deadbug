import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ApiClient clientReturning(int status, Object? body) => ApiClient(
  baseUrl: 'http://api',
  apiKey: 'key',
  httpClient: MockClient(
    (request) async => http.Response(jsonEncode(body), status),
  ),
);

void main() {
  test('sends the dev key and decodes JSON', () async {
    late http.BaseRequest sent;
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        sent = request;
        return http.Response('[{"name": "Dead Bug"}]', 200);
      }),
    );
    final result = await api.get('/exercises', query: {'search': 'dead'});
    expect(sent.headers['X-API-Key'], 'key');
    expect(sent.url.toString(), 'http://api/exercises?search=dead');
    expect(result, [
      {'name': 'Dead Bug'},
    ]);
  });

  test('a page that isn\'t from the API counts as unreachable', () async {
    ApiClient page(int status) => ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((_) async => http.Response('<html>', status)),
    );
    for (final status in [200, 503]) {
      await expectLater(
        page(status).get('/x'),
        throwsA(
          isA<ApiException>().having((e) => e.isTemporary, 'temporary', isTrue),
        ),
      );
    }
    expect(ApiException(404, 'Not found').isTemporary, isFalse);
  });

  test('error with a plain message', () {
    expect(
      clientReturning(409, {'detail': 'This workout changed'}).get('/x'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.statusCode, 'status', 409)
            .having((e) => e.message, 'message', 'This workout changed'),
      ),
    );
  });

  test('error with a message object, e.g. a name clash', () {
    expect(
      clientReturning(409, {
        'detail': {'message': 'You already have Bird dog', 'existing_id': '1'},
      }).post('/exercises', {}),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'You already have Bird dog',
        ),
      ),
    );
  });

  test('invalid input shows the first problem', () {
    expect(
      clientReturning(422, {
        'detail': [
          {
            'msg': 'Field required',
            'loc': ['body', 'name'],
          },
        ],
      }).post('/workouts', {}),
      throwsA(
        isA<ApiException>()
            .having((e) => e.message, 'message', 'Field required')
            .having((e) => e.where, 'where', ['body', 'name']),
      ),
    );
  });

  group('signed in', () {
    late http.BaseRequest sent;
    ApiClient signedIn(Future<String?> Function() idToken) => ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      idToken: idToken,
      httpClient: MockClient((request) async {
        sent = request;
        return http.Response('{}', 200);
      }),
    );

    test('sends the ID token instead of the dev key', () async {
      await signedIn(() async => 'token-1').get('/me');
      expect(sent.headers['Authorization'], 'Bearer token-1');
      expect(sent.headers.containsKey('X-API-Key'), isFalse);
    });

    test('no token yet: nothing is sent but the dev key', () async {
      await signedIn(() async => null).get('/me');
      expect(sent.headers.containsKey('Authorization'), isFalse);
    });

    test('a token that can\'t be renewed counts as no signal', () {
      expect(
        signedIn(() async => throw Exception('network')).get('/me'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 0)),
      );
    });
  });
}
