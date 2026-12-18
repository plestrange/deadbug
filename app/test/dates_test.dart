import 'package:deadbug/dates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('relativeDay', () {
    test('counts calendar days', () {
      final today = DateTime(2026, 12, 18);
      expect(relativeDay(DateTime(2026, 12, 18), today), 'today');
      expect(relativeDay(DateTime(2026, 12, 17), today), 'yesterday');
      expect(relativeDay(DateTime(2026, 12, 19), today), 'tomorrow');
      expect(relativeDay(DateTime(2026, 12, 15), today), 'Tuesday');
    });

    // 28 March 2027 has 23 hours where clocks change (run with
    // TZ=Europe/London to see it): counting hours would call yesterday
    // "today".
    test('is not fooled by the clocks going forward', () {
      final today = DateTime(2027, 3, 29);
      expect(relativeDay(DateTime(2027, 3, 28), today), 'yesterday');
      expect(relativeDay(DateTime(2027, 3, 27), today), 'Saturday');
    });
  });
}
