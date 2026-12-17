import 'package:deadbug/editor/draft.dart';
import 'package:flutter_test/flutter_test.dart';

/// A GET /workouts/{id} response, trimmed to what the editor reads.
Map<String, dynamic> apiWorkout() => {
  'id': 'w2',
  'name': 'PT routine',
  'notes': null,
  'blocks': [
    {
      'rounds_override': 1,
      'rest_after_block_s_override': 90,
      'block': {
        'id': 'b1',
        'name': 'Core',
        'flow': 'circuit',
        'rounds': 3,
        'lead_in_s_override': 10,
        'switch_sides_s_override': null,
        'rest_after_exercise_s_override': null,
        'rest_between_rounds_s_override': 45,
        'used_in': [
          {'id': 'w2', 'name': 'PT routine'},
          {'id': 'w9', 'name': 'Travel routine'},
        ],
        'exercises': [
          {
            'exercise_id': 'e1',
            'exercise_name': 'Dead bug',
            'tracks_reps': true,
            'tracks_duration': false,
            'tracks_weight': false,
            'tracks_distance': false,
            'tracks_band': false,
            'band_kind_id': null,
            'target_reps': 10,
            'target_reps_max': 12,
            'target_duration_s': null,
            'target_weight': 15,
            'target_weight_unit': 'lb',
            'target_band_id': null,
            'sides': 'alternating',
            'lead_in_s_override': null,
            'switch_sides_s_override': 3,
            'rest_after_exercise_s_override': null,
            'notes': 'Slow',
          },
        ],
      },
    },
  ],
};

void main() {
  test('an unedited workout saves back exactly what was loaded', () {
    final body = WorkoutDraft.fromJson(apiWorkout()).toJson();
    expect(body, {
      'name': 'PT routine',
      'notes': null,
      'folder_id': null,
      'blocks': [
        {
          'rounds_override': 1,
          'rest_after_block_s_override': 90,
          'block': {
            'id': 'b1',
            'fork': false,
            'name': 'Core',
            'flow': 'circuit',
            'rounds': 3,
            // Timer settings aren't shown yet but must survive a save.
            'lead_in_s_override': 10,
            'switch_sides_s_override': null,
            'rest_after_exercise_s_override': null,
            'rest_between_rounds_s_override': 45,
            'exercises': [
              {
                'exercise_id': 'e1',
                'tracks_reps': true,
                'tracks_duration': false,
                'tracks_weight': false,
                'tracks_distance': false,
                'tracks_band': false,
                'target_reps': 10,
                'target_reps_max': 12,
                'target_duration_s': null,
                'target_weight': 15.0,
                'target_weight_unit': 'lb',
                'target_band_id': null,
                'sides': 'alternating',
                'notes': 'Slow',
                'lead_in_s_override': null,
                'switch_sides_s_override': 3,
                'rest_after_exercise_s_override': null,
              },
            ],
          },
        },
      ],
    });
  });

  test('a shared block lists only the other workouts', () {
    final block = WorkoutDraft.fromJson(apiWorkout()).placements.single.block;
    expect(block.otherWorkouts, ['Travel routine']);
    expect(block.isShared, isTrue);
    block.fork = true;
    expect(block.isShared, isFalse);
    expect(block.toJson()['fork'], isTrue);
  });

  test('blank names and notes are trimmed or dropped', () {
    final draft = WorkoutDraft(name: '  PT  ', notes: '   ');
    expect(draft.toJson(), {
      'name': 'PT',
      'notes': null,
      'folder_id': null,
      'blocks': <dynamic>[],
    });
  });

  test('weights show as entered', () {
    expect(formatWeight(45, 'lb'), '45 lb');
    expect(formatWeight(137.5, 'lb'), '137.5 lb');
    expect(formatWeight(20.25, 'kg'), '20.25 kg');
  });

  test('a workout always says its folder; a block only once moved', () {
    final json = {
      ...apiWorkout(),
      'folder': {'id': 'f1', 'name': 'PT'},
    };
    final draft = WorkoutDraft.fromJson(json);
    expect(draft.folder?.name, 'PT');
    expect(draft.toJson()['folder_id'], 'f1');

    final block = draft.placements.first.block;
    expect(block.toJson().containsKey('folder_id'), isFalse);
    block.moveTo(null);
    expect(block.toJson()['folder_id'], isNull);
    expect(block.toJson().containsKey('folder_id'), isTrue);
  });
}
