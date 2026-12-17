import 'dart:convert';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/bands/band_widgets.dart';
import 'package:deadbug/bands/bands.dart';
import 'package:deadbug/bands/bands_screen.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/progress/progress.dart';
import 'package:deadbug/sessions/flow.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'flow_test.dart' show block, exercise, session;

/// The sets a new account starts with, as GET /bands sends them, plus a
/// removed blue mini loop between green and black.
Map<String, dynamic> bandsJson() => {
  'kinds': [
    {
      'id': 'mini',
      'name': 'Mini loops',
      'removed': false,
      'bands': [
        for (final (id, colour, removed) in [
          ('yellow', 'yellow', false),
          ('green', 'green', false),
          ('blue', 'blue', true),
          ('black', 'black', false),
          ('red', 'red', false),
        ])
          {'id': id, 'colour': colour, 'note': null, 'removed': removed},
      ],
    },
    {
      'id': 'therapy',
      'name': 'Therapy bands',
      'removed': false,
      'bands': [
        {'id': 't-red', 'colour': 'red', 'note': 'long', 'removed': false},
      ],
    },
  ],
};

final bands = Bands.fromJson(bandsJson());

Map<String, dynamic> banded(String name, {String? target, String? last}) => {
  ...exercise(
    name,
    targetReps: 12,
    last: last == null ? null : {'reps': 10, 'band_id': last},
  ),
  'tracks_band': true,
  'band_kind_id': 'mini',
  'target_band_id': target,
};

