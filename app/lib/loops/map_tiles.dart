import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:http/http.dart' show Client;
import 'package:http/retry.dart';

import '../api/api_client.dart';
import '../providers.dart';
import '../sessions/session_repository.dart';

/// Where street maps come from. Everything about the map company is in this file, so
/// another one can take its place.
class MapTiles {
  const MapTiles({
    required this.urlTemplate,
    required this.credits,
    required this.provider,
  });

  final String urlTemplate;

  /// Who to credit on every map, each with its link.
  final List<(String, Uri)> credits;

  /// A new one for each map: the map closes its own.
  final TileProvider Function() provider;
}

/// What Stadia Maps' terms ask every map to show.
final stadiaCredits = [
  ('© Stadia Maps', Uri.parse('https://stadiamaps.com/attribution/')),
  ('© OpenMapTiles', Uri.parse('https://openmaptiles.org/')),
  ('© OpenStreetMap', Uri.parse('https://www.openstreetmap.org/copyright')),
];

/// On the web the site's address is what's allowed; the phone sends a key instead.
final mapOnWebProvider = Provider<bool>((ref) => kIsWeb);

/// One for every map, never closed: closing one blanks tiles still on their way, which maps
/// showing the same place share.
final mapClientProvider = Provider<Client>((ref) => RetryClient(Client()));

/// The phone's key, from the API: the saved one straight away, then the API's. It's asked
/// for again when a map opens and no other is showing, so a failed try doesn't need its own retry.
final mapKeyProvider = StreamProvider.autoDispose<String?>((ref) {
  if (ref.watch(mapOnWebProvider)) return Stream.value(null);
  final api = ref.watch(apiClientProvider);
  final store = ref.watch(localStoreProvider);
  return savedThenFetched(store.mapKey(), () async {
    final json = await api.get('/map-key') as Map<String, dynamic>;
    final key = json['key'] as String?;
    await store.saveMapKey(key);
    return key;
  });
}, retry: (_, _) => null);

/// The street map for a light or dark screen, or null for none.
final mapTilesProvider = Provider.autoDispose.family<MapTiles?, Brightness>((
  ref,
  brightness,
) {
  final web = ref.watch(mapOnWebProvider);
  // Only when the key itself changes: new tiles start every map's over.
  final key = ref.watch(mapKeyProvider.select((key) => key.value));
  final client = ref.watch(mapClientProvider);
  if (!web && key == null) return null;
  final style = switch (brightness) {
    Brightness.light => 'osm_bright',
    Brightness.dark => 'alidade_smooth_dark',
  };
  return MapTiles(
    urlTemplate: 'https://tiles.stadiamaps.com/tiles/$style/{z}/{x}/{y}{r}.png',
    credits: stadiaCredits,
    provider: () => NetworkTileProvider(
      headers: {
        if (!web) ...{
          'User-Agent': 'flutter_map',
          'Authorization': 'Stadia-Auth $key',
        },
      },
      httpClient: client,
      // Cancelling one map's tiles would blank another's: see mapClientProvider.
      abortObsoleteRequests: false,
      // An error would carry the tile's address, which shows where the loop is, into the
      // error log. A tile that fails is left blank instead.
      silenceExceptions: true,
      attemptDecodeOfHttpErrorResponses: false,
      // Only on the phone, for as long as each tile's headers allow. Browsers keep their own.
      cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
        maxCacheSize: 100000000,
      ),
    ),
  );
});
