import 'dart:async';
import 'dart:convert';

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
  static const _key = 'error_log';
  static const _lastSeenKey = 'error_log_last_seen';

  /// The screen showing now, kept up to date by [watchRoute].
  String? route;

  /// Writes go one at a time, so a burst of errors can't lose any.
  Future<void> _pending = Future.value();

  Future<List<LoggedError>> entries() async {
    final text = await _prefs.getString(_key);
    if (text == null) return [];
    return [
      for (final e in jsonDecode(text) as List)
        LoggedError.fromJson(e as Map<String, dynamic>),
    ];
  }

  Future<void> _change(void Function(List<LoggedError>) change) {
    return _pending = _pending
        .then((_) async {
          final list = await entries();
          change(list);
          if (list.length > limit) list.removeRange(0, list.length - limit);
          await _prefs.setString(
            _key,
            jsonEncode([for (final e in list) e.toJson()]),
          );
        })
        .catchError((Object e) => debugPrint('Error log unavailable: $e'));
  }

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
    return _change((list) {
      final last = list.isEmpty ? null : list.last;
      if (last != null &&
          last.kind == entry.kind &&
          last.message == entry.message &&
          last.route == entry.route) {
        list.last = last.again(now);
      } else {
        list.add(entry);
      }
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
    await _change((list) => list.add(entry));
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
    return _change((list) {
      for (var i = 0; i < list.length; i++) {
        if (counts[list[i].id] == list[i].count) list[i] = list[i]._sent();
      }
    });
  }

  Future<void> clear() => _change((list) => list.clear());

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
