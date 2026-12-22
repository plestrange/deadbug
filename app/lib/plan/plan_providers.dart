/// Loading and saving the plan. Changes show straight away and are saved in
/// the background; if the API refuses or there's no signal, they're undone
/// and the reason is returned to show.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../dates.dart' show dayOf;
import '../history/history.dart' show clockProvider, todayProvider;
import '../sessions/session_repository.dart'
    show localStoreProvider, sessionRepositoryProvider;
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
    final schedule = Schedule.fromJson(json);
    // So Start from the plan doesn't wait on the API (2026-12-21: today's
    // workout wasn't on the phone, and the API was waking up).
    unawaited(
      ref
          .read(sessionRepositoryProvider)
          .cacheMissingTemplates(
            schedule.workoutsToStart(ref.read(todayProvider)),
          ),
    );
    return schedule;
  }

  /// The phone's copy first, since the API can take a few seconds to wake
  /// up, then the API's. If it can't be reached the phone's copy stays.
  @override
  Future<Schedule> build() async {
    final saved = await ref.read(localStoreProvider).schedule();
    if (saved == null) return _fetch();
    unawaited(
      _fetchInTurn().then(
        (_) {},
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

  /// The server's plan, with any changes still saving on top. (They're whole
  /// days, so putting one on again is harmless if the server has it.)
  void _showFetched(Schedule fresh) {
    _confirmed = fresh;
    _show(_pending.fold(fresh, applyChanges));
  }

  /// Fetch and show the plan, waiting for any day save in progress first. A
  /// fetch at the same time as a save could be read before the save lands,
  /// and showing it would hide a change already saved.
  Future<void> _fetchInTurn() {
    final done = _saving.then((_) async => _showFetched(await _fetch()));
    _saving = done.then((_) {}, onError: (_) {});
    return done;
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
  /// whole days). A failed change whose days a later one covers returns null:
  /// it's saved with that one, or that one says why not.
  Future<String?> change(DayChanges changes) {
    final shown = state.value;
    if (shown == null || changes.isEmpty) return Future.value();
    if (_pending.isEmpty) _confirmed = shown;
    _pending.add(changes);
    _show(applyChanges(shown, changes));
    final result = _saving.then((_) => _save(changes));
    // The refetch waits its turn too, so it can't undo a later save.
    _saving = result.then((_) => _refetchIfFailed(), onError: (_) {});
    return result;
  }

  Future<String?> _save(DayChanges changes) async {
    String? failed;
    try {
      await _api.put('/schedule/days', daysBody(changes));
      _confirmed = applyChanges(_confirmed!, changes);
    } on ApiException catch (e) {
      failed = e.statusCode == 0 ? 'No signal: not changed.' : e.message;
    } on Object {
      failed = "Couldn't save: not changed.";
    }
    _pending.removeAt(_pending.indexWhere((c) => identical(c, changes)));
    if (failed != null) {
      // A later change of the same days carries this one with it, so it's
      // saved with that one (or that one says why not).
      final carried = changes.keys.every(
        (day) => _pending.any((later) => later.containsKey(day)),
      );
      if (carried) failed = null;
      _anyFailed = true;
      _show(_pending.fold(_confirmed!, applyChanges));
    }
    return failed;
  }

  Future<void> _refetchIfFailed() async {
    if (_pending.isEmpty && _anyFailed) {
      _anyFailed = false;
      try {
        // Any change made meanwhile goes on top: its save comes next.
        _showFetched(await _fetch());
      } on Object {
        // Keep what's shown; the next load puts it right.
      }
    }
  }

  /// Replace the weekly template from today. Returns why it couldn't be
  /// saved, or null.
  /// [base] is the template version it was edited from.
  Future<String?> saveTemplate(
    List<TemplateEntry> entries, {
    String? base,
  }) async {
    final starting = _today;
    try {
      final saved = await _api.put('/schedule/template', {
        'starting': formatDate(starting),
        'slots': [for (final e in entries) e.toJson()],
        'base': ?base,
      }) as Map<String, dynamic>;
      // Show it, with its new version, before the refetch: if that fails,
      // the next save from here still has the right base.
      _adopt(
        (s) => s.withTemplate(starting, [
          for (final j in saved['slots'] as List)
            Slot.fromJson(j as Map<String, dynamic>),
        ], saved['template_version'] as String?),
      );
    } on ApiException catch (e) {
      return _whyNotSaved(e, _editorStale);
    }
    try {
      await _fetchInTurn();
    } on ApiException {
      // Saved; it'll show next time the plan loads.
    }
    return null;
  }

  /// Save a running plan, applying from today. Returns why it couldn't be
  /// saved, or null. [fromEditor] is false for a change made on the Plan
  /// tab, where there's no editor to leave if the plan changed elsewhere.
  Future<String?> saveRunPlan(
    RunPlanDraft draft, {
    bool fromEditor = true,
  }) async {
    try {
      final saved = await _api.put(
        '/schedule/run-plans/${draft.id}',
        draft.toJson(starting: _today),
      ) as Map<String, dynamic>;
      _adopt((s) => s.withRunPlan(RunPlan.fromJson(saved)));
    } on ApiException catch (e) {
      return _whyNotSaved(e, fromEditor ? _editorStale : _tabStale);
    }
    try {
      await _fetchInTurn();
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
      await _fetchInTurn();
    } on ApiException {
      // Deleted; it'll show next time the plan loads.
    }
    return null;
  }

  Future<void> refresh() => _fetchInTurn();

  /// The day now, read from the clock at save time rather than kept from
  /// when an editor opened.
  DateTime get _today => dayOf(ref.read(clockProvider)());

  /// What a save returned, shown at once: the server's copy (while day
  /// changes are saving) and what's on screen.
  void _adopt(Schedule Function(Schedule) saved) {
    final shown = state.value;
    if (shown == null) return;
    if (_confirmed case final c?) _confirmed = saved(c);
    _show(saved(shown));
  }

  static const _editorStale =
      'Not saved: this plan was changed elsewhere since you opened it. '
      'Leave without saving and open it again to see the latest.';
  static const _tabStale =
      'Not saved: this plan was changed elsewhere. The latest is loading; '
      'try again in a moment.';

  String _whyNotSaved(ApiException e, String stale) {
    if (e.statusCode == 0) return 'No signal: not saved.';
    if (e.code == 'stale_version') {
      // Fetch the latest, so trying again starts from it.
      unawaited(_fetchInTurn().catchError((Object _) {}));
      return stale;
    }
    return e.message;
  }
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
