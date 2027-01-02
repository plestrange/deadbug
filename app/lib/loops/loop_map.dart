import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import 'map_tiles.dart';

/// A loop's line on a street map, as big as its parent lets it be. Without the streets, for
/// any reason, the line shows on a plain background.
class LoopMap extends ConsumerStatefulWidget {
  const LoopMap({
    super.key,
    required this.points,
    this.interactive = true,
    this.credits = true,
  });

  final List<LatLng> points;

  /// Whether it zooms and moves. A still one lets taps through to what's around it.
  final bool interactive;

  /// Whether the map company's credits are on it. They must show with every map: only
  /// for one too small for them, with [MapCredits] beside it instead.
  final bool credits;

  @override
  ConsumerState<LoopMap> createState() => _LoopMapState();
}

class _LoopMapState extends ConsumerState<LoopMap> {
  final _controller = MapController();

  /// What [_provider] was made from, to make one only when that changes.
  MapTiles? _tiles;
  TileProvider? _provider;

  /// Too small for its credits, so its line and the space around it are smaller too.
  bool get _small => !widget.credits;

  CameraFit get _fit => CameraFit.coordinates(
    coordinates: widget.points,
    padding: EdgeInsets.all(_small ? 12 : 24),
    maxZoom: 17,
  );

  @override
  void didUpdateWidget(LoopMap old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.points, widget.points)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.fitCamera(_fit);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colour = theme.colorScheme.primary;
    final tiles = ref.watch(mapTilesProvider(theme.brightness));
    if (tiles != _tiles) {
      // The tile layer closes the old one.
      _tiles = tiles;
      _provider = tiles?.provider();
    }
    Widget map(MapCamera start) => FlutterMap(
      mapController: _controller,
      options: MapOptions(
        initialCenter: start.center,
        initialZoom: start.zoom,
        maxZoom: 20,
        backgroundGridOptions: null,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        interactionOptions: InteractionOptions(
          flags: widget.interactive
              ? InteractiveFlag.all & ~InteractiveFlag.rotate
              : InteractiveFlag.none,
        ),
      ),
      children: [
        if (tiles != null)
          TileLayer(
            key: ObjectKey(_provider),
            urlTemplate: tiles.urlTemplate,
            tileProvider: _provider,
            maxNativeZoom: 20,
            retinaMode: RetinaMode.isHighDensity(context),
            // Never logged: an error names the tile, and so the place.
            errorTileCallback: (_, _, _) {},
          ),
        PolylineLayer(
          polylines: [
            Polyline(
              points: widget.points,
              strokeWidth: _small ? 3 : 4,
              color: colour,
            ),
          ],
        ),
        CircleLayer(
          circles: [
            CircleMarker(
              point: widget.points.first,
              radius: _small ? 4 : 6,
              color: Colors.white,
              borderColor: colour,
              borderStrokeWidth: _small ? 2 : 3,
            ),
          ],
        ),
      ],
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          label: 'Map of the route',
          image: true,
          child: IgnorePointer(
            ignoring: !widget.interactive,
            // Worked out here rather than with initialCameraFit: that one first asks for
            // the tiles of a default place, which count towards the monthly limit.
            child: LayoutBuilder(
              builder: (context, constraints) => map(
                _fit.fit(
                  MapCamera(
                    crs: const Epsg3857(),
                    center: widget.points.first,
                    zoom: 1,
                    rotation: 0,
                    nonRotatedSize: constraints.biggest,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (tiles != null && widget.credits)
          Align(
            alignment: Alignment.bottomRight,
            child: Material(
              color: theme.colorScheme.surface.withValues(alpha: 0.85),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(6),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: MapCredits(),
              ),
            ),
          ),
      ],
    );
  }
}

/// Who made the map, each with its link; nothing when there's no street map.
class MapCredits extends ConsumerWidget {
  const MapCredits({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tiles = ref.watch(mapTilesProvider(theme.brightness));
    return Wrap(
      children: [
        for (final (name, link) in tiles?.credits ?? const <(String, Uri)>[])
          InkWell(
            onTap: () => _open(context, link),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
              child: Text(
                name,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  letterSpacing: 0,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _open(BuildContext context, Uri link) async {
    final opened = await launchUrl(link, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Couldn't open the link")));
    }
  }
}
