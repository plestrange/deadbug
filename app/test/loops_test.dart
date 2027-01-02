import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/loops/gpx.dart';
import 'package:deadbug/loops/loop.dart';
import 'package:deadbug/loops/loop_map.dart';
import 'package:deadbug/loops/map_tiles.dart';
import 'package:deadbug/plan/reminders.dart';
import 'package:deadbug/providers.dart';
import 'package:deadbug/router.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

// Every route here is made up, near latitude 0, longitude 0.
const square = [
  [0.01, 0.01],
  [0.01, 0.02],
  [0.02, 0.02],
  [0.02, 0.01],
  [0.01, 0.01],
];

Map<String, dynamic> loop(
  String id,
  String name, {
  double distanceM = 4437.9,
}) => {'id': id, 'name': name, 'distance_m': distanceM, 'points': square};

Uint8List gpx({String? name = 'Park loop'}) => utf8.encode(
  '<gpx><trk>${name == null ? '' : '<name>$name</name>'}<trkseg>'
  '${[for (final [lat, lon] in square) '<trkpt lat="$lat" lon="$lon"/>'].join()}'
  '</trkseg></trk></gpx>',
);

void main() {
  /// What the API holds, and the requests to /loops that change it.
  late List<Map<String, dynamic>> stored;
  late List<http.Request> changes;

  /// Answers the next change instead of the API, if set.
  Future<http.Response> Function(http.Request)? instead;
  late bool offline;

  /// What the file chooser gives.
  Future<Uint8List?> Function() pick = () async => gpx();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    stored = [];
    changes = [];
    instead = null;
    offline = false;
    pick = () async => gpx();
  });

  http.Response json(Object? body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> api(http.Request request) async {
    final path = request.url.path;
    if (offline || !path.startsWith('/loops')) {
      throw http.ClientException('offline');
    }
    if (request.method == 'GET') return json(stored);
    changes.add(request);
    if (instead case final answer?) {
      instead = null;
      return answer(request);
    }
    final id = path.split('/').last;
    switch (request.method) {
      case 'POST':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final known = stored.where((l) => l['id'] == body['id']).firstOrNull;
        if (known == null) stored.add(body);
        return json(known ?? body, 201);
      case 'PATCH':
        final at = stored.indexWhere((l) => l['id'] == id);
        stored[at] = {
          ...stored[at],
          ...jsonDecode(request.body) as Map<String, dynamic>,
        };
        return json(stored[at]);
      default:
        if (!stored.any((l) => l['id'] == id)) {
          return json({'detail': 'Loop not found'}, 404);
        }
        stored.removeWhere((l) => l['id'] == id);
        return http.Response('', 204);
    }
  }

  Future<void> open(
    WidgetTester tester,
    String location, {
    String unit = 'mi',
  }) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          distanceUnitProvider.overrideWith((ref) => unit),
          mapTilesProvider.overrideWith((ref, brightness) => null),
          reminderSyncProvider.overrideWith((ref) {}),
          pickGpxProvider.overrideWithValue(() => pick()),
          apiClientProvider.overrideWithValue(
            ApiClient(
              baseUrl: 'http://api',
              apiKey: 'key',
              httpClient: MockClient(api),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    router.go(location);
    await tester.pumpAndSettle();
    addTearDown(() => router.go('/plan'));
  }

  String location() => router.routerDelegate.currentConfiguration.uri.path;

  Finder field(String label) => find.widgetWithText(TextField, label);

  String typed(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!.text;

  final save = find.widgetWithText(FilledButton, 'Save');

  bool canSave(WidgetTester tester) =>
      tester.widget<FilledButton>(save).onPressed != null;

  Future<void> choose(WidgetTester tester) async {
    await tester.tap(find.textContaining('hoose'));
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> body(http.Request request) =>
      jsonDecode(request.body) as Map<String, dynamic>;

  group('the list', () {
    testWidgets('opens from Plan', (tester) async {
      await open(tester, '/plan');
      await tester.tap(find.byTooltip('Loops'));
      await tester.pumpAndSettle();
      expect(location(), '/plan/loops');
    });

    testWidgets('each loop: its name, distance and map', (tester) async {
      stored = [
        loop('l1', 'Park loop'),
        loop('l2', 'River loop', distanceM: 3218.688),
      ];
      await open(tester, '/plan/loops');
      expect(find.text('Park loop'), findsOneWidget);
      expect(find.text('2.76 mi'), findsOneWidget);
      expect(find.text('River loop'), findsOneWidget);
      expect(find.text('2.00 mi'), findsOneWidget);
      expect(find.byType(LoopMap), findsNWidgets(2));

      // Anywhere on the card, its map too.
      await tester.tapAt(tester.getCenter(find.byType(LoopMap).last));
      await tester.pumpAndSettle();
      expect(location(), '/plan/loops/l2');
    });

    testWidgets('in kilometres', (tester) async {
      stored = [loop('l1', 'Park loop')];
      await open(tester, '/plan/loops', unit: 'km');
      expect(find.text('4.44 km'), findsOneWidget);
    });

    testWidgets('no loops yet', (tester) async {
      await open(tester, '/plan/loops');
      expect(
        find.text(
          'Add your first loop from a GPX file. MapMyRun and Garmin Connect '
          'can both export one.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Add a loop'));
      await tester.pumpAndSettle();
      expect(location(), '/plan/loops/new');
    });

    testWidgets('without signal, the loops last loaded', (tester) async {
      await LocalStore().saveLoops([loop('l1', 'Park loop')]);
      offline = true;
      await open(tester, '/plan/loops');
      expect(find.text('Park loop'), findsOneWidget);
      await tester.tap(find.text('Park loop'));
      await tester.pumpAndSettle();
      expect(find.byType(LoopMap), findsOneWidget);
    });
  });

  group('adding', () {
    testWidgets('a file, checked, then saved', (tester) async {
      stored = [loop('l1', 'River loop')];
      await open(tester, '/plan/loops');
      await tester.tap(find.text('Add a loop'));
      await tester.pumpAndSettle();
      expect(canSave(tester), isFalse);
      await choose(tester);
      expect(find.byType(LoopMap), findsOneWidget);
      expect(typed(tester, 'Name'), 'Park loop');
      expect(typed(tester, 'Distance'), '2.76');
      expect(find.text('mi'), findsOneWidget);

      await tester.tap(save);
      await tester.pumpAndSettle();
      final sent = body(changes.single);
      expect(changes.single.method, 'POST');
      expect(sent.keys, {'id', 'name', 'distance_m', 'points'});
      expect(sent['name'], 'Park loop');
      // As worked out, not the rounded one shown.
      expect(sent['distance_m'], readGpx(gpx()).distanceM);
      expect(sent['points'], square);
      expect(location(), '/plan/loops/${sent['id']}');
      expect(find.text('Park loop'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(LoopMap), findsNWidgets(2));
    });

    testWidgets('a corrected distance', (tester) async {
      await open(tester, '/plan/loops/new');
      await choose(tester);
      await tester.enterText(field('Distance'), '2.5');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(body(changes.single)['distance_m'], closeTo(4023.36, 0.001));
    });

    testWidgets("a name or distance that won't do keeps Save off", (
      tester,
    ) async {
      pick = () async => gpx(name: null);
      await open(tester, '/plan/loops/new');
      await choose(tester);
      expect(canSave(tester), isFalse); // the file had no name
      await tester.enterText(field('Name'), 'Park loop');
      await tester.pump();
      expect(canSave(tester), isTrue);
      for (final distance in ['', '0', 'x', '1.2.3', '5000']) {
        await tester.enterText(field('Distance'), distance);
        await tester.pump();
        expect(canSave(tester), isFalse, reason: distance);
      }
      await tester.enterText(field('Distance'), '2,5');
      await tester.pump();
      expect(canSave(tester), isTrue);
    });

    testWidgets('a file with no route says so', (tester) async {
      pick = () async => utf8.encode('Not a route');
      await open(tester, '/plan/loops/new');
      await choose(tester);
      expect(find.text("This file isn't a GPX file."), findsOneWidget);
      expect(canSave(tester), isFalse);
      expect(changes, isEmpty);

      // Then a good one.
      pick = () async => gpx();
      await choose(tester);
      expect(find.text("This file isn't a GPX file."), findsNothing);
      expect(canSave(tester), isTrue);

      // And a bad one again: the good one isn't saved by mistake.
      pick = () async => throw const FormatException('unreadable');
      await choose(tester);
      expect(find.text("Couldn't open this file."), findsOneWidget);
      expect(find.byType(LoopMap), findsNothing);
      expect(canSave(tester), isFalse);
    });

    testWidgets('cancelling the file chooser changes nothing', (tester) async {
      await open(tester, '/plan/loops/new');
      await choose(tester);
      await tester.enterText(field('Name'), 'My loop');
      pick = () async => null;
      await choose(tester);
      expect(typed(tester, 'Name'), 'My loop');
      expect(find.byType(LoopMap), findsOneWidget);
      expect(canSave(tester), isTrue);
    });

    testWidgets('another file keeps a name typed in', (tester) async {
      await open(tester, '/plan/loops/new');
      await choose(tester);
      pick = () async => gpx(name: 'River loop');
      await choose(tester);
      expect(typed(tester, 'Name'), 'River loop');
      await tester.enterText(field('Name'), 'My loop');
      pick = () async => gpx();
      await choose(tester);
      expect(typed(tester, 'Name'), 'My loop');
    });

    testWidgets('a very long name in the file is cut to fit', (tester) async {
      pick = () async => gpx(name: 'x' * 300);
      await open(tester, '/plan/loops/new');
      await choose(tester);
      expect(typed(tester, 'Name'), 'x' * 200);
    });

    testWidgets('Save tapped twice sends one', (tester) async {
      final answer = Completer<http.Response>();
      instead = (_) => answer.future;
      await open(tester, '/plan/loops/new');
      await choose(tester);
      await tester.tap(save);
      await tester.tap(save);
      await tester.pump();
      await tester.tap(save, warnIfMissed: false);
      answer.complete(json(body(changes.first), 201));
      await tester.pumpAndSettle();
      expect(changes, hasLength(1));
    });

    testWidgets('a save that failed is sent again with the same id', (
      tester,
    ) async {
      instead = (_) => throw http.ClientException('offline');
      await open(tester, '/plan/loops/new');
      await choose(tester);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('No signal: not saved.'), findsOneWidget);
      expect(typed(tester, 'Name'), 'Park loop');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(changes, hasLength(2));
      expect(body(changes[0])['id'], body(changes[1])['id']);
      expect(stored, hasLength(1));
    });

    testWidgets('a save that got there unheard, then changed, ends as shown', (
      tester,
    ) async {
      instead = (request) {
        stored.add(body(request));
        throw http.ClientException('lost on the way back');
      };
      await open(tester, '/plan/loops/new');
      await choose(tester);
      await tester.tap(save);
      await tester.pumpAndSettle();
      await tester.enterText(field('Name'), 'My loop');
      await tester.enterText(field('Distance'), '2.5');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(stored.single['name'], 'My loop');
      expect(stored.single['distance_m'], closeTo(4023.36, 0.001));
      expect(find.text('My loop'), findsOneWidget);
    });

    testWidgets('a taken name: said under it, with everything kept', (
      tester,
    ) async {
      const taken = 'You already have a loop called “Park loop”';
      instead = (_) async => json({'detail': taken}, 409);
      await open(tester, '/plan/loops/new');
      await choose(tester);
      await tester.enterText(field('Distance'), '2.5');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: field('Name'), matching: find.text(taken)),
        findsOneWidget,
      );
      expect(typed(tester, 'Name'), 'Park loop');
      expect(typed(tester, 'Distance'), '2.5');
      expect(find.byType(LoopMap), findsOneWidget);
      await tester.enterText(field('Name'), 'Park loop 2');
      await tester.pump();
      expect(find.text(taken), findsNothing);
    });
  });

  group("a loop's page", () {
    Future<void> menu(WidgetTester tester, String item) async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    testWidgets('its map and distance; the map moves every way', (
      tester,
    ) async {
      stored = [loop('l1', 'Park loop')];
      await open(tester, '/plan/loops/l1');
      expect(find.text('Park loop'), findsOneWidget);
      expect(find.text('2.76 mi'), findsOneWidget);
      LatLngBounds view() =>
          MapCamera.of(tester.element(find.byType(PolylineLayer)))
              .visibleBounds;
      final before = view();
      await tester.drag(find.byType(LoopMap), const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(view().center.latitude, greaterThan(before.center.latitude));
    });

    testWidgets('rename', (tester) async {
      stored = [loop('l1', 'Park loop')];
      await open(tester, '/plan/loops/l1');
      await menu(tester, 'Rename');
      const taken = 'You already have a loop called “River loop”';
      instead = (_) async => json({'detail': taken}, 409);
      await tester.enterText(find.byType(TextField), 'River loop');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text(taken), findsOneWidget); // still open, to change it
      await tester.enterText(find.byType(TextField), ' Lake loop ');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(body(changes.last), {'name': 'Lake loop'});
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Lake loop'), findsOneWidget);
    });

    testWidgets('correct the distance', (tester) async {
      stored = [loop('l1', 'Park loop')];
      await open(tester, '/plan/loops/l1');
      await menu(tester, 'Correct distance');
      // Left alone, nothing is sent: it would save the rounded one.
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(changes, isEmpty);

      await menu(tester, 'Correct distance');
      await tester.enterText(find.byType(TextField), '2.5');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(body(changes.single).keys, ['distance_m']);
      expect(body(changes.single)['distance_m'], closeTo(4023.36, 0.001));
      expect(find.text('2.50 mi'), findsOneWidget);
    });

    testWidgets('remove asks first, then leaves the list', (tester) async {
      stored = [loop('l1', 'Park loop'), loop('l2', 'River loop')];
      await open(tester, '/plan/loops/l1');
      await menu(tester, 'Remove');
      expect(find.text('Remove Park loop?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);

      await menu(tester, 'Remove');
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(changes.single.method, 'DELETE');
      expect(location(), '/plan/loops');
      expect(find.text('River loop'), findsOneWidget);
      expect(find.byType(LoopMap), findsOneWidget);
    });

    testWidgets('no signal: not removed', (tester) async {
      stored = [loop('l1', 'Park loop')];
      await open(tester, '/plan/loops/l1');
      instead = (_) => throw http.ClientException('offline');
      await menu(tester, 'Remove');
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(find.text('No signal: not removed.'), findsOneWidget);
      expect(location(), '/plan/loops/l1');
    });

    testWidgets('a removal that got there unheard: trying again finishes it', (
      tester,
    ) async {
      stored = [loop('l1', 'Park loop'), loop('l2', 'River loop')];
      await open(tester, '/plan/loops/l1');
      instead = (_) {
        stored.removeWhere((l) => l['id'] == 'l1');
        throw http.ClientException('lost on the way back');
      };
      for (var i = 0; i < 2; i++) {
        await menu(tester, 'Remove');
        await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
        await tester.pumpAndSettle();
      }
      expect(changes, hasLength(2));
      expect(location(), '/plan/loops');
      expect(find.text('Park loop'), findsNothing);
      expect(find.text('River loop'), findsOneWidget);
    });

    testWidgets('one that is gone', (tester) async {
      await open(tester, '/plan/loops/gone');
      expect(find.text("This loop isn't here any more."), findsOneWidget);
      await tester.tap(find.text('See your loops'));
      await tester.pumpAndSettle();
      expect(location(), '/plan/loops');
    });
  });
}
