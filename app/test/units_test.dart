import 'package:deadbug/editor/draft.dart';
import 'package:deadbug/history/history.dart';
import 'package:deadbug/sessions/session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('weights convert both ways, to 2 decimals like the API', () {
    expect(convertWeight(16, 'kg', 'lb'), 35.27);
    expect(convertWeight(50, 'lb', 'kg'), 22.68);
    expect(convertWeight(35, 'lb', 'lb'), 35);
  });

  test('a weight shows in your unit, or as entered without one', () {
    expect(showWeight(16, 'kg', 'lb'), '35.27 lb');
    expect(showWeight(35, 'lb', 'lb'), '35 lb');
    expect(showWeight(16, 'kg'), '16 kg');
  });

  test('logged sets show in your unit', () {
    final set = SetLog(
      id: 's1',
      round: 1,
      reps: 10,
      weight: 20,
      weightUnit: 'kg',
      completedAt: DateTime.utc(2026, 10, 21),
    );
    expect(describeSet(set), '10 reps 20 kg');
    expect(describeSet(set, unit: 'lb'), '10 reps 44.09 lb');
  });
}
