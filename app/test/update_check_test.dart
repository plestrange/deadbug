import 'dart:convert';

import 'package:deadbug/web/update_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final site = Uri.parse('https://deadbug.web.app/plan/running/p1');

  MockClient serving(int status, String body, [List<Uri>? asked]) =>
      MockClient((request) async {
        asked?.add(request.url);
        return http.Response(body, status);
      });

  test('a newer build on the server is offered', () async {
    final asked = <Uri>[];
    final client = serving(200, jsonEncode({'build': '42'}), asked);
    expect(await newerBuild(client, '41', site: site), '42');
    // From the root, wherever the tab is, and never from a cache.
    expect(asked.single.path, '/build.json');
    expect(asked.single.queryParameters, contains('at'));
  });

  test('the same build, or one it can\'t tell, is not', () async {
    final same = serving(200, jsonEncode({'build': '41'}));
    expect(await newerBuild(same, '41', site: site), isNull);
    // A local build has no number to compare.
    expect(
      await newerBuild(serving(200, '{"build": "42"}'), '', site: site),
      isNull,
    );
    // No file yet (an older deploy): the app's page comes back instead.
    expect(
      await newerBuild(serving(200, '<!DOCTYPE html>'), '41', site: site),
      isNull,
    );
    expect(await newerBuild(serving(404, ''), '41', site: site), isNull);
    expect(
      await newerBuild(serving(200, '{"build": ""}'), '41', site: site),
      isNull,
    );
  });

  test('offline is not', () async {
    final offline = MockClient((_) async => throw http.ClientException('x'));
    expect(await newerBuild(offline, '41', site: site), isNull);
  });
}
