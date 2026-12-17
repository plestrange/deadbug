/// Resistance bands: your sets of bands, each lightest first.
///
/// A colour only ranks a band within its set (a red mini loop isn't a red
/// power band), so an exercise names one set and each logged set names one
/// band from it. Removed bands are kept, so old workouts still show them.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../sessions/session_repository.dart' show localStoreProvider;

/// The colours a band can be, in the order they're offered, with how each is
/// drawn.
const bandColours = <String, Color>{
  'yellow': Color(0xFFF5C518),
  'green': Color(0xFF2E9E44),
  'blue': Color(0xFF1E6FD9),
  'black': Color(0xFF1B1B1B),
  'red': Color(0xFFD7263D),
  'purple': Color(0xFF7B3FBF),
  'tan': Color(0xFFD2B48C),
  'orange': Color(0xFFF07D1A),
  'pink': Color(0xFFE86AA6),
  'grey': Color(0xFF8A8F98),
  'silver': Color(0xFFC0C4CA),
  'gold': Color(0xFFC9A227),
};

String capitalised(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// One of a set: "Mini loops" → "Mini loop".
String kindSingular(String name) {
  final n = name.trim();
  return n.length > 1 && n.endsWith('s') && !n.endsWith('ss')
      ? n.substring(0, n.length - 1)
      : n;
}

class Band {
  Band({
    required this.id,
    required this.colour,
    this.note,
    this.removed = false,
  });

  factory Band.fromJson(Map<String, dynamic> json) => Band(
    id: json['id'] as String,
    colour: json['colour'] as String,
    note: json['note'] as String?,
    removed: (json['removed'] ?? false) as bool,
  );

  final String id;
  final String colour;

  /// e.g. "long", for two bands of one colour.
  final String? note;
  final bool removed;

  /// e.g. "Red (long)"
  String get label =>
      note == null ? capitalised(colour) : '${capitalised(colour)} ($note)';

  Color get color => bandColours[colour] ?? Colors.grey;

  Map<String, dynamic> toJson() => {
    'id': id,
    'colour': colour,
    'note': note,
    'removed': removed,
  };
}

class BandKind {
  BandKind({
    required this.id,
    required this.name,
    required this.bands,
    this.removed = false,
  });

  factory BandKind.fromJson(Map<String, dynamic> json) => BandKind(
    id: json['id'] as String,
    name: json['name'] as String,
    removed: (json['removed'] ?? false) as bool,
    bands: [
      for (final b in json['bands'] as List)
        Band.fromJson(b as Map<String, dynamic>),
    ],
  );

  final String id;
  final String name;
  final bool removed;

  /// Lightest first, removed ones included.
  final List<Band> bands;

  /// The ones to choose from, lightest first.
  List<Band> get live => [
    for (final b in bands)
      if (!b.removed) b,
  ];

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'removed': removed,
    'bands': [for (final b in bands) b.toJson()],
  };
}

class Bands {
  Bands(this.kinds)
    : _byId = {
        for (final k in kinds)
          for (final b in k.bands) b.id: (k, b),
      };

  factory Bands.fromJson(Map<String, dynamic> json) => Bands([
    for (final k in json['kinds'] as List)
      BandKind.fromJson(k as Map<String, dynamic>),
  ]);

  static final empty = Bands([]);

  /// In order, removed ones included.
  final List<BandKind> kinds;
  final Map<String, (BandKind, Band)> _byId;

  /// The sets to choose from.
  List<BandKind> get live => [
    for (final k in kinds)
      if (!k.removed) k,
  ];

  Band? band(String? id) => id == null ? null : _byId[id]?.$2;

  /// The set [bandId] is from.
  BandKind? kindOf(String? bandId) => bandId == null ? null : _byId[bandId]?.$1;

  BandKind? kind(String? id) => kinds.where((k) => k.id == id).firstOrNull;

  /// "Green", or "Band" for one this phone doesn't know yet. Only where the
  /// set is already shown; elsewhere use [fullLabel].
  String label(String? id) => band(id)?.label ?? 'Band';

  /// "Green mini loop", "Red (long) therapy band": the colour with its set,
  /// since a colour alone doesn't say which band to pick up.
  String fullLabel(String? id) {
    final entry = id == null ? null : _byId[id];
    if (entry == null) return 'Band';
    final (kind, band) = entry;
    return '${band.label} ${kindSingular(kind.name).toLowerCase()}'.trim();
  }

  /// The band one step lighter ([by] −1) or heavier (+1) within its set, or
  /// null at the end. A removed band steps to its nearest live neighbour.
  Band? step(String kindId, String? from, int by) {
    final kind = this.kind(kindId);
    if (kind == null) return null;
    final live = kind.live;
    if (live.isEmpty) return null;
    if (from == null) return by > 0 ? live.first : null;
    final all = kind.bands;
    var i = all.indexWhere((b) => b.id == from);
    if (i < 0) return null;
    for (i += by; i >= 0 && i < all.length; i += by) {
      if (!all[i].removed) return all[i];
    }
    return null;
  }

  /// The lightest band of a set: where an exercise starts the first time.
  Band? lightest(String? kindId) => kind(kindId)?.live.firstOrNull;

  Map<String, dynamic> toJson() => {
    'kinds': [for (final k in kinds) k.toJson()],
  };
}

class BandsNotifier extends AsyncNotifier<Bands> {
  ApiClient get _api => ref.read(apiClientProvider);

  Future<Bands> _fetch() async {
    final json = await _api.get('/bands') as Map<String, dynamic>;
    unawaited(ref.read(localStoreProvider).saveBands(json));
    return Bands.fromJson(json);
  }

  /// The phone's copy first, then the API's. Without signal the phone's copy
  /// stays.
  @override
  Future<Bands> build() async {
    final saved = await ref.read(localStoreProvider).bands();
    if (saved == null) return _fetch();
    unawaited(
      _fetch().then(
        (b) => state = AsyncData(b),
        onError: (Object e) {
          // Keep showing the phone's copy.
        },
      ),
    );
    return Bands.fromJson(saved);
  }

  /// Replace your sets with these (live ones only, in order). Returns why it
  /// couldn't be saved, or null.
  Future<String?> save(List<BandKind> kinds) async {
    try {
      final json = await _api.put('/bands', {
        'kinds': [
          for (final k in kinds)
            {
              'id': k.id,
              'name': k.name.trim(),
              'bands': [
                for (final b in k.live)
                  {'id': b.id, 'colour': b.colour, 'note': b.note},
              ],
            },
        ],
      }) as Map<String, dynamic>;
      unawaited(ref.read(localStoreProvider).saveBands(json));
      state = AsyncData(Bands.fromJson(json));
      return null;
    } on ApiException catch (e) {
      return e.statusCode == 0 ? 'No signal: not saved.' : e.message;
    }
  }
}

final bandsProvider = AsyncNotifierProvider<BandsNotifier, Bands>(
  BandsNotifier.new,
);

/// The bands as far as they've loaded: empty until then.
final knownBandsProvider = Provider<Bands>(
  (ref) => ref.watch(bandsProvider).value ?? Bands.empty,
);
