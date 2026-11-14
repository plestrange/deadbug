/// Weekly totals of runs and rides, for the Cardio tab. Plain volume, not
/// progress: a lighter week can be the plan.
library;

import '../activities/activity.dart';
import '../history/history.dart' show weekOf;

/// The sports the Cardio tab charts, in their fixed order (and colours).
const cardioSports = ['running', 'cycling'];

/// What the chart measures.
enum CardioMeasure { distance, time }

/// One week's runs and rides.
class CardioWeek {
  CardioWeek(this.start, this.activities);

  /// The first day of the week, at local midnight.
  final DateTime start;

  /// Newest first.
  final List<ActivitySummary> activities;

  Iterable<ActivitySummary> of(String sport) =>
      activities.where((a) => a.sport == sport);

  double meters(String sport) =>
      of(sport).fold(0, (n, a) => n + (a.distanceM ?? 0));

  int seconds(String sport) => of(sport).fold(0, (n, a) => n + a.durationS);

  /// Metres or seconds.
  double total(String sport, CardioMeasure measure) => switch (measure) {
    CardioMeasure.distance => meters(sport),
    CardioMeasure.time => seconds(sport).toDouble(),
  };
}

/// Every week from your first run or ride to this one, oldest first, and at
/// least [minWeeks] of them so a new chart isn't a single fat bar. Empty weeks
/// stay in: a week off is part of the picture.
List<CardioWeek> cardioWeeks(
  List<ActivitySummary> activities, {
  required DateTime today,
  required int firstDayOfWeek,
  int minWeeks = 12,
}) {
  final byWeek = <DateTime, List<ActivitySummary>>{};
  for (final a in activities) {
    if (!cardioSports.contains(a.sport)) continue;
    byWeek.putIfAbsent(weekOf(a.startedAt, firstDayOfWeek), () => []).add(a);
  }
  final thisWeek = weekOf(today, firstDayOfWeek);
  var start = DateTime(
    thisWeek.year,
    thisWeek.month,
    thisWeek.day - 7 * (minWeeks - 1),
  );
  for (final w in byWeek.keys) {
    if (w.isBefore(start)) start = w;
  }
  return [
    for (
      var w = start;
      !w.isAfter(thisWeek);
      w = DateTime(w.year, w.month, w.day + 7)
    )
      CardioWeek(
        w,
        (byWeek[w] ?? [])..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
      ),
  ];
}

/// e.g. "47 min", "1h 05m"; "–" for nothing.
String formatTotalTime(int seconds) {
  final minutes = seconds ~/ 60;
  if (minutes == 0) return '–';
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
}
