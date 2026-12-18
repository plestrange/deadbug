/// Running plans: the list, and the editor, where each week is laid out on
/// its own (a grid on wide screens, a card per week on the phone), or the
/// whole plan as a month calendar.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dates.dart';
import '../history/history.dart' show historyProvider;
import '../providers.dart';
import '../screens/common.dart';
import '../sessions/session.dart' show newId;
import 'plan.dart';
import 'plan_pickers.dart';
import 'plan_providers.dart';
import 'run_plan.dart';
import 'run_plan_calendar.dart';
import '../text_limits.dart';

part 'run_plan_weeks.dart';
part 'run_plan_grid.dart';

const _days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// e.g. "7 Dec – 3 Jan · 4 weeks"
String planDates(RunPlan p) =>
    '${dayMonth(p.startsOn)} – ${dayMonth(p.lastDay)} · '
    '${p.weeks} week${p.weeks == 1 ? '' : 's'}';

IconData kindIcon(PlanKind kind) => switch (kind) {
  PlanKind.running => Icons.directions_run,
  PlanKind.cycling => Icons.directions_bike,
  PlanKind.workout => Icons.fitness_center,
};

/// Start a new plan: blank, or a copy of one you've had.
Future<void> newRunPlan(BuildContext context, Schedule schedule) async {
  if (schedule.runPlans.isEmpty) {
    context.go('/plan/running/new');
    return;
  }
  final copy = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Blank plan'),
            onTap: () => Navigator.pop(context, ''),
          ),
          const Divider(),
          const ListTile(dense: true, title: Text('Or start from a copy of')),
          for (final p in schedule.runPlans.reversed)
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: Text(p.name),
              subtitle: Text(planDates(p)),
              onTap: () => Navigator.pop(context, p.id),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (copy == null || !context.mounted) return;
  context.go(
    copy.isEmpty ? '/plan/running/new' : '/plan/running/new?copy=$copy',
  );
}

/// Ask how to fill a week inserted before week [at]: true to copy the week
/// before, false for an empty one, null if cancelled.
Future<bool?> askInsertWeek(BuildContext context, int at) => showDialog<bool>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text('Insert a week before week ${at + 1}'),
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        child: Text('Week ${at + 1} and every week after it move back a week.'),
      ),
      if (at > 0)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, true),
          child: Text('Repeat week $at'),
        ),
      SimpleDialogOption(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Empty week'),
      ),
    ],
  ),
);

/// Every running plan: on now, coming up, and past.
class RunPlansScreen extends ConsumerWidget {
  const RunPlansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedule = ref.watch(scheduleProvider);
    final today = ref.watch(todayProvider);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Running plans')),
      floatingActionButton: schedule.hasValue
          ? FloatingActionButton.extended(
              onPressed: () => newRunPlan(context, schedule.requireValue),
              icon: const Icon(Icons.add),
              label: const Text('New plan'),
            )
          : null,
      body: AsyncBody(
        value: schedule,
        onRetry: () => ref.invalidate(scheduleProvider),
        builder: (s) {
          final now = s.runPlanOn(today);
          final coming = [
            for (final p in s.runPlans)
              if (p.startsOn.isAfter(today)) p,
          ];
          final past = [
            for (final p in s.runPlans.reversed)
              if (p.endedBy(today)) p,
          ];
          Widget section(String title, List<RunPlan> plans) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(title, style: text.titleSmall),
              ),
              for (final p in plans)
                ListTile(
                  leading: const Icon(Icons.directions_run),
                  title: Text(p.name),
                  subtitle: Text(
                    p == now
                        ? '${planDates(p)} · week ${p.weekOf(today) + 1} now'
                        : planDates(p),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.go('/plan/running/${p.id}'),
                ),
            ],
          );
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.only(bottom: 88),
                children: [
                  if (s.runPlans.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Lay out several weeks of runs and rides at once: '
                        'each week its own days and targets. While a plan '
                        'is on, it places your runs and rides, and your '
                        'weekly plan places your workouts.',
                        style: text.bodyLarge,
                      ),
                    ),
                  if (now != null) section('On now', [now]),
                  if (coming.isNotEmpty) section('Coming up', coming),
                  if (past.isNotEmpty) section('Past plans', past),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Lay out a running plan week by week. [id] is 'new' for a new plan,
/// optionally a copy of [copyOf].
class RunPlanEditorScreen extends ConsumerStatefulWidget {
  const RunPlanEditorScreen({super.key, required this.id, this.copyOf});

