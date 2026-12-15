import 'package:flutter/services.dart';

/// The longest text the API accepts, so typing or pasting more stops at the
/// limit instead of an upload being refused. Keep these in step with
/// NAME_MAX and TEXT_MAX in api/src/deadbug_api/schemas.py.
const nameMax = 200;
const textMax = 20000;

/// For a name or another one-line field.
final nameLimit = [LengthLimitingTextInputFormatter(nameMax)];

/// For notes, instructions and other free text.
final textLimit = [LengthLimitingTextInputFormatter(textMax)];

/// [text] cut to [textMax], for text put together in code rather than typed
/// into one field. Counts code points, as the API does.
String fitText(String text) => text.runes.length <= textMax
    ? text
    : String.fromCharCodes(text.runes.take(textMax));
