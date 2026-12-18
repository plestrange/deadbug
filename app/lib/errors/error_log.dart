import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// One line of the error log: an uncaught error, or the app opening.
class LoggedError {
  LoggedError({
    String? id,
    required this.time,
    required this.kind,
    required this.message,
    this.route,
    this.stack,
    this.count = 1,
    this.sent = false,
  }) : id = id ?? const Uuid().v4();

  /// Stays the same as [count] goes up, so the server updates its copy.
  final String id;

  final DateTime time;

  /// 'flutter' (building or drawing a screen), 'async' (everything else
  /// uncaught), or 'opened' (the app started).
  final String kind;
  final String message;

  /// The screen showing at the time.
  final String? route;
  final String? stack;

  /// How many times in a row it happened (a broken screen can throw on
  /// every frame).
  final int count;

  /// Uploaded as it is now.
  final bool sent;

  bool get opened => kind == 'opened';

  LoggedError again(DateTime at) => LoggedError(
    id: id,
    time: at,
    kind: kind,
    message: message,
    route: route,
    stack: stack,
    count: count + 1,
  );

  LoggedError _sent() => LoggedError(
    id: id,
    time: time,
    kind: kind,
    message: message,
    route: route,
    stack: stack,
    count: count,
    sent: true,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'time': time.toIso8601String(),
    'kind': kind,
    'message': message,
    'route': route,
    'stack': stack,
    'count': count,
    'sent': sent,
  };

  factory LoggedError.fromJson(Map<String, dynamic> json) => LoggedError(
    // Lines kept before uploads began have no id: one made from the line
    // stays the same until it's saved.
    id: (json['id'] ?? '${json['time']} ${json['kind']}') as String?,
    time: DateTime.parse(json['time'] as String),
    kind: json['kind'] as String,
    message: json['message'] as String,
    route: json['route'] as String?,
    stack: json['stack'] as String?,
    count: (json['count'] ?? 1) as int,
    sent: (json['sent'] ?? false) as bool,
  );

  /// As text, for pasting into a message.
  String describe() {
    final b = StringBuffer('${time.toIso8601String()} $kind');
    if (route != null) b.write(' on $route');
    if (count > 1) b.write(' (×$count)');
    b
      ..writeln()
      ..writeln(message);
    if (stack != null) b.writeln(stack);
    return b.toString();
  }
}

/// Uncaught errors, kept on the phone so a problem leaves a record even
/// without a cable. The newest [limit] entries are kept.
///
/// A frozen app can't write anything, so each start also records which
/// screen was showing last time and when: a freeze shows up as an
/// "opened" line after a gap, naming where it stuck.
class ErrorLog {
  ErrorLog([SharedPreferencesAsync? prefs, DateTime Function()? clock])
    : _prefs = prefs ?? SharedPreferencesAsync(),
      _clock = clock ?? DateTime.now;

  final SharedPreferencesAsync _prefs;
  final DateTime Function() _clock;

  static const limit = 50;

  /// Each line under its own key, so the background import's engine and the
  /// open app, each with its own [ErrorLog], can add lines without one
  /// rewriting the list over the other's. The key starts with a time in
  /// microseconds that only goes up (see [_keyFor]), so keys sort in the
  /// order lines were added.
  static const _linePrefix = 'error_log_line:';

  /// Where the whole list used to be kept, as one value.
  static const _oldKey = 'error_log';
  static const _lastSeenKey = 'error_log_last_seen';

  /// The screen showing now, kept up to date by [watchRoute].
  String? route;

  /// Writes go one at a time, so a burst of errors can't lose any.
  Future<void> _pending = Future.value();

  /// This log's own mark in its keys: two engines adding a line at the same
  /// moment mustn't make the same key.
  final _tag = const Uuid().v4().substring(0, 8);

  static String _at(int micros) => micros.toString().padLeft(17, '0');

  static int _microsOf(String key) =>
      int.parse(key.substring(_linePrefix.length, _linePrefix.length + 17));

  /// A key for a line added at [time], after every one in [lines]: if the
  /// clock has gone back (a network time fix, or set by hand), just after the
  /// last line, so a new line never sorts first and gets pruned.
  String _keyFor(DateTime time, List<(String, LoggedError)> lines) {
    final after = lines.isEmpty ? 0 : _microsOf(lines.last.$1) + 1;
    final micros = max(time.microsecondsSinceEpoch, after);
    return '$_linePrefix${_at(micros)}-$_tag';
  }

  /// One line as stored now, read just before changing it, since the other
  /// engine may have changed it since [_lines] read it.
  Future<LoggedError?> _read(String key) async {
    final text = await _prefs.getString(key);
    return text == null
        ? null
        : LoggedError.fromJson(jsonDecode(text) as Map<String, dynamic>);
  }

  /// Every line, oldest first.
  Future<List<LoggedError>> entries() async => [
    for (final (_, e) in await _lines()) e,
  ];

