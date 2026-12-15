import 'package:flutter/services.dart';

/// The longest text the API accepts, so typing or pasting more stops at the
/// limit instead of an upload being refused. Keep these in step with
/// NAME_MAX and TEXT_MAX in api/src/deadbug_api/schemas.py.
const nameMax = 200;
const textMax = 20000;

/// For a name or another one-line field.
final nameLimit = [CodePointLimit(nameMax)];

/// For notes, instructions and other free text.
final textLimit = [CodePointLimit(textMax)];

/// [text] cut to [max] code points ([textMax] unless given), for text put
/// together in code rather than typed into one field.
String fitText(String text, [int max = textMax]) => text.runes.length <= max
    ? text
    : String.fromCharCodes(text.runes.take(max));

/// Stops a field at [max] code points, which is what the API counts. Flutter's
/// LengthLimitingTextInputFormatter counts characters as you see them, and one
/// emoji can be several code points, so it can let through text the API
/// refuses.
class CodePointLimit extends TextInputFormatter {
  CodePointLimit(this.max);

  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= max) return newValue;
    // An edit that would go over is ignored, as at the end of any limited field.
    if (oldValue.text.runes.length <= max) return oldValue;
    final cut = fitText(newValue.text, max);
    return TextEditingValue(
      text: cut,
      selection: TextSelection.collapsed(offset: cut.length),
    );
  }
}