void main() {
  group('bands', () {
    test('lighter and heavier step within the set, past removed ones', () {
      expect(bands.step('mini', 'green', 1)?.id, 'black'); // blue is gone
      expect(bands.step('mini', 'black', -1)?.id, 'green');
      expect(bands.step('mini', 'yellow', -1), isNull);
      expect(bands.step('mini', 'red', 1), isNull);
      // A removed band steps to its live neighbours.
      expect(bands.step('mini', 'blue', 1)?.id, 'black');
      // From nothing, heavier is the lightest.
      expect(bands.step('mini', null, 1)?.id, 'yellow');
      expect(bands.lightest('mini')?.id, 'yellow');
    });

    test('names', () {
      expect(bands.label('green'), 'Green');
      expect(bands.label('t-red'), 'Red (long)');
      expect(bands.label('blue'), 'Blue'); // removed, still named
      expect(bands.label('unknown'), 'Band');
      // Elsewhere a colour comes with its set.
      expect(bands.fullLabel('green'), 'Green mini loop');
      expect(bands.fullLabel('t-red'), 'Red (long) therapy band');
      expect(bands.fullLabel('unknown'), 'Band');
      expect(bands.kindOf('t-red')?.name, 'Therapy bands');
      expect(bands.live.map((k) => k.name), ['Mini loops', 'Therapy bands']);
    });
  });

  group('logging a band', () {
    test(
      'the workout\'s band first, then last time\'s, then this session\'s',
      () {
        var s = session([
          block('Legs', 'circuit', 2, [
            banded('Monster walk', target: 'green', last: 'black'),
          ]),
        ]);
        expect(s.prefill(s.current!).bandId, 'green');

        s = session([
          block('Legs', 'circuit', 2, [banded('Monster walk', last: 'black')]),
        ]);
        final v = s.prefill(s.current!);
        expect(v.bandId, 'black');
        v.bandId = 'red';
        final [log] = s.log(s.current!, v);
        expect(log.bandId, 'red');
        expect(s.prefill(s.current!).bandId, 'red'); // round 2 carries on

        // The first time, nothing: the screen starts at the lightest.
        s = session([
          block('Legs', 'circuit', 1, [banded('Monster walk')]),
        ]);
        expect(s.prefill(s.current!).bandId, isNull);
      },
    );

    test('History names the band', () {
      final set = SetLog(
        id: 's1',
        round: 1,
        side: 'left',
        reps: 12,
        bandId: 'green',
        completedAt: DateTime(2026, 12, 1),
      );
      expect(describeSet(set, bands: bands), 'Left Green mini loop 12 reps');
      expect(describeSet(set, withSide: false), 'Band 12 reps');
    });

    test('a swap keeps the band only from the same set', () {
      final s = session([
        block('Legs', 'circuit', 1, [banded('Monster walk', target: 'green')]),
      ]);
      final original = s.blocks.first.exercises.first;
      final same = s.swap(
        original,
        exerciseId: 'id-Lateral walk',
        exerciseName: 'Lateral walk',
        tracksReps: true,
        tracksDuration: false,
        tracksWeight: false,
        sides: 'both_together',
        bandKindId: 'mini',
      );
      expect([same.tracksBand, same.targetBandId], [true, 'green']);
      final other = s.swap(
        same,
        exerciseId: 'id-Row',
        exerciseName: 'Row',
        tracksReps: true,
        tracksDuration: false,
        tracksWeight: false,
        sides: 'both_together',
        bandKindId: 'therapy',
      );
      expect([other.bandKindId, other.targetBandId], ['therapy', null]);
    });
  });

  group('progress by band', () {
    ExerciseProgress progress(
      List<(int, String, int)> points, {
      bool assists = false,
    }) => ExerciseProgress.fromJson({
      'exercise_id': 'e1',
      'name': 'Monster walk',
      'measure': 'band',
      'weight_unit': null,
      'band_assists': assists,
      'points': [
        for (final (i, (rank, band, reps)) in points.indexed)
          {
            'session_id': 's$i',
            'started_at': DateTime.utc(2026, 11, 1 + i).toIso8601String(),
            'value': rank,
            'band_id': band,
            'reps': reps,
          },
      ],
    });

    test('a heavier band is up; on the same band, more reps are', () {
      expect(progress([(2, 'green', 15), (4, 'black', 8)]).trend, Trend.up);
      expect(progress([(2, 'green', 12), (2, 'green', 15)]).trend, Trend.up);
      expect(progress([(4, 'black', 8), (2, 'green', 15)]).trend, Trend.down);
      final p = progress([(2, 'green', 15), (4, 'black', 8), (4, 'black', 6)]);
      expect(p.show(p.bestPoint, bands), 'Black · 8 reps');
    });

    test('an assisting band: lighter is better', () {
      final p = progress([(4, 'black', 5), (2, 'green', 3)], assists: true);
      expect(p.trend, Trend.up);
      expect(p.show(p.bestPoint, bands), 'Green · 3 reps');
      expect(p.unitLabel, 'band, lighter is better');
    });
  });

  testWidgets('the band card steps lighter and heavier', (tester) async {
    String? picked = 'green';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => BandCard(
              bands: bands,
              kindId: 'mini',
              bandId: picked,
              hint: 'Target Green',
              onChanged: (id) => setState(() => picked = id),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Green'), findsOneWidget);
    await tester.tap(find.byTooltip('Heavier'));
    await tester.pump();
    expect(picked, 'black');
    await tester.tap(find.byTooltip('Heavier'));
    await tester.tap(find.byTooltip('Heavier'));
    await tester.pump();
    expect(picked, 'red');
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.chevron_right),
          )
          .onPressed,
      isNull,
    );
    // Tap the band to jump to any.
    await tester.tap(find.text('Red'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yellow'));
    await tester.pumpAndSettle();
    expect(picked, 'yellow');
  });

  testWidgets('the Bands screen saves every set, lightest first', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final puts = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://api',
      apiKey: 'key',
      httpClient: MockClient((request) async {
        if (request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          puts.add(body);
          return http.Response(jsonEncode(bandsJson()), 200);
        }
        return http.Response(jsonEncode(bandsJson()), 200);
      }),
    );
    tester.view
      ..physicalSize = const Size(400, 1000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/start',
            routes: [
              GoRoute(
                path: '/start',
                builder: (context, _) => TextButton(
                  onPressed: () => context.push('/bands'),
                  child: const Text('Open'),
                ),
              ),
              GoRoute(path: '/bands', builder: (_, _) => const BandsScreen()),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Mini loops'), findsOneWidget);
    expect(find.text('Blue'), findsNothing); // removed
    expect(find.text('Lightest'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Add a band to Therapy bands'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Green'));
    await tester.enterText(find.byType(TextField), 'short');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(find.text('Green (short)'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final [body] = puts;
    final kinds = body['kinds'] as List;
    expect([for (final k in kinds) k['name']], ['Mini loops', 'Therapy bands']);
    expect(
      [for (final b in kinds[0]['bands'] as List) b['colour']],
      ['yellow', 'green', 'black', 'red'],
    );
    expect(
      [for (final b in kinds[1]['bands'] as List) (b['colour'], b['note'])],
      [('red', 'long'), ('green', 'short')],
    );
    expect(find.text('Open'), findsOneWidget); // back where it came from
  });
}
