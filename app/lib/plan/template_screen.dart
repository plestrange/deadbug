import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers.dart';
import 'plan.dart';
import 'plan_pickers.dart';
import 'plan_providers.dart';
import 'reminders.dart';
import '../dates.dart' show dayMonth;

/// The usual week: what's planned on each weekday. Saving applies it from
/// today; days you've changed by hand keep their changes.
class TemplateScreen extends ConsumerStatefulWidget {
  const TemplateScreen({super.key});

  @override
  ConsumerState<TemplateScreen> createState() => _TemplateScreenState();
}

class _TemplateScreenState extends ConsumerState<TemplateScreen> {
  /// What's being edited; null until the plan has loaded.
  List<TemplateEntry>? _entries;

  /// The template version these entries were opened from.
  String? _base;
  var _changed = false;
  var _saving = false;

  static const _weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  void _edit(void Function(List<TemplateEntry> e) change) => setState(() {
    change(_entries!);
    _changed = true;
  });

  Future<void> _add(int weekday) async {
    final planned = await pickPlanned(context);
    if (planned == null) return;
    _edit((e) {
      // After the day's last entry, keeping weekdays together.
      final last = e.lastIndexWhere((x) => x.weekday <= weekday);
      e.insert(last + 1, TemplateEntry(weekday, planned));
    });
  }

  Future<void> _changeTarget(int index) async {
    final entry = _entries![index];
    final planned = await askTarget(
      context,
      entry.planned.kind,
      current: entry.planned,
    );
    if (planned == null) return;
    _edit((e) => e[index] = TemplateEntry(entry.weekday, planned));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final error = await ref
        .read(scheduleProvider.notifier)
        .saveTemplate(_entries!, base: _base);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    _changed = false;
    context.pop();
  }

  Future<bool> _discard() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard changes?'),
          content: const Text('Your weekly plan stays as it was.'),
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
    if (_entries == null && schedule.hasValue) {
      _entries = currentTemplate(schedule.requireValue, today);
      _base = schedule.requireValue.templateVersion;
    }
    final firstDay = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    // 0 = Monday in the template; firstDayOfWeekIndex has 0 = Sunday.
    final order = [for (var i = 0; i < 7; i++) (firstDay + 6 + i) % 7];
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    // Running plans place runs and rides from the first one's start.
    final cardioOff = schedule.value?.templateCardioOff(today) ?? false;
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
          title: const Text('Weekly plan'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: _changed && !_saving ? _save : null,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
            ),
          ],
        ),
        body: _entries == null
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 24),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8, bottom: 4),
                        child: Text(
                          'Your usual week. It fills in the days ahead from '
                          'today; days you\'ve changed by hand keep their '
                          'changes.',
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (schedule.value?.runPlans.firstOrNull
                          case final first?)
                        Padding(
                          padding: const EdgeInsets.only(right: 8, bottom: 4),
                          child: Text(
                            first.startsOn.isAfter(today)
                                ? 'From ${dayMonth(first.startsOn)}, '
                                      'your running plans place runs and rides; '
                                      'the ones here stop then.'
                                : 'Your running plans place runs and rides, so '
                                      'the ones here are off.',
                            style: text.bodyMedium?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      const _ReminderTile(),
                      for (final weekday in order) ...[
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _weekdays[weekday],
                                style: text.titleSmall,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Add to ${_weekdays[weekday]}s',
                              icon: const Icon(Icons.add),
                              onPressed: () => _add(weekday),
                            ),
                          ],
                        ),
                        if (!_entries!.any((e) => e.weekday == weekday))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Rest day',
                              style: text.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        for (final (i, e) in _entries!.indexed)
                          if (e.weekday == weekday)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: 8,
                                right: 8,
                              ),
                              child: Opacity(
                                opacity: cardioOff && !e.planned.isWorkout
                                    ? 0.55
                                    : 1,
                                child: Card(
                                  margin: EdgeInsets.zero,
                                  child: ListTile(
                                    leading: Icon(switch (e.planned.kind) {
                                      PlanKind.workout => Icons.fitness_center,
                                      PlanKind.running => Icons.directions_run,
                                      PlanKind.cycling => Icons.directions_bike,
                                    }),
                                    title: Text(e.planned.name),
                                    subtitle: switch (e.planned) {
                                      Planned(isWorkout: true, :final workout)
                                          when workout!.archived =>
                                        const Text('Archived'),
                                      Planned(isWorkout: false) => Text(
                                        e.planned.target(unit) ??
                                            'No target · tap to set one',
                                      ),
                                      _ => null,
                                    },
                                    onTap: e.planned.isWorkout
                                        ? null
                                        : () => _changeTarget(i),
                                    trailing: IconButton(
                                      tooltip: 'Remove',
                                      icon: const Icon(Icons.close),
                                      onPressed: () =>
                                          _edit((list) => list.removeAt(i)),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// The morning reminder: off, or a time. Kept on this phone.
class _ReminderTile extends ConsumerWidget {
  const _ReminderTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final time = ref.watch(reminderTimeProvider).value;
    final reminder = ref.read(reminderTimeProvider.notifier);
    Future<void> pick() async {
      final picked = await showTimePicker(
        context: context,
        initialTime: time ?? const TimeOfDay(hour: 7, minute: 0),
        helpText: 'Remind me at',
      );
      if (picked != null) await reminder.set(picked);
    }

    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('Morning reminder'),
          subtitle: Text(
            time == null
                ? 'Off'
                : "${time.format(context)}, with the day's plan",
          ),
          onTap: pick,
          trailing: Switch(
            value: time != null,
            onChanged: (on) => on ? pick() : reminder.set(null),
          ),
        ),
      ),
    );
  }
}
