/// Runs and rides recorded on a watch and imported from Health Connect.
library;

/// One activity, as listed in History (the API's ActivitySummary).
class ActivitySummary {
  ActivitySummary({
    required this.id,
    required this.sport,
    required this.startedAt,
    required this.endedAt,
    required this.durationS,
    this.distanceM,
    this.distanceEstimated = false,
    this.distanceEntered = false,
    this.heartRateAvg,
    this.feeling,
  });

  factory ActivitySummary.fromJson(Map<String, dynamic> json) =>
      ActivitySummary(
        id: json['id'] as String,
        sport: json['sport'] as String,
        startedAt: DateTime.parse(json['started_at'] as String),
        endedAt: DateTime.parse(json['ended_at'] as String),
        durationS: json['duration_s'] as int,
        distanceM: (json['distance_m'] as num?)?.toDouble(),
        distanceEstimated: (json['distance_estimated'] ?? false) as bool,
        distanceEntered: (json['distance_entered'] ?? false) as bool,
        heartRateAvg: json['heart_rate_avg'] as int?,
        feeling: json['feeling'] as String?,
      );

  final String id;

  /// running, cycling, walking or other.
  final String sport;
  final DateTime startedAt;
  final DateTime endedAt;

  /// Moving time.
  final int durationS;
  final double? distanceM;

  /// Worked out from speed readings because none was recorded.
  final bool distanceEstimated;

  /// Typed in by you on an imported one whose distance was estimated.
  final bool distanceEntered;
  final int? heartRateAvg;
  final String? feeling;

  bool get running => sport == 'running';

  /// e.g. "Run", "Ride"
  String get name => switch (sport) {
    'running' => 'Run',
    'cycling' => 'Ride',
    'walking' => 'Walk',
    _ => 'Activity',
  };
}

const _metersPer = {'mi': 1609.344, 'km': 1000.0};

/// [n] miles or kilometres, in metres.
double metersFrom(double n, String unit) => n * _metersPer[unit]!;

/// [meters] in miles or kilometres.
double metersTo(double meters, String unit) => meters / _metersPer[unit]!;

/// e.g. "0.62 mi", "12.4 km": two decimals under 10.
String formatDistance(double meters, String unit) {
  final n = meters / _metersPer[unit]!;
  return '${n.toStringAsFixed(n < 10 ? 2 : 1)} $unit';
}

/// e.g. "6:25", "1:02:03"
String formatDuration(int seconds) {
  final h = seconds ~/ 3600, m = seconds ~/ 60 % 60, s = seconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// Time per mile or kilometre, e.g. "10:39"; "–" without a distance.
String formatPace(int seconds, double? meters, String unit) {
  if (meters == null || meters < 1) return '–';
  return formatDuration((seconds / (meters / _metersPer[unit]!)).round());
}

/// Miles or kilometres an hour, e.g. "14.2"; "–" without a distance.
String formatSpeed(int seconds, double? meters, String unit) {
  if (meters == null || meters < 1 || seconds <= 0) return '–';
  return (meters / _metersPer[unit]! / (seconds / 3600)).toStringAsFixed(1);
}

/// How fast, the way the sport usually says it: speed for rides, pace for
/// everything else. [label] is the bare label, e.g. "Pace /mi" or "mph".
({String value, String label}) rate(
  String sport,
  int seconds,
  double? meters,
  String unit,
) => sport == 'cycling'
    ? (
        value: formatSpeed(seconds, meters, unit),
        label: unit == 'mi' ? 'mph' : 'km/h',
      )
    : (value: formatPace(seconds, meters, unit), label: 'Pace /$unit');

/// One activity in full, for its page (the API's Activity).
class Activity extends ActivitySummary {
  Activity({
    required super.id,
    required super.sport,
    required super.startedAt,
    required super.endedAt,
    required super.durationS,
    super.distanceM,
    super.distanceEstimated,
    super.distanceEntered,
    super.heartRateAvg,
    super.feeling,
    required this.sourceApp,
    this.externalId,
    this.elevationGainM,
    this.caloriesKcal,
    this.heartRateMax,
    this.heartRate = const [],
    this.notes,
    this.hidden = false,
  });

  factory Activity.fromJson(Map<String, dynamic> json) {
    final s = ActivitySummary.fromJson(json);
    return Activity(
      id: s.id,
      sport: s.sport,
      startedAt: s.startedAt,
      endedAt: s.endedAt,
      durationS: s.durationS,
      distanceM: s.distanceM,
      distanceEstimated: s.distanceEstimated,
      distanceEntered: s.distanceEntered,
      heartRateAvg: s.heartRateAvg,
      feeling: s.feeling,
      sourceApp: json['source_app'] as String,
      externalId: json['external_id'] as String?,
      elevationGainM: (json['elevation_gain_m'] as num?)?.toDouble(),
      caloriesKcal: json['calories_kcal'] as int?,
      heartRateMax: json['heart_rate_max'] as int?,
      heartRate: [
        for (final r in (json['heart_rate'] as List?) ?? const [])
          (seconds: (r as List)[0] as int, bpm: r[1] as int),
      ],
      notes: json['notes'] as String?,
      hidden: (json['hidden'] ?? false) as bool,
    );
  }

  /// The app that recorded it, e.g. com.garmin.android.apps.connectmobile.
  final String sourceApp;

  /// That app's own ID: Garmin Connect's activity number.
  final String? externalId;
  final double? elevationGainM;
  final int? caloriesKcal;
  final int? heartRateMax;
  final List<({int seconds, int bpm})> heartRate;
  final String? notes;
  final bool hidden;

  /// Added by hand in deadbug rather than imported: it can be edited and
  /// deleted.
  bool get manual => sourceApp == manualApp;

  /// Imported without a measured distance: you can type in the one the
  /// watch's own app shows.
  bool get distanceTypable => !manual && (distanceEstimated || distanceEntered);
}

/// source_app for runs and rides added by hand.
const manualApp = 'deadbug';

/// How it felt, as chips: the API's value and what it says.
const feelings = [
  ('great', 'Felt great'),
  ('ok', 'Felt OK'),
  ('tough', 'Tough'),
  ('pain', 'Pain or injury'),
];

/// Where to see the rest (map, splits): the app that recorded it. One place
/// to change if links should go to Strava instead.
({String label, Uri url})? detailsLink(Activity a) =>
    switch ((a.sourceApp, a.externalId)) {
      ('com.garmin.android.apps.connectmobile', final String id) => (
        label: 'Open in Garmin Connect',
        url: Uri.https('connect.garmin.com', '/modern/activity/$id'),
      ),
      _ => null,
    };

/// e.g. "26 ft", "8 m": feet alongside miles.
String formatElevation(double meters, String distanceUnit) =>
    distanceUnit == 'mi'
    ? '${(meters / 0.3048).round()} ft'
    : '${meters.round()} m';
