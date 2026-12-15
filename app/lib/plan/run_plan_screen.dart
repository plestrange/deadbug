/// Running plans: the list, and the editor, where each week is laid out on
/// its own (a grid on wide screens, a card per week on the phone), or the
/// whole plan as a month calendar.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../history/history.dart' show historyProvider;
import '../providers.dart';
import '../screens/common.dart';
import '../sessions/session.dart' show newId;
import 'plan.dart';
import 'plan_pickers.dart';
import 'plan_providers.dart';
import 'run_plan.dart';
import 'run_plan_calendar.dart';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// e.g. "7 Dec"
String dayMonth(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// e.g. "7–13 Dec", "28 Dec – 3 Jan"
String weekRange(DateTime first) {
  final last = addDays(first, 6);
  return first.month == last.month
      ? '${first.day}–${dayMonth(last)}'
      : '${dayMonth(first)} – ${dayMonth(last)}';
}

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
                                inputFormatters: [
                                  LengthLimitingTextInputFormatter(100),
                                ],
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

/// The menu on a week: insert one before it, clear it, take it off.
class _WeekMenu extends StatelessWidget {
  const _WeekMenu({
    required this.draft,
    required this.week,
    required this.onWeekAction,
  });

  final RunPlanDraft draft;
  final int week;
  final void Function(int week, String action) onWeekAction;

  @override
  Widget build(BuildContext context) {
    final past = draft.weekPast(week);
    if (past) return const SizedBox(width: 40);
    return PopupMenuButton<String>(
      tooltip: 'Week ${week + 1}',
      onSelected: (a) => onWeekAction(week, a),
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: 'insert',
          child: Text('Insert a week before'),
        ),
        const PopupMenuItem(value: 'clear', child: Text('Clear week')),
        if (!draft.weekStarted(week) && draft.weeks.length > 1)
          const PopupMenuItem(value: 'remove', child: Text('Remove week')),
      ],
    );
  }
}

/// What's on a day, e.g. "Run 30 min · Ride 45 min".
String dayText(List<Planned> items, String unit) =>
    items.map((p) => [p.name, ?p.target(unit)].join(' ')).join(' · ');

/// On the phone: a week as a card, a row per day.
class _WeekCard extends StatelessWidget {
  const _WeekCard({
    required this.draft,
    required this.week,
    required this.current,
    required this.unit,
    required this.onDay,
    required this.onWeekAction,
  });

