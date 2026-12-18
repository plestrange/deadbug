/// Loading a barbell and stepping up dumbbells: your gym's bars and plates,
/// and which plates make a weight.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/exercise.dart';
import '../providers.dart';
import '../sessions/session_repository.dart';
import '../storage_keys.dart';

/// Everything in lb. Saved on your account.
class WeightSettings {
  const WeightSettings({
    this.bars = const [45, 35],
    this.plates = const [45, 25, 15, 10, 5, 2.5, 1, 0.5],
    this.dumbbellSwitch = 25,
  });

  factory WeightSettings.fromJson(Map<String, dynamic> json) {
    List<double> numbers(String key) => [
      for (final n in json[key] as List) (n as num).toDouble(),
    ];
    return WeightSettings(
      bars: numbers('bars'),
      plates: numbers('plates')..sort((a, b) => b.compareTo(a)),
      dumbbellSwitch: (json['dumbbell_switch'] as num).toDouble(),
    );
  }

  /// The usual one first.
  final List<double> bars;

  /// Heaviest first.
  final List<double> plates;

  /// Dumbbells go up by 2.5 lb to here, then by 5.
  final double dumbbellSwitch;

  WeightSettings copyWith({
    List<double>? bars,
    List<double>? plates,
    double? dumbbellSwitch,
  }) => WeightSettings(
    bars: bars ?? this.bars,
    plates: plates ?? this.plates,
    dumbbellSwitch: dumbbellSwitch ?? this.dumbbellSwitch,
  );

  Map<String, dynamic> toJson() => {
    'bars': bars,
    'plates': plates,
    'dumbbell_switch': dumbbellSwitch,
  };

  /// How far + and − move a dumbbell of [weight] lb.
  ({double up, double down}) dumbbellSteps(double weight) => (
    up: weight < dumbbellSwitch ? 2.5 : 5,
    down: weight <= dumbbellSwitch ? 2.5 : 5,
  );
}

/// The plates for one side of a bar.
class PlateLoad {
  const PlateLoad({required this.bar, required this.side, required this.total});

  final double bar;

  /// From the inside out: heaviest first, unless it's built on plates already
  /// there.
  final List<double> side;

  /// What the bar weighs loaded like this: what was asked for, or the
  /// nearest lighter weight these plates can make.
  final double total;

  /// e.g. "45 + 2 × 10"
  String get sideLabel => platesLabel(side);
}

/// Plates in the order they go on: e.g. "45 + 2 × 10"
String platesLabel(List<double> plates) {
  final runs = <(double, int)>[];
  for (final p in plates) {
    if (runs.isNotEmpty && runs.last.$1 == p) {
      runs.last = (p, runs.last.$2 + 1);
    } else {
      runs.add((p, 1));
    }
  }
  return [
    for (final (plate, n) in runs)
      n == 1 ? plainNumber(plate) : '$n × ${plainNumber(plate)}',
  ].join(' + ');
}

/// Going from the plates [from] a side to [to]: e.g. "Take off 10, add 25
/// each side". Null with nothing to change.
String? plateChange(List<double> from, List<double> to) {
  var kept = 0;
  while (kept < from.length && kept < to.length && from[kept] == to[kept]) {
    kept++;
  }
  final off = from.sublist(kept).reversed.toList();
  final on = to.sublist(kept);
  if (off.isEmpty && on.isEmpty) return null;
  final change = [
    if (off.isNotEmpty) 'take off ${platesLabel(off)}',
    if (on.isNotEmpty) 'add ${platesLabel(on)}',
  ].join(', ');
  return '${change[0].toUpperCase()}${change.substring(1)} each side';
}

/// The plates for [weight] with the fewest put on or taken off, starting from
/// [loaded] a side. Plates come off from the outside in.
PlateLoad? reloadFor(
  double weight,
  double bar,
  List<double> plates,
  List<double> loaded,
) {
  final fresh = loadFor(weight, bar, plates);
  if (fresh == null) return null;
  PlateLoad? best;
  var bestMoves = 0;
  for (var keep = loaded.length; keep >= 0; keep--) {
    final kept = loaded.sublist(0, keep);
    final left = fresh.total - bar - 2 * kept.fold(0.0, (a, b) => a + b);
    final rest = loadFor(left, 0, plates); // null if too much is on already
    if (rest == null || (rest.total - left).abs() > 0.001) continue;
    final moves = loaded.length - keep + rest.side.length;
    final side = [...kept, ...rest.side];
    if (best == null ||
        moves < bestMoves ||
        moves == bestMoves && side.length < best.side.length) {
      best = PlateLoad(bar: bar, side: side, total: fresh.total);
      bestMoves = moves;
    }
  }
  return best ?? fresh;
}