  /// Every line with its key, oldest first.
  Future<List<(String, LoggedError)>> _lines() async {
    await _moveOldList();
    final keys = {
      for (final k in await _prefs.getKeys())
        if (k.startsWith(_linePrefix)) k,
    };
    if (keys.isEmpty) return [];
    final values = await _prefs.getAll(allowList: keys);
    final lines = [
      for (final MapEntry(:key, :value) in values.entries)
        if (value is String)
          (
            key,
            LoggedError.fromJson(jsonDecode(value) as Map<String, dynamic>),
          ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return lines;
  }

  /// A log kept as one list, from before: one line per key from now on.
  Future<void> _moveOldList() async {
    final text = await _prefs.getString(_oldKey);
    if (text == null) return;
    final old = [
      for (final e in jsonDecode(text) as List)
        LoggedError.fromJson(e as Map<String, dynamic>),
    ];
    var micros = 0;
    for (final (n, e) in old.indexed) {
      // Both engines may move it at once. Stop once the other has finished,
      // and never write over a line already moved (it may have counted up
      // since): the keys depend only on the list, so both make the same ones.
      if (await _prefs.getString(_oldKey) == null) return;
      micros = max(e.time.microsecondsSinceEpoch, micros + 1);
      final key =
          '$_linePrefix${_at(micros)}-old${n.toString().padLeft(3, '0')}';
      if (await _prefs.getString(key) == null) await _put(key, e);
    }
    await _prefs.remove(_oldKey);
  }

  Future<void> _change(
    Future<void> Function(List<(String, LoggedError)> lines) change,
  ) {
    return _pending = _pending
        .then((_) async {
          await change(await _lines());
          // Keep the newest [limit]; the other engine may have added some.
          final lines = await _lines();
          if (lines.length > limit) {
            await _prefs.clear(
              allowList: {
                for (final (key, _) in lines.take(lines.length - limit)) key,
              },
            );
          }
        })
        .catchError((Object e) => debugPrint('Error log unavailable: $e'));
  }

  Future<void> _put(String key, LoggedError e) =>
      _prefs.setString(key, jsonEncode(e.toJson()));

  /// Add an error. The same error again straight after counts up instead of
  /// adding a line.
  Future<void> record(String kind, Object error, StackTrace? stack) {
    final now = _clock();
    final entry = LoggedError(
      time: now,
      kind: kind,
      message: '$error',
      route: route,
      stack: _trim(stack),
    );
    return _change((lines) async {
      if (lines.lastOrNull case (final key, _)) {
        final last = await _read(key);
        if (last != null &&
            last.kind == entry.kind &&
            last.message == entry.message &&
            last.route == entry.route) {
          return _put(key, last.again(now));
        }
      }
      await _put(_keyFor(now, lines), entry);
    });
  }

  /// Note the app opening, with where it was last time.
  Future<void> opened() async {
    String message = 'App opened';
    try {
      final text = await _prefs.getString(_lastSeenKey);
      if (text != null) {
        final last = jsonDecode(text) as Map<String, dynamic>;
        message +=
            ' · last time on ${last['route']}, still running at '
            '${DateTime.parse(last['time'] as String).toIso8601String()}';
      }
    } catch (_) {}
    final entry = LoggedError(time: _clock(), kind: 'opened', message: message);
    await _change((lines) => _put(_keyFor(entry.time, lines), entry));
  }

  /// Remember the screen showing, for errors and the next [opened].
  Future<void> seen(String route) {
    this.route = route;
    return _alive();
  }

  /// Every [every] while it runs, note that the app is still going, so the
  /// next [opened] says roughly when it stopped.
  Timer heartbeat({Duration every = const Duration(seconds: 30)}) =>
      Timer.periodic(every, (_) => _alive());

  Future<void> _alive() {
    if (route == null) return Future.value();
    return _pending = _pending
        .then(
          (_) => _prefs.setString(
            _lastSeenKey,
            jsonEncode({'route': route, 'time': _clock().toIso8601String()}),
          ),
        )
        .catchError((Object e) => debugPrint('Error log unavailable: $e'));
  }

  /// Lines not yet uploaded, or changed since, oldest first.
  Future<List<LoggedError>> unsent() async => [
    for (final e in await entries())
      if (!e.sent) e,
  ];

  /// Note that [uploaded] reached the server. A line that has counted up
  /// since stays unsent.
  Future<void> markSent(Iterable<LoggedError> uploaded) {
    final counts = {for (final e in uploaded) e.id: e.count};
    return _change((lines) async {
      for (final (key, e) in lines) {
        if (e.sent || !counts.containsKey(e.id)) continue;
        // As stored now: if the other engine counted it up meanwhile, it
        // stays unsent, to upload with the new count.
        final now = await _read(key);
        if (now != null && !now.sent && counts[now.id] == now.count) {
          await _put(key, now._sent());
        }
      }
    });
  }

  Future<void> clear() => _change(
    (lines) async => lines.isEmpty
        ? null
        : _prefs.clear(allowList: {for (final (k, _) in lines) k}),
  );

  static String? _trim(StackTrace? stack) {
    if (stack == null) return null;
    final lines = stack.toString().trimRight().split('\n');
    return lines.take(25).join('\n');
  }
}

/// The phone's error log.
final errorLog = ErrorLog();

/// Send every uncaught error to [log] as well as the console.
void installErrorLog(ErrorLog log) {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    log.record('flutter', details.exceptionAsString(), details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Uncaught: $error\n$stack');
    log.record('async', error, stack);
    return true;
  };
}

/// Keep [ErrorLog.route] on the screen showing.
void watchRoute(ErrorLog log, Listenable delegate, String Function() location) {
  String? last;
  void check() {
    final now = location();
    if (now.isEmpty || now == last) return;
    last = now;
    log.seen(now);
  }

  delegate.addListener(check);
  check();
}
