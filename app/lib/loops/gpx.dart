import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:xml/xml.dart' show XmlException;
import 'package:xml/xml_events.dart';

/// The largest file read. A long run from a watch is a few MB.
const gpxMaxBytes = 10 * 1024 * 1024;

/// From this size a file is read in the background, so the screen doesn't freeze.
const gpxInBackgroundBytes = 1024 * 1024;

/// The most points kept: enough to follow every street of a long run.
const gpxMaxPoints = 2000;

/// The route in a GPX file. Nothing else in the file is kept: times, heart rate and
/// elevation never leave the device.
class GpxRoute {
  const GpxRoute({
    required this.name,
    required this.points,
    required this.distanceM,
  });

  final String? name;

  /// At most [gpxMaxPoints], each to 6 decimals.
  final List<LatLng> points;

  /// Along every point in the file, before any were left out.
  final double distanceM;
}

/// Why a file can't be used, in words to show. Never holds anything from the file.
class GpxException implements Exception {
  const GpxException(this.message);
  final String message;

  @override
  String toString() => message;
}

const gpxTooBig = GpxException('This file is too big. The most is 10 MB.');

/// [readGpx], in the background for a big file.
Future<GpxRoute> loadGpx(Uint8List bytes) async =>
    bytes.length < gpxInBackgroundBytes || bytes.length > gpxMaxBytes
    ? readGpx(bytes)
    : await compute(readGpx, bytes);

/// Reads the first track with a route in it or, with none, the first such `<rte>`.
GpxRoute readGpx(Uint8List bytes) {
  if (bytes.length > gpxMaxBytes) throw gpxTooBig;
  final _Lines lines;
  try {
    lines = _Lines.read(utf8.decode(bytes, allowMalformed: true));
  } on XmlException {
    throw const GpxException("This file isn't a GPX file.");
  }
  for (final line in lines.tracks.followedBy(lines.routes)) {
    final distanceM = _length(line.points);
    if (distanceM > 0) {
      final name = line.name.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
      return GpxRoute(
        name: name.isEmpty ? null : name,
        points: [for (final p in _thinned(line.points)) _rounded(p)],
        distanceM: distanceM,
      );
    }
  }
  throw const GpxException("There's no route in this file.");
}

class _Line {
  final name = StringBuffer();
  final points = <LatLng>[];
}

/// Every track and route in a file, read as a stream: a big file's whole tree would take
/// far more memory than the file.
class _Lines {
  final tracks = <_Line>[];
  final routes = <_Line>[];

  static _Lines read(String text) {
    final lines = _Lines();
    final path = <String>[]; // local names, so any namespace prefix works
    var started = false;
    _Line? line;
    final events = parseEvents(
      text.startsWith('\uFEFF') ? text.substring(1) : text,
      validateNesting: true,
    );
    for (final event in events) {
      switch (event) {
        case XmlStartElementEvent():
          if (path.isEmpty && event.localName != 'gpx') {
            throw const GpxException("This file isn't a GPX file.");
          }
          started = true;
          if (path.length == 1) {
            switch (event.localName) {
              case 'trk':
                lines.tracks.add(line = _Line());
              case 'rte':
                lines.routes.add(line = _Line());
              default:
                line = null;
            }
          }
          if (event.localName case 'trkpt' || 'rtept') {
            if (_point(event) case final point?) line?.points.add(point);
          }
          if (!event.isSelfClosing) path.add(event.localName);
        case XmlEndElementEvent():
          path.removeLast();
        case XmlTextEvent(:final value) || XmlCDATAEvent(:final value):
          // The track's own name, not a point's.
          if (path.length == 3 && path.last == 'name') line?.name.write(value);
        default:
      }
    }
    if (!started) {
      throw const GpxException("This file isn't a GPX file.");
    }
    return lines;
  }

  /// Null when it has no place on the map.
  static LatLng? _point(XmlStartElementEvent event) {
    double? read(String name, double most) {
      for (final attribute in event.attributes) {
        if (attribute.localName == name) {
          final value = double.tryParse(attribute.value.trim());
          // Also false for NaN.
          return value != null && value.abs() <= most ? value : null;
        }
      }
      return null;
    }

    final lat = read('lat', 90), lon = read('lon', 180);
    if (lat == null || lon == null) return null;
    // What some watches write until they know where they are.
    if (lat == 0 && lon == 0) return null;
    return LatLng(lat, lon);
  }
}

double _length(List<LatLng> points) {
  const exact = Distance(roundResult: false);
  // The exact sum never settles for two points on opposite sides of the world.
  const simple = Distance(roundResult: false, calculator: Haversine());
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    try {
      total += exact(points[i - 1], points[i]);
    } on StateError {
      total += simple(points[i - 1], points[i]);
    }
  }
  return total;
}

/// To 6 decimals, about 10 cm: a file can hold far more, which only takes up room.
LatLng _rounded(LatLng p) {
  double round(double x) => double.parse(x.toStringAsFixed(6));
  return LatLng(round(p.latitude), round(p.longitude));
}

/// Evenly spaced points, the first and last among them.
List<LatLng> _thinned(List<LatLng> points) {
  if (points.length <= gpxMaxPoints) return points;
  final step = (points.length - 1) / (gpxMaxPoints - 1);
  return [for (var i = 0; i < gpxMaxPoints; i++) points[(i * step).round()]];
}
