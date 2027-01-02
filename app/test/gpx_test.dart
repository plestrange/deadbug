import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:deadbug/loops/gpx.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

// Every route here is made up, near latitude 0, longitude 0. Not at it: a watch writes that
// before it knows where it is.
const square = [
  (0.01, 0.01),
  (0.01, 0.02),
  (0.02, 0.02),
  (0.02, 0.01),
  (0.01, 0.01),
];

Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

String points(Iterable<(double, double)> at, {String tag = 'trkpt'}) =>
    [for (final (lat, lon) in at) '<$tag lat="$lat" lon="$lon"/>'].join('\n');

String gpx(String inside) =>
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">$inside</gpx>';

String track(
  Iterable<(double, double)> at, {
  String name = '<name>Park loop</name>',
}) => '<trk>$name<trkseg>${points(at)}</trkseg></trk>';

GpxRoute read(String text) => readGpx(bytes(text));

Matcher says(String message) =>
    throwsA(isA<GpxException>().having((e) => e.message, 'message', message));

const notGpx = "This file isn't a GPX file.";
const noRoute = "There's no route in this file.";

List<LatLng> at(Iterable<(double, double)> points) => [
  for (final (lat, lon) in points) LatLng(lat, lon),
];

void main() {
  test('a track, as MapMyRun writes it', () {
    final route = read(
      gpx(
        '<metadata><desc>A route</desc><link href="http://example.com">'
        '<text>Example</text></link></metadata>'
        '<trk><name><![CDATA[Park & river]]></name><trkseg>'
        '${points(square)}</trkseg></trk>',
      ),
    );
    expect(route.name, 'Park & river');
    expect(route.points, at(square));
    expect(route.distanceM, closeTo(4438, 15));
  });

  test('a track in two segments is joined in order', () {
    final route = read(
      gpx(
        '<trk><trkseg>${points(square.take(2))}</trkseg>'
        '<trkseg>${points(square.skip(2))}</trkseg></trk>',
      ),
    );
    expect(route.points, at(square));
    expect(route.name, isNull);
  });

  test('a route with no track', () {
    final route = read(
      gpx('<rte><name>Park loop</name>${points(square, tag: 'rtept')}</rte>'),
    );
    expect(route.name, 'Park loop');
    expect(route.points, at(square));
  });

  test('a prefix, a byte-order mark, times and heart rate', () {
    final inside = [
      for (final (lat, lon) in square)
        '<g:trkpt lon="$lon" lat="$lat"><g:ele>12.5</g:ele>'
            '<g:time>2027-01-01T10:00:00Z</g:time><g:name>A point</g:name>'
            '<g:extensions><x:hr>150</x:hr></g:extensions></g:trkpt>',
    ].join();
    final route = read(
      '\uFEFF<?xml version="1.0"?><g:gpx xmlns:g="http://www.topografix.com/GPX/1/1" '
      'xmlns:x="http://example.com"><g:metadata><g:name>The file</g:name></g:metadata>'
      '<g:trk><g:name> Park\n loop </g:name><g:trkseg>$inside</g:trkseg></g:trk></g:gpx>',
    );
    expect(route.name, 'Park loop');
    expect(route.points, at(square));
  });

  test('with several tracks, the first with a route in it', () {
    final route = read(
      gpx(
        track(square.take(1), name: '<name>One point</name>') +
            track(square) +
            track(square.take(3), name: '<name>Another</name>'),
      ),
    );
    expect(route.name, 'Park loop');
    expect(route.points, at(square));
  });

  test('a point with a missing or impossible place is left out', () {
    final route = read(
      gpx(
        '<trk><trkseg><trkpt lon="0"/><trkpt lat="91" lon="0"/><trkpt lat="NaN" lon="0"/>'
        '<trkpt lat="x" lon="0"/><trkpt lat="0" lon="181"/>'
        '${points(square)}</trkseg></trk>',
      ),
    );
    expect(route.points, at(square));
  });

  test('0, 0 is a watch still looking for itself: left out', () {
    final route = read(
      gpx(
        track([
          (0, 0),
          (-0.0, 0),
          ...square.take(3),
          (0, 0),
          ...square.skip(3),
        ]),
      ),
    );
    expect(route.points, at(square));
    expect(route.distanceM, closeTo(4438, 15));
  });

  test('on the equator, or the line through Greenwich, is a real place', () {
    const points = [(0.0, 0.01), (0.01, 0.0)];
    expect(read(gpx(track(points))).points, at(points));
  });

  test('points are kept to 10 cm, and the distance is from the exact ones', () {
    const exact = [(0.0100000049, 0.0100000051), (0.0200004444, -0.0100005555)];
    final route = read(gpx(track(exact)));
    expect(route.points, at([(0.01, 0.01), (0.02, -0.010001)]));
    final [a, b] = at(exact);
    expect(route.distanceM, const Distance(roundResult: false)(a, b));
  });

  test('thousands of points are thinned, and all count for the distance', () {
    // A zigzag, so leaving points out would shorten it.
    final many = [
      for (var i = 0; i < 5000; i++) (i.isOdd ? 0.0101 : 0.01, i / 100000),
    ];
    final route = read(gpx(track(many)));
    const meters = Distance(roundResult: false);
    final all = at(many);
    var distance = 0.0;
    for (var i = 1; i < all.length; i++) {
      distance += meters(all[i - 1], all[i]);
    }
    expect(route.points.length, lessThanOrEqualTo(gpxMaxPoints));
    expect(route.points.length, greaterThan(gpxMaxPoints ~/ 2));
    expect((route.points.first, route.points.last), (all.first, all.last));
    expect(route.distanceM, closeTo(distance, 0.001));
  });

  test('points on opposite sides of the world still have a distance', () {
    expect(
      read(gpx(track([(0.0, 0.1), (0.5, 179.8)]))).distanceM,
      greaterThan(19000000),
    );
  });

  final random = Random(1);
  for (final (what, file) in [
    ('not XML', bytes('Hello')),
    ('empty', Uint8List(0)),
    (
      'random bytes',
      Uint8List.fromList([for (var i = 0; i < 5000; i++) random.nextInt(256)]),
    ),
    ('a web page', bytes('<html><body>Hello</body></html>')),
    ('cut short', bytes(gpx(track(square)).substring(0, 250))),
  ]) {
    test('$what: not a GPX file', () {
      expect(() => readGpx(file), says(notGpx));
    });
  }

  for (final (what, inside) in [
    ('nothing', ''),
    ('only waypoints', points(square, tag: 'wpt')),
    ('one point', track(square.take(1))),
    ('every point the same', track(List.filled(5, (0.01, 0.01)))),
  ]) {
    test(
      '$what: no route',
      () => expect(() => read(gpx(inside)), says(noRoute)),
    );
  }

  test('a big file is read off the main thread, problems included', () async {
    final padding = '<!--${'x' * gpxInBackgroundBytes}-->';
    final route = await loadGpx(bytes(gpx(padding + track(square))));
    expect(route.points, at(square));
    await expectLater(loadGpx(bytes(gpx(padding))), says(noRoute));
  });

  test('too big', () {
    expect(
      () => readGpx(Uint8List(gpxMaxBytes + 1)),
      says('This file is too big. The most is 10 MB.'),
    );
  });
}