  final RunPlanDraft draft;
  final int week;
  final bool current;
  final String unit;
  final void Function(int week, int weekday) onDay;
  final void Function(int week, String action) onWeekAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final past = draft.weekPast(week);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      shape: current
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: scheme.primary, width: 1.5),
            )
          : null,
      child: Opacity(
        opacity: past ? 0.6 : 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: 'Week ${week + 1}',
                            style: text.titleMedium,
                          ),
                          TextSpan(
                            text:
                                '  ${weekRange(draft.weekStart(week))}'
                                '${current ? ' · this week' : ''}',
                            style: text.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (weekTotals(draft.weeks[week], unit) case final totals
                      when totals.isNotEmpty)
                    Text(
                      totals.join(' · '),
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  _WeekMenu(
                    draft: draft,
                    week: week,
                    onWeekAction: onWeekAction,
                  ),
                ],
              ),
              for (var d = 0; d < 7; d++)
                _DayRow(
                  label: _days[d],
                  items: draft.weeks[week][d],
                  unit: unit,
                  locked: draft.locked(week, d),
                  onTap: () => onDay(week, d),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.label,
    required this.items,
    required this.unit,
    required this.locked,
    required this.onTap,
  });

  final String label;
  final List<Planned> items;
  final String unit;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final row = InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: locked ? null : onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                child: Text(
                  label,
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (items.isEmpty)
                Expanded(
                  child: Text(
                    locked ? '' : '—',
                    style: text.bodyMedium?.copyWith(color: scheme.outline),
                  ),
                )
              else
                Expanded(
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 2,
                    children: [
                      for (final p in items)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(kindIcon(p.kind), size: 18),
                            const SizedBox(width: 4),
                            Text(
                              p.target(unit) ?? p.name,
                              style: text.bodyLarge,
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    // Days already past stay as they were.
    return Opacity(opacity: locked ? 0.55 : 1, child: row);
  }
}

/// On wide screens: the whole plan as a grid, a row per week.
class _Grid extends StatelessWidget {
  const _Grid({
    required this.draft,
    required this.current,
    required this.unit,
    required this.onDay,
    required this.onWeekAction,
  });

  final RunPlanDraft draft;
  final int? current;
  final String unit;
  final void Function(int week, int weekday) onDay;
  final void Function(int week, String action) onWeekAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final line = BorderSide(color: scheme.outlineVariant);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Table(
        columnWidths: const {0: FixedColumnWidth(150)},
        defaultVerticalAlignment: TableCellVerticalAlignment.top,
        border: TableBorder(horizontalInside: line, bottom: line, top: line),
        children: [
          TableRow(
            children: [
              const SizedBox(),
              for (final d in _days)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    d,
                    textAlign: TextAlign.center,
                    style: text.labelLarge,
                  ),
                ),
            ],
          ),
          for (var w = 0; w < draft.weeks.length; w++)
            TableRow(
              decoration: w == current
                  ? BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.35),
                    )
                  : null,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Week ${w + 1}', style: text.titleSmall),
                            Text(
                              weekRange(draft.weekStart(w)),
                              style: text.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            if (weekTotals(draft.weeks[w], unit)
                                case final totals when totals.isNotEmpty)
                              Text(
                                totals.join(' · '),
                                style: text.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                          ],
                        ),
                      ),
                      _WeekMenu(
                        draft: draft,
                        week: w,
                        onWeekAction: onWeekAction,
                      ),
                    ],
                  ),
                ),
                for (var d = 0; d < 7; d++)
                  _GridCell(
                    items: draft.weeks[w][d],
                    unit: unit,
                    locked: draft.locked(w, d),
                    onTap: () => onDay(w, d),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _GridCell extends StatelessWidget {
  const _GridCell({
    required this.items,
    required this.unit,
    required this.locked,
    required this.onTap,
  });

  final List<Planned> items;
  final String unit;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: locked ? 0.55 : 1,
      child: InkWell(
        onTap: locked ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Column(
              children: [
                for (final p in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(kindIcon(p.kind), size: 16),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            p.target(unit) ?? p.name,
                            style: text.bodyMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (items.isEmpty && !locked)
                  Icon(Icons.add, size: 18, color: scheme.outlineVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A day's runs and rides: change targets, take some off, add more.
class _DaySheet extends ConsumerStatefulWidget {
  const _DaySheet({required this.title, required this.items});

  final String title;
  final List<Planned> items;

  @override
  ConsumerState<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends ConsumerState<_DaySheet> {
  late final _items = [...widget.items];

  Future<void> _add(PlanKind kind) async {
    final planned = await askTarget(context, kind);
    if (planned != null) setState(() => _items.add(planned));
  }

  Future<void> _change(int i) async {
    final planned = await askTarget(
      context,
      _items[i].kind,
      current: _items[i],
    );
    if (planned != null) setState(() => _items[i] = planned);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: text.titleMedium),
            const SizedBox(height: 8),
            if (_items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Nothing planned.'),
              ),
            for (final (i, p) in _items.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(kindIcon(p.kind)),
                title: Text(p.name),
                subtitle: Text(p.target(unit) ?? 'No target · tap to set one'),
                onTap: () => _change(i),
                trailing: IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _items.removeAt(i)),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => _add(PlanKind.running),
                  icon: const Icon(Icons.directions_run),
                  label: const Text('Add run'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => _add(PlanKind.cycling),
                  icon: const Icon(Icons.directions_bike),
                  label: const Text('Add ride'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _items),
                  child: const Text('Done'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
