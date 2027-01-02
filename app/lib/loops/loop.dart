import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../api/api_client.dart';
import '../providers.dart';
import '../sessions/session_repository.dart' show localStoreProvider;
import 'gpx.dart';

/// A route you run again and again. Its points never change once saved.
class Loop {
  const Loop({
    required this.id,
    required this.name,
    required this.distanceM,
    required this.points,
  });

  factory Loop.fromJson(Map<String, dynamic> json) => Loop(
    id: json['id'] as String,
    name: json['name'] as String,
    distanceM: (json['distance_m'] as num).toDouble(),
    points: [
      for (final point in json['points'] as List)
        LatLng((point[0] as num).toDouble(), (point[1] as num).toDouble()),
    ],
  );

  final String id;
  final String name;
  final double distanceM;
  final List<LatLng> points;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'distance_m': distanceM,
    'points': [
      for (final p in points) [p.latitude, p.longitude],
    ],
  };
}

/// Your loops from the API, saved on the device for next time.
final fetchedLoopsProvider = FutureProvider<List<dynamic>>((ref) async {
  final json = await ref.watch(apiClientProvider).get('/loops') as List;
  await ref.watch(localStoreProvider).saveLoops(json);
  return json;
}, retry: (_, _) => null);

/// Your loops, A to Z: the copy saved on the device first, then the API's.
final loopsProvider = StreamProvider<List<Loop>>((ref) {
  List<Loop> parse(List<dynamic> json) => [
    for (final l in json) Loop.fromJson(l as Map<String, dynamic>),
  ];
  return savedThenFetched(
    ref
        .watch(localStoreProvider)
        .loops()
        .then((j) => j == null ? null : parse(j)),
    () async => parse(await ref.watch(fetchedLoopsProvider.future)),
  );
});

/// Asks for a file: its contents, or null when cancelled. Any file can be chosen: Android
/// doesn't know what a .gpx is, so asking for only those would grey them out.
final pickGpxProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => () async {
    final file = await openFile();
    if (file == null) return null;
    // Someone could pick a whole film. (On Android the chooser has read it by now.)
    if (await file.length() > gpxMaxBytes) throw gpxTooBig;
    return file.readAsBytes();
  },
);

/// Changes to your loops. Each throws an [ApiException] if it couldn't be saved.
final loopChangesProvider = Provider<LoopChanges>(LoopChanges.new);

class LoopChanges {
  LoopChanges(this._ref);

  final Ref _ref;

  ApiClient get _api => _ref.read(apiClientProvider);

  /// Safe to repeat with the same loop after a failure, changed or not.
  Future<void> add(Loop loop) async {
    var saved =
        await _api.post('/loops', loop.toJson()) as Map<String, dynamic>;
    // An earlier try got there though its answer didn't, and the name or distance has been
    // changed since: the API answers with the loop as it was.
    final changes = {
      if (saved['name'] != loop.name) 'name': loop.name,
      if (saved['distance_m'] != loop.distanceM) 'distance_m': loop.distanceM,
    };
    if (changes.isNotEmpty) {
      saved = await _api.patch(
        '/loops/${loop.id}',
        changes,
      ) as Map<String, dynamic>;
    }
    await _changed(loop.id, saved);
  }

  Future<void> rename(String id, String name) => _patch(id, {'name': name});

  Future<void> correctDistance(String id, double distanceM) =>
      _patch(id, {'distance_m': distanceM});

  Future<void> _patch(String id, Map<String, dynamic> changes) async {
    final saved = await _api.patch('/loops/$id', changes);
    await _changed(id, saved as Map<String, dynamic>);
  }

  Future<void> remove(String id) async {
    try {
      await _api.delete('/loops/$id');
    } on ApiException catch (e) {
      // Already gone: an earlier try got there though its answer didn't, or another device
      // removed it.
      if (e.statusCode != 404) rethrow;
    }
    await _changed(id, null);
  }

  /// Puts [loop], or its absence, in the saved copy first, since that's what shows until
  /// the API has answered again.
  Future<void> _changed(String id, Map<String, dynamic>? loop) async {
    final store = _ref.read(localStoreProvider);
    if (await store.loops() case final List<dynamic> saved) {
      String key(dynamic l) => (l['name'] as String).toLowerCase();
      await store.saveLoops(
        [
          for (final l in saved)
            if (l['id'] != id) l,
          ?loop,
        ]..sort((a, b) => key(a).compareTo(key(b))),
      );
    }
    _ref.invalidate(fetchedLoopsProvider);
  }
}

/// What to say when a change wasn't saved.
String loopProblem(ApiException e, {String what = 'saved'}) =>
    e.statusCode == 0 ? 'No signal: not $what.' : e.message;
