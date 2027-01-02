import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deadbug/api/api_client.dart';
import 'package:deadbug/errors/error_log.dart';
import 'package:deadbug/loops/loop_map.dart';
import 'package:deadbug/loops/map_tiles.dart';
import 'package:deadbug/sessions/local_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

// A made-up route, near latitude 0, longitude 0.
const points = [
  LatLng(0, 0),
  LatLng(0, 0.01),
  LatLng(0.01, 0.01),
  LatLng(0, 0),
];

const credits = {
  '© Stadia Maps': 'https://stadiamaps.com/attribution/',
  '© OpenMapTiles': 'https://openmaptiles.org/',
  '© OpenStreetMap': 'https://www.openstreetmap.org/copyright',
};

/// Tiles that never load.
class FailingTiles extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      FailingImage(coordinates);
}

class FailingImage extends ImageProvider<FailingImage> {
  FailingImage(this.at);
  final TileCoordinates at;
  static final asked = <TileCoordinates>[];

  @override
  Future<FailingImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    FailingImage key,
    ImageDecoderCallback decode,
  ) {
    asked.add(at);
    return OneFrameImageStreamCompleter(
      Future<ImageInfo>.error(StateError('No tile at $at')),
    );
  }
}

MapTiles failing() => MapTiles(
  urlTemplate: 'https://tiles.example.com/{z}/{x}/{y}{r}.png',
  credits: stadiaCredits,
  provider: FailingTiles.new,
);

/// A 2 by 2 PNG.
final square = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGMQaHAAIgYIBQAWDgNBIcP/8wAAAABJRU5ErkJggg==',
);

/// Answers with [square] once told to, unless the request is cancelled first.
class SlowClient extends http.BaseClient {
  SlowClient(this.ready);
  final Future<void> ready;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final cancel = request is http.Abortable ? request.abortTrigger : null;
    final cancelled = await Future.any([
      ready.then((_) => false),
      if (cancel != null) cancel.then((_) => true),
    ]);
    if (cancelled) throw http.RequestAbortedException(request.url);
    return http.StreamedResponse(Stream.value(square), 200);
  }
}

