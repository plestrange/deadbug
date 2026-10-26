import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/screens/exercise_images.dart';
import 'package:deadbug/screens/exercise_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'exercise_edit_test.dart' show exercise;

Map<String, dynamic> credit(String author) => {
  'credit': '$author · CC-BY-SA 4 · wger',
  'author': author,
  'author_url': null,
  'license': 'CC-BY-SA 4',
  'license_url': 'https://creativecommons.org/licenses/by-sa/4.0/',
  'source_url': 'https://wger.de/en/exercise/10/view-base',
  'derivative_source_url': null,
};

/// A JSON response in UTF-8, as the API sends: credits use "·".
http.Response json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

void main() {
  late List<Map<String, dynamic>> media;
  late List<http.Request> requests;

  Widget app(String location) => ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(
        ApiClient(
          baseUrl: 'http://api',
          apiKey: 'key',
          httpClient: MockClient((request) async {
            requests.add(request);
            final path = request.url.path;
            if (path.endsWith('/image-search')) {
              return json([
                {
                  ...credit('Everkinetic'),
                  'source': 'wger',
                  'ref': 'good',
                  'exercise_name': 'Bird Dog',
                  'thumbnail_url': 'https://wger.de/good.png',
                },
              ], 200);
            }
            if (request.method == 'POST') {
              media.add({
                ...credit('Everkinetic'),
                'id': 'm2',
                'kind': 'image',
                'url': 'https://storage/m2.png',
                'mine': true,
              });
              return json(media.last, 201);
            }
            if (request.method == 'DELETE') {
              media.removeWhere((m) => path.endsWith('/${m['id']}'));
              return http.Response('', 204);
            }
            return json({...exercise('plank', custom: false), 'media': media});
          }),
        ),
      ),
    ],
    child: MaterialApp.router(
      routerConfig: GoRouter(
        initialLocation: location,
        routes: [
          GoRoute(
            path: '/exercises/:id',
            builder: (_, s) => ExerciseScreen(id: s.pathParameters['id']!),
            routes: [
              GoRoute(
                path: 'images',
                builder: (_, s) =>
                    ImageSearchScreen(exerciseId: s.pathParameters['id']!),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  setUp(() {
    media = [];
    requests = [];
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app('/exercises/plank'));
    await tester.pumpAndSettle();
  }

  testWidgets('an image shows its credit, with the details a tap away', (
    tester,
  ) async {
    media = [
      {
        ...credit('Everkinetic'),
        'id': 'm1',
        'kind': 'image',
        'url': 'https://storage/m1.png',
        'mine': false,
      },
    ];
    await open(tester);
    expect(find.text('Everkinetic · CC-BY-SA 4 · wger'), findsOneWidget);
    expect(find.text('Find another image'), findsOneWidget);

    await tester.tap(find.text('Everkinetic · CC-BY-SA 4 · wger'));
    await tester.pumpAndSettle();
    expect(find.text('Image credit'), findsOneWidget);
    expect(find.text('CC-BY-SA 4'), findsOneWidget);
    expect(find.text('From wger'), findsOneWidget);
    expect(find.text('Remove this image'), findsNothing); // imported
  });

  testWidgets('find an image, add it, then remove it', (tester) async {
    await open(tester);
    await tester.tap(find.text('Find an image'));
    await tester.pumpAndSettle();
    final search = requests.lastWhere(
      (r) => r.url.path.endsWith('/image-search'),
    );
    expect(search.url.queryParameters['q'], 'Plank'); // the exercise's name

    await tester.tap(find.text('Bird Dog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this image'));
    await tester.pumpAndSettle();
    final post = requests.lastWhere((r) => r.method == 'POST');
    expect(jsonDecode(post.body), {'source': 'wger', 'ref': 'good'});
    expect(find.text('Find another image'), findsOneWidget); // back, with it

    await tester.tap(find.text('Everkinetic · CC-BY-SA 4 · wger'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this image'));
    await tester.pumpAndSettle();
    expect(requests.last.method, 'GET'); // reloaded after the DELETE
    expect(find.text('Find an image'), findsOneWidget);
  });
}
