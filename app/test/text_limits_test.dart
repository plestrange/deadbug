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

  TextEditingValue type(CodePointLimit limit, String before, String after) =>
      limit.formatEditUpdate(
        TextEditingValue(text: before),
        TextEditingValue(text: after),
      );

  test('the field limit counts emoji as the API does', () {
    final limit = CodePointLimit(4);
    // A thumbs-up with a skin tone is one character but two code points.
    expect(type(limit, '👍🏽', '👍🏽👍🏽').text, '👍🏽👍🏽');
    expect(type(limit, '👍🏽👍🏽', '👍🏽👍🏽a').text, '👍🏽👍🏽');
    expect(type(limit, 'abc', 'abcd').text, 'abcd');
  });
}
