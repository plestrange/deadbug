import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../config.dart';
import '../text_limits.dart';
import 'error_log.dart';

/// The longest route the API takes; message and stack take [textMax].
/// Keep in step with AppErrorIn in api/src/deadbug_api/schemas.py.
const routeMax = 2000;

/// Send the error log's new and changed lines to the API, so it can be read
/// without the phone. Lines stay on the phone either way; ones that don't get
/// through go next time. Returns how many went.
Future<int> uploadErrors(
  ApiClient api,
  ErrorLog log, {
  String appBuild = Config.appBuild,
}) async {
  var sent = 0;
  try {
    var batch = await log.unsent();
    // The server takes 100 at a time; the log keeps 50, so one is enough.
    batch = batch.take(100).toList();
    if (batch.isEmpty) return 0;
    await api.post('/app-errors', [
      for (final e in batch)
        {
          ...e.toJson()..remove('sent'),
          // The API refuses the whole batch for one line it can't take, and
          // that line would be sent again every time. The phone keeps it whole.
          'message': _fit(e.message, textMax),
          'route': e.route == null ? null : _fit(e.route!, routeMax),
          'stack': e.stack == null ? null : _fit(e.stack!, textMax),
          // The log keeps local times, without an offset.
          'time': e.time.toUtc().toIso8601String(),
          'app_build': appBuild.isEmpty ? null : appBuild,
        },
    ]);
    await log.markSent(batch);
    sent = batch.length;
  } catch (e) {
    // Not recorded in the log itself: no signal would add a line every time.
    debugPrint('Error log upload failed: $e');
  }
  return sent;
}

/// Upload now, then every [every] while the app runs.
Timer uploadErrorsEvery(
  ApiClient Function() api,
  ErrorLog log, {
  Duration every = const Duration(minutes: 5),
}) {
  unawaited(uploadErrors(api(), log));
  return Timer.periodic(every, (_) => uploadErrors(api(), log));
}

/// [text] as the API takes it: at most [max] code points, without NUL, and
/// with any half an emoji (a lone surrogate) replaced, through UTF-8: the
/// database refuses both.
String _fit(String text, int max) =>
    fitText(utf8.decode(utf8.encode(text.replaceAll('\u0000', ''))), max);