/// What's on each side after lifting these [weights] in turn, changing as few
/// plates as possible each time.
List<double> loadedAfter(
  Iterable<double> weights,
  double bar,
  List<double> plates,
) {
  var side = <double>[];
  double? last;
  for (final w in weights) {
    if (w == last) continue;
    last = w;
    side = side.isEmpty
        ? loadFor(w, bar, plates)?.side ?? side
        : reloadFor(w, bar, plates, side)?.side ?? side;
  }
  return side;
}

/// The fewest plates a side that make [weight] on [bar], or come nearest
/// below it; null if it's lighter than the bar.
PlateLoad? loadFor(double weight, double bar, List<double> plates) {
  // In hundredths of a pound, so the sums are exact.
  int units(double lb) => (lb * 100).round();
  if (units(weight) < units(bar)) return null;
  final sizes = {
    for (final p in plates)
      if (units(p) > 0) units(p): p,
  };
  final keys = sizes.keys.toList()..sort((a, b) => b.compareTo(a));
  if (keys.isEmpty) return PlateLoad(bar: bar, side: const [], total: bar);
  // Counting in the plates' common size keeps this small.
  final unit = keys.reduce((a, b) => a.gcd(b));
  final target = (units(weight) - units(bar)) ~/ 2 ~/ unit;
  // fewest[n]: the fewest plates adding up to n, and used[n] the last added.
  final fewest = List<int?>.filled(target + 1, null)..[0] = 0;
  final used = List<int>.filled(target + 1, 0);
  for (var n = 1; n <= target; n++) {
    for (final size in keys) {
      final step = size ~/ unit;
      if (step > n || fewest[n - step] == null) continue;
      final count = fewest[n - step]! + 1;
      if (fewest[n] == null || count < fewest[n]!) {
        fewest[n] = count;
        used[n] = size;
      }
    }
  }
  var n = target;
  while (fewest[n] == null) {
    n--;
  }
  final total = (units(bar) + 2 * n * unit) / 100;
  final side = <double>[];
  while (n > 0) {
    side.add(sizes[used[n]]!);
    n -= used[n] ~/ unit;
  }
  side.sort((a, b) => b.compareTo(a));
  return PlateLoad(bar: bar, side: side, total: total);
}

/// e.g. "45", "2.5"
String plainNumber(double n) => n == n.roundToDouble()
    ? '${n.round()}'
    : n.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');

/// Your account's, as this phone remembers it until the account has loaded.
final weightSettingsProvider = FutureProvider<WeightSettings>((ref) async {
  final me = ref.watch(meProvider).value;
  Map<String, dynamic>? json =
      (me?['weight_settings']) as Map<String, dynamic>?;
  try {
    final prefs = SharedPreferencesAsync();
    if (json != null) {
      await ref
          .read(localStoreProvider)
          .saveSetting(weightSettingsKey, jsonEncode(json));
    } else if (me == null) {
      final saved = await prefs.getString(weightSettingsKey);
      if (saved != null) json = jsonDecode(saved) as Map<String, dynamic>?;
    }
  } catch (_) {
    // Not remembered; right once the account loads.
  }
  return json == null ? const WeightSettings() : WeightSettings.fromJson(json);
});

/// The bar picked for each exercise, on this phone.
final barsProvider = NotifierProvider<ChosenBars, Map<String, double>>(
  ChosenBars.new,
);

class ChosenBars extends Notifier<Map<String, double>> {
  @override
  Map<String, double> build() {
    _load();
    return const {};
  }

  Future<void> _load() async {
    try {
      final saved = await SharedPreferencesAsync().getString(barsByExerciseKey);
      if (saved == null || !ref.mounted) return;
      state = {
        for (final MapEntry(:key, :value)
            in (jsonDecode(saved) as Map<String, dynamic>).entries)
          key: (value as num).toDouble(),
        ...state, // anything picked meanwhile
      };
    } catch (_) {
      // Starts with the usual bar.
    }
  }

  Future<void> choose(String exerciseId, double bar) async {
    state = {...state, exerciseId: bar};
    try {
      await ref
          .read(localStoreProvider)
          .saveSetting(barsByExerciseKey, jsonEncode(state));
    } catch (_) {
      // Still right until the app closes.
    }
  }
}

/// What an exercise with no choice of resistance is done with, e.g.
/// "barbell". From the saved library, so it works offline.
final equipmentProvider = Provider.family<String?, String>((ref, exerciseId) {
  for (final e
      in ref.watch(exercisesProvider('')).value ?? const <Exercise>[]) {
    if (e.id == exerciseId) return e.equipment?.toLowerCase();
  }
  return null;
});
