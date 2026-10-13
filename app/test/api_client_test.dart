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
          {'msg': 'Field required'},
        ],
      }).post('/workouts', {}),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'Field required',
        ),
      ),
    );
  });
}