  final String id;
  final String? copyOf;

  @override
  ConsumerState<RunPlanEditorScreen> createState() =>
      _RunPlanEditorScreenState();
}

class _RunPlanEditorScreenState extends ConsumerState<RunPlanEditorScreen> {
  RunPlanDraft? _draft;
  final _name = TextEditingController();
  var _changed = false;
  var _saving = false;
  var _missing = false;

  /// Weeks or the calendar: the last one used, kept on each device.
  var _calendar = false;
  static const _viewKey = 'run_plan_view';

  @override
  void initState() {
    super.initState();
    _loadView();
  }

  Future<void> _loadView() async {
    try {
      final view = await SharedPreferencesAsync().getString(_viewKey);
      if (mounted) setState(() => _calendar = view == 'calendar');
    } catch (_) {
      // Storage unavailable, e.g. a private window: Weeks it is.
    }
  }

  void _setView(bool calendar) {
    setState(() => _calendar = calendar);
    SharedPreferencesAsync()
        .setString(_viewKey, calendar ? 'calendar' : 'weeks')
        .catchError((_) {});
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _load(Schedule schedule, DateTime today) {
    if (widget.id == 'new') {
      final start = nextPlanStart(schedule, today);
      final from = widget.copyOf == null
          ? null
          : schedule.runPlan(widget.copyOf!);
      _draft = from == null
          ? RunPlanDraft.blank(newId(), startsOn: start, today: today)
          : RunPlanDraft.copy(from, newId(), startsOn: start, today: today);
      _changed = true;
    } else if (schedule.runPlan(widget.id) case final plan?) {
      _draft = RunPlanDraft.edit(plan, today: today);
    } else {
      _missing = true;
      return;
    }
    _name.text = _draft!.name;
  }

  void _edit(void Function(RunPlanDraft d) change) => setState(() {
    change(_draft!);
    _changed = true;
  });

  void _snack(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _save() async {
    final draft = _draft!;
    draft.name = _name.text.trim().isEmpty ? 'Running plan' : _name.text;
    setState(() => _saving = true);
    final error = await ref.read(scheduleProvider.notifier).saveRunPlan(draft);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) return _snack(error);
    _changed = false;
    context.go('/plan/running');
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${_draft!.name}?'),
        content: const Text(
          'Its runs and rides come off your plan. Ones you\'ve done stay in '
          'History.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final error = await ref
        .read(scheduleProvider.notifier)
        .deleteRunPlan(_draft!.id);
    if (!mounted) return;
    if (error != null) return _snack(error);
    _changed = false;
    context.go('/plan/running');
  }

  Future<void> _pickStart() async {
    final draft = _draft!;
    final first = sundayOnOrAfter(draft.today);
    final picked = await showDatePicker(
      context: context,
      initialDate: draft.startsOn.isBefore(first) ? first : draft.startsOn,
      firstDate: first,
      lastDate: addDays(draft.today, 366),
      selectableDayPredicate: (d) => d.weekday == DateTime.sunday,
      helpText: 'Starts on a Sunday',
    );
    if (picked != null) _edit((d) => d.startsOn = picked);
  }

  Future<void> _editDay(int week, int weekday) async {
    final draft = _draft!;
    final items = await showModalBottomSheet<List<Planned>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _DaySheet(
        title:
            '${_days[weekday]} ${dayMonth(draft.dateOf(week, weekday))} · '
            'week ${week + 1}',
        items: draft.weeks[week][weekday],
      ),
    );
    if (items != null) _edit((d) => d.weeks[week][weekday] = items);
  }

  Future<void> _weekAction(int week, String action) async {
    switch (action) {
      case 'insert':
        final copy = await askInsertWeek(context, week);
        if (copy != null) {
          _edit((d) => d.insertWeek(week, copyPrevious: copy));
        }
      case 'clear':
        _edit((d) {
          for (var wd = 0; wd < 7; wd++) {
            if (!d.locked(week, wd)) d.weeks[week][wd] = [];
          }
        });
      case 'remove':
        _edit((d) => d.removeWeek(week));
    }
  }

  Future<bool> _discard() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard changes?'),
          content: Text(
            _draft?.isNew ?? true
                ? 'The plan won\'t be saved.'
                : 'The plan stays as it was.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final schedule = ref.watch(scheduleProvider);
    final today = ref.watch(todayProvider);
    if (_draft == null && !_missing && schedule.hasValue) {
      _load(schedule.requireValue, today);
    }
    final draft = _draft;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    final history = ref.watch(historyProvider).value;
    // Ticks on what's done, counted as on the Plan tab.
    Set<int> done(DateTime day, List<Planned> items) =>
        history == null || !schedule.hasValue
        ? const {}
        : doneOnDay(
            items,
            planDay(schedule.requireValue, history, day, today: today),
          );
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        if (await _discard() && context.mounted) {
          setState(() => _changed = false);
          context.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            draft == null || draft.isNew ? 'New running plan' : 'Running plan',
          ),
          actions: [
            if (draft != null && !draft.isNew)
              IconButton(
                tooltip: 'Delete plan',
                icon: const Icon(Icons.delete_outline),
                onPressed: _delete,
              ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: draft != null && _changed && !_saving ? _save : null,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ),
          ],
        ),
        body: _missing
            ? const Center(child: Text('This plan has been deleted.'))
            : draft == null
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 840;
                  final current = draft.currentWeek;
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                inputFormatters: [CodePointLimit(100)],
                                controller: _name,
                                decoration: const InputDecoration(
                                  labelText: 'Name',
                                  hintText: 'e.g. Base build',
                                ),
                                textCapitalization:
                                    TextCapitalization.sentences,
                                onChanged: (_) =>
                                    setState(() => _changed = true),
                              ),
                              const SizedBox(height: 8),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.event),
                                title: Text(
                                  '${dayMonth(draft.startsOn)} – '
                                  '${dayMonth(addDays(draft.endsOn, -1))}',
                                ),
                                subtitle: Text(
                                  draft.started
                                      ? '${draft.weeks.length} weeks · '
                                            'started, so its start stays'
                                      : '${draft.weeks.length} weeks · '
                                            'tap to change the start',
                                ),
                                onTap: draft.started ? null : _pickStart,
                              ),
                              if (!draft.isNew && draft.started)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    'Changes apply from today. Days you\'ve '
                                    'changed by hand on Plan keep their '
                                    'changes.',
                                    style: text.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              Center(
                                child: SegmentedButton<bool>(
                                  segments: const [
                                    ButtonSegment(
                                      value: false,
                                      label: Text('Weeks'),
                                      icon: Icon(Icons.view_agenda_outlined),
                                    ),
                                    ButtonSegment(
                                      value: true,
                                      label: Text('Calendar'),
                                      icon: Icon(Icons.calendar_month),
                                    ),
                                  ],
                                  selected: {_calendar},
                                  onSelectionChanged: (s) => _setView(s.single),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_calendar)
                        Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: wide ? 1000 : 720,
                            ),
                            child: RunPlanCalendar(
                              draft: draft,
                              unit: unit,
                              today: today,
                              done: done,
                              onDay: _editDay,
                              wide: wide,
                            ),
                          ),
                        )
                      else if (wide)
                        _Grid(
                          draft: draft,
                          current: current,
                          unit: unit,
                          onDay: _editDay,
                          onWeekAction: _weekAction,
                        )
                      else
                        for (var w = 0; w < draft.weeks.length; w++)
                          _WeekCard(
                            draft: draft,
                            week: w,
                            current: w == current,
                            unit: unit,
                            onDay: _editDay,
                            onWeekAction: _weekAction,
                          ),
                      const SizedBox(height: 12),
                      // Adding weeks belongs with the weeks.
                      if (!_calendar)
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: draft.weeks.length >= 104
                                  ? null
                                  : () => _edit((d) => d.addWeek()),
                              icon: const Icon(Icons.copy_outlined),
                              label: const Text('Copy last week'),
                            ),
                            OutlinedButton.icon(
                              onPressed: draft.weeks.length >= 104
                                  ? null
                                  : () => _edit(
                                      (d) => d.addWeek(copyLast: false),
                                    ),
                              icon: const Icon(Icons.add),
                              label: const Text('Empty week'),
                            ),
                          ],
                        ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
