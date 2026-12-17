/// Loading and saving the plan. Changes show straight away and are saved in
/// the background; if the API refuses or there's no signal, they're undone
/// and the reason is returned to show.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../history/history.dart' show todayProvider;
import '../sessions/session_repository.dart' show localStoreProvider;
import 'plan.dart';
import 'run_plan.dart';

export '../history/history.dart' show todayProvider;

class ScheduleNotifier extends AsyncNotifier<Schedule> {
  ApiClient get _api => ref.read(apiClientProvider);

  /// Far enough back to offer missed items.
  DateTime get _from => addDays(ref.read(todayProvider), -missedLookback);

  Future<Schedule> _fetch() async {
    final json = await _api.get(
      '/schedule',
      query: {'from': formatDate(_from)},
    ) as Map<String, dynamic>;
    unawaited(ref.read(localStoreProvider).saveSchedule(json));
    return Schedule.fromJson(json);
  }

  /// The phone's copy first, since the API can take a few seconds to wake
  /// up, then the API's. If it can't be reached the phone's copy stays.
  @override
  Future<Schedule> build() async {
    final saved = await ref.read(localStoreProvider).schedule();
    if (saved == null) return _fetch();
    unawaited(
      _fetch().then(
        (s) => state = AsyncData(s),
        onError: (Object e) {
          if (e is! ApiException || !e.isTemporary) {
            state = AsyncError(e, StackTrace.current);
          }
        },
      ),
    );
    return Schedule.fromJson(saved);
  }

  void _show(Schedule s) {
    state = AsyncData(s);
    unawaited(ref.read(localStoreProvider).saveSchedule(s.toJson()));
  }

  /// The plan as the server last confirmed it, while changes are saving.
  Schedule? _confirmed;

  /// Changes shown but not yet saved, oldest first.
  final _pending = <DayChanges>[];

  /// Saves run one at a time, in the order the changes were made.
  Future<void> _saving = Future.value();

  bool _anyFailed = false;

  /// Change some days. Shows straight away; returns, once saved, why it
  /// couldn't be, or null. A failed change is taken off the screen without
  /// the ones made after it, and the plan is fetched again once the rest are
  /// saved, in case a later change carried the failed one with it (they're
  /// whole days).
  Future<String?> change(DayChanges changes) {
    final shown = state.value;
    if (shown == null || changes.isEmpty) return Future.value();
    if (_pending.isEmpty) _confirmed = shown;
    _pending.add(changes);
    _show(applyChanges(shown, changes));
    final result = _saving.then((_) => _save(changes));
    _saving = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String?> _save(DayChanges changes) async {
    String? failed;
    try {
      await _api.put('/schedule/days', daysBody(changes));
      _confirmed = applyChanges(_confirmed!, changes);
    } on ApiException catch (e) {
      failed = e.statusCode == 0 ? 'No signal: not changed.' : e.message;
    }
    _pending.removeAt(_pending.indexWhere((c) => identical(c, changes)));
    if (failed != null) {
      _anyFailed = true;
      _show(_pending.fold(_confirmed!, applyChanges));
    }
    if (_pending.isEmpty && _anyFailed) {
      _anyFailed = false;
      try {
        // With any change made meanwhile on top: its save comes next.
        final fresh = _confirmed = await _fetch();
        _show(_pending.fold(fresh, applyChanges));
      } on ApiException {
        // Keep what's shown; the next load puts it right.
      }
    }
    return failed;
  }

  /// Replace the weekly template from today. Returns why it couldn't be
  /// saved, or null.
  Future<String?> saveTemplate(List<TemplateEntry> entries) async {
    try {
      await _api.put('/schedule/template', {
        'starting': formatDate(ref.read(todayProvider)),
        'slots': [for (final e in entries) e.toJson()],
      });
    } on ApiException catch (e) {
      return e.statusCode == 0 ? 'No signal: not saved.' : e.message;
    }
    try {
      _show(await _fetch());
    } on ApiException {
      // Saved; it'll show next time the plan loads.
    }
    return null;
  }

  /// Save a running plan, applying from today. Returns why it couldn't be
  /// saved, or null.
  Future<String?> saveRunPlan(RunPlanDraft draft) async {
    try {
      await _api.put('/schedule/run-plans/${draft.id}', draft.toJson());
    } on ApiException catch (e) {
      return e.statusCode == 0 ? 'No signal: not saved.' : e.message;
    }
    try {
      _show(await _fetch());
    } on ApiException {
      // Saved; it'll show next time the plan loads.
    }
    return null;
  }

  /// Delete a running plan. Returns why it couldn't be, or null.
  Future<String?> deleteRunPlan(String id) async {
    try {
      await _api.delete('/schedule/run-plans/$id');
    } on ApiException catch (e) {
      return e.statusCode == 0 ? 'No signal: not deleted.' : e.message;
    }
    try {
      _show(await _fetch());
    } on ApiException {
      // Deleted; it'll show next time the plan loads.
    }
    return null;
  }

  Future<void> refresh() async => _show(await _fetch());
}

/// The ended running plan whose "No running plan" notice was dismissed, on
/// this phone.
class NoRunPlanDismissed extends AsyncNotifier<String?> {
  @override
  Future<String?> build() => ref.read(localStoreProvider).noRunPlanDismissed();

  Future<void> dismiss(String planId) async {
    state = AsyncData(planId);
    await ref.read(localStoreProvider).saveNoRunPlanDismissed(planId);
  }
}

final noRunPlanDismissedProvider =
    AsyncNotifierProvider<NoRunPlanDismissed, String?>(NoRunPlanDismissed.new);

final scheduleProvider = AsyncNotifierProvider<ScheduleNotifier, Schedule>(
  ScheduleNotifier.new,
);
