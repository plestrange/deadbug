/// Calendar dates: the phone's local days, and the API's "YYYY-MM-DD" form of
/// them.
library;

/// Midnight at the start of [time]'s day, in local time.
DateTime dayOf(DateTime time) {
  final local = time.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// The first day of [day]'s week. [firstDayOfWeek] is 0 for Sunday, 1 for
/// Monday (as in MaterialLocalizations.firstDayOfWeekIndex).
DateTime weekOf(DateTime day, int firstDayOfWeek) {
  final d = dayOf(day);
  return DateTime(
    d.year,
    d.month,
    d.day - (d.weekday % 7 - firstDayOfWeek) % 7,
  );
}

DateTime addDays(DateTime day, int n) =>
    DateTime(day.year, day.month, day.day + n);

/// Calendar days from [from] to [to] (not hours, which daylight saving can
/// make 23 or 25 a day).
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

// As the API sends them.

DateTime parseDate(String s) {
  final [y, m, d] = s.split('-').map(int.parse).toList();
  return DateTime(y, m, d);
}

String formatDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

// For people: "Wed 2 Dec", "7–13 Dec".

const monthNames = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Monday first, as [DateTime.weekday] counts: `weekdayNames[d.weekday - 1]`.
const weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// e.g. "7 Dec"
String dayMonth(DateTime d) => '${d.day} ${monthNames[d.month - 1]}';

/// e.g. "Wednesday 2 Dec"
String longDate(DateTime d) => '${weekdayNames[d.weekday - 1]} ${dayMonth(d)}';

/// e.g. "Wed 2 Dec"
String shortDate(DateTime d) =>
    '${weekdayNames[d.weekday - 1].substring(0, 3)} ${dayMonth(d)}';

/// e.g. "7–13 Dec", "28 Dec – 3 Jan"
String weekRange(DateTime first) {
  final last = addDays(first, 6);
  return first.month == last.month
      ? '${first.day}–${dayMonth(last)}'
      : '${dayMonth(first)} – ${dayMonth(last)}';
}

/// e.g. "today", "yesterday", "Monday", or "Mon 23 Nov" over a week ago.
String relativeDay(DateTime day, DateTime today) {
  final n = today.difference(day).inDays;
  return switch (n) {
    0 => 'today',
    1 => 'yesterday',
    -1 => 'tomorrow',
    > 1 && < 7 => weekdayNames[day.weekday - 1],
    _ => shortDate(day),
  };
}
