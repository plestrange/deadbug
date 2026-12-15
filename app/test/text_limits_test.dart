import 'package:deadbug/text_limits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fitText leaves short text alone', () {
    expect(fitText('Left hip felt tight'), 'Left hip felt tight');
  });

  test('fitText cuts to the limit in code points', () {
    final long = '💪' * (textMax + 5);
    final cut = fitText(long);
    expect(cut.runes.length, textMax);
    expect(cut, '💪' * textMax);
  });
}