class Launcher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<void> show(
    WidgetTester tester, {
    MapTiles? tiles,
    bool interactive = true,
    List<LatLng> route = points,
    VoidCallback? onTap,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [mapTilesProvider.overrideWith((ref, brightness) => tiles)],
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 240,
              child: InkWell(
                onTap: onTap,
                child: LoopMap(points: route, interactive: interactive),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  List<LatLng> line(WidgetTester tester) => tester
      .widget<PolylineLayer>(find.byType(PolylineLayer))
      .polylines
      .single
      .points;

  MapCamera camera(WidgetTester tester) =>
      MapCamera.of(tester.element(find.byType(PolylineLayer)));

  group('LoopMap', () {
    testWidgets('without tiles, only the line', (tester) async {
      await show(tester);
      await tester.pumpAndSettle();
      expect(line(tester), points);
      expect(find.byType(TileLayer), findsNothing);
      expect(find.byType(PlaceholderGridLayer), findsNothing); // plain
      for (final name in credits.keys) {
        expect(find.text(name), findsNothing);
      }
      // All of it is in view.
      final bounds = camera(tester).visibleBounds;
      expect(points.every(bounds.contains), isTrue);
    });

    testWidgets('credits the map, with links', (tester) async {
      final launcher = UrlLauncherPlatform.instance = Launcher();
      for (final interactive in [true, false]) {
        launcher.opened.clear();
        await show(tester, tiles: failing(), interactive: interactive);
        await tester.pumpAndSettle();
        for (final name in credits.keys) {
          await tester.tap(find.text(name));
          await tester.pump();
        }
        expect(launcher.opened, credits.values);
      }
    });

    testWidgets('tiles that fail leave the line, and nothing in the log', (
      tester,
    ) async {
      final log = ErrorLog();
      final before = FlutterError.onError;
      final beforeAsync = PlatformDispatcher.instance.onError;
      FlutterError.onError =
          null; // a test's own would end it at the first error
      installErrorLog(log);
      FailingImage.asked.clear();
      await show(tester, tiles: failing());
      await tester.pumpAndSettle();
      FlutterError.onError = before;
      PlatformDispatcher.instance.onError = beforeAsync;
      expect(FailingImage.asked, isNotEmpty);
      expect(line(tester), points);
      expect(tester.takeException(), isNull);
      expect(await log.entries(), isEmpty);
    });

    testWidgets('asks only for tiles around the route', (tester) async {
      FailingImage.asked.clear();
      await show(tester, tiles: failing());
      await tester.pumpAndSettle();
      final zoom = camera(tester).zoom;
      expect(FailingImage.asked, isNotEmpty);
      for (final tile in FailingImage.asked) {
        expect(tile.z, closeTo(zoom, 1));
        // Latitude 0, longitude 0 is the middle of the world.
        final middle = 1 << (tile.z - 1);
        expect((tile.x - middle).abs(), lessThan(8));
        expect((tile.y - middle).abs(), lessThan(8));
      }
    });

    testWidgets('can be moved', (tester) async {
      await show(tester);
      await tester.pumpAndSettle();
      final before = camera(tester).center;
      await tester.drag(find.byType(LoopMap), const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(camera(tester).center, isNot(before));
    });

    testWidgets('a still one stays put, and taps reach the card', (
      tester,
    ) async {
      var taps = 0;
      await show(
        tester,
        tiles: failing(),
        interactive: false,
        onTap: () => taps++,
      );
      await tester.pumpAndSettle();
      final before = camera(tester).center;
      await tester.dragFrom(
        tester.getCenter(find.byType(LoopMap)),
        const Offset(80, 0),
      );
      await tester.pumpAndSettle();
      expect(camera(tester).center, before);
      await tester.tapAt(tester.getCenter(find.byType(LoopMap)));
      expect(taps, 1);
    });

    testWidgets('another route moves the view to it', (tester) async {
      const other = [LatLng(1, 1), LatLng(1, 1.02), LatLng(1.02, 1.02)];
      await show(tester);
      await tester.pumpAndSettle();
      await show(tester, route: other);
      await tester.pumpAndSettle();
      expect(line(tester), other);
      expect(other.every(camera(tester).visibleBounds.contains), isTrue);
    });
  });

  group('mapTilesProvider', () {
    late Directory cache;
    setUp(() async {
      cache = await Directory.systemTemp.createTemp('map_tiles_test');
      // The app's own place for it needs a phone.
      BuiltInMapCachingProvider.getOrCreateInstance(cacheDirectory: cache.path);
    });
    tearDown(() async {
      await BuiltInMapCachingProvider.getOrCreateInstance(
        cacheDirectory: cache.path,
      ).destroy();
      await cache.delete(recursive: true);
    });

    Future<MapTiles?> tiles(
      Brightness brightness, {
      String? key,
      bool web = false,
    }) async {
      final container = ProviderContainer(
        overrides: [
          mapOnWebProvider.overrideWithValue(web),
          mapKeyProvider.overrideWith((ref) => Stream.value(key)),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(mapTilesProvider(brightness), (_, _) {});
      await pumpEventQueue();
      return sub.read();
    }

    test('light and dark streets', () async {
      const at = 'https://tiles.stadiamaps.com/tiles';
      expect(
        (await tiles(Brightness.light, key: 'made-up'))!.urlTemplate,
        '$at/osm_bright/{z}/{x}/{y}{r}.png',
      );
      expect(
        (await tiles(Brightness.dark, key: 'made-up'))!.urlTemplate,
        '$at/alidade_smooth_dark/{z}/{x}/{y}{r}.png',
      );
    });

    test('the phone sends its key as a header, never in the address', () async {
      final found = (await tiles(Brightness.light, key: 'made-up'))!;
      final provider = found.provider() as NetworkTileProvider;
      addTearDown(provider.dispose);
      expect(provider.headers['Authorization'], 'Stadia-Auth made-up');
      expect(
        provider.getTileUrl(
          const TileCoordinates(1, 2, 3),
          TileLayer(urlTemplate: found.urlTemplate, tileProvider: provider),
        ),
        isNot(contains('made-up')),
      );
      // A failed tile's error would hold its address.
      expect(provider.silenceExceptions, isTrue);
    });

    test('no key on the phone: no streets', () async {
      expect(await tiles(Brightness.light), isNull);
    });

    test('on the web, one set of tiles from the start', () async {
      final container = ProviderContainer(
        overrides: [mapOnWebProvider.overrideWithValue(true)],
      );
      addTearDown(container.dispose);
      var changes = 0;
      final sub = container.listen(
        mapTilesProvider(Brightness.light),
        (_, _) => changes++,
      );
      expect(sub.read(), isNotNull);
      await pumpEventQueue();
      expect(changes, 0);
    });

    test('the same key again keeps the same tiles', () async {
      final key = StreamController<String?>();
      addTearDown(key.close);
      final container = ProviderContainer(
        overrides: [
          mapOnWebProvider.overrideWithValue(false),
          mapKeyProvider.overrideWith((ref) => key.stream),
        ],
      );
      addTearDown(container.dispose);
      final seen = <MapTiles?>[];
      container.listen(
        mapTilesProvider(Brightness.light),
        (_, tiles) => seen.add(tiles),
      );
      key.add('made-up'); // the saved one
      await pumpEventQueue();
      key.add('made-up'); // the API's
      await pumpEventQueue();
      expect(seen, hasLength(1));
      key.add('newer');
      await pumpEventQueue();
      expect(seen, hasLength(2));
    });

    testWidgets("a map that goes away doesn't blank another's tiles", (
      tester,
    ) async {
      await tester.runAsync(() async {
        final answer = Completer<void>();
        final container = ProviderContainer(
          overrides: [
            mapOnWebProvider.overrideWithValue(true),
            mapClientProvider.overrideWithValue(SlowClient(answer.future)),
          ],
        );
        addTearDown(container.dispose);
        final tiles = container.read(mapTilesProvider(Brightness.light))!;
        final going = tiles.provider(), staying = tiles.provider();
        final gone = Completer<void>();
        ImageStream ask(TileProvider provider, Future<void> cancelled) =>
            provider
                .getImageWithCancelLoadingSupport(
                  const TileCoordinates(1, 2, 3),
                  TileLayer(
                    urlTemplate: tiles.urlTemplate,
                    tileProvider: provider,
                  ),
                  cancelled,
                )
                .resolve(ImageConfiguration.empty);
        ask(going, gone.future);
        final width = Completer<int>();
        ask(staying, Completer<void>().future).addListener(
          ImageStreamListener((image, _) => width.complete(image.image.width)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        gone.complete();
        going.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        answer.complete();
        expect(await width.future, 2); // not the 1-pixel blank one
        staying.dispose();
      });
    });

    test('the web needs no key', () async {
      final found = (await tiles(Brightness.light, web: true))!;
      final provider = found.provider() as NetworkTileProvider;
      addTearDown(provider.dispose);
      expect(provider.headers, isNot(contains('Authorization')));
    });
  });

  group('mapKeyProvider', () {
    /// What the API answers: a key or null, or a status to fail with.
    Object? answer;
    late int asked;
    setUp(() => asked = 0);

    Future<AsyncValue<String?>> open({bool web = false}) async {
      final container = ProviderContainer(
        overrides: [
          mapOnWebProvider.overrideWithValue(web),
          apiClientProvider.overrideWithValue(
            ApiClient(
              httpClient: MockClient((request) async {
                expect(request.url.path, '/map-key');
                asked++;
                if (answer case final int status) {
                  return http.Response('{"detail": "No"}', status);
                }
                return http.Response(jsonEncode({'key': answer}), 200);
              }),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(mapTilesProvider(Brightness.light), (_, _) {});
      final sub = container.listen(mapKeyProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return sub.read();
    }

    test('asked for once, and saved', () async {
      answer = 'made-up';
      expect((await open()).value, 'made-up');
      expect(asked, 1);
      expect(await LocalStore().mapKey(), 'made-up');
    });

    test("the saved one is used when the API can't be reached", () async {
      await LocalStore().saveMapKey('made-up');
      answer = 503;
      expect((await open()).value, 'made-up');
    });

    test('a changed key replaces it, and so does none', () async {
      await LocalStore().saveMapKey('made-up');
      answer = 'newer';
      expect((await open()).value, 'newer');
      expect(await LocalStore().mapKey(), 'newer');
      answer = null;
      expect((await open()).value, isNull);
      expect(await LocalStore().mapKey(), isNull);
      expect(await SharedPreferencesAsync().containsKey('map_key'), isFalse);
    });

    test('never asked for on the web', () async {
      answer = 'made-up';
      expect((await open(web: true)).value, isNull);
      expect(asked, 0);
    });

    test("the API can't give one: no key, asked once", () async {
      answer = 503;
      expect((await open()).value, isNull);
      expect(asked, 1);
    });
  });

  testWidgets("without a key from the API, the line shows and no error", (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mapOnWebProvider.overrideWithValue(false),
          apiClientProvider.overrideWithValue(
            ApiClient(
              httpClient: MockClient((_) async => http.Response('{}', 500)),
            ),
          ),
        ],
        child: const MaterialApp(
          home: SizedBox(
            width: 300,
            height: 200,
            child: LoopMap(points: points),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(line(tester), points);
    expect(find.byType(TileLayer), findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.byType(Text), findsNothing);
  });
}
