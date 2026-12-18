// One entry in History: a workout or an activity, with its date badge and upload mark.
part of 'history_screen.dart';

/// A run or ride: big distance, time and pace beside the date.
class _ActivityTile extends ConsumerWidget {
  const _ActivityTile(this.activity);

  final ActivitySummary activity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final unit = ref.watch(distanceUnitProvider).value ?? 'km';
    final a = activity;
    final local = a.startedAt.toLocal();
    final speed = rate(a.sport, a.durationS, a.distanceM, unit);
    Widget stat(String value, String label) => Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: text.titleMedium?.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            label,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.go('/history/activities/${a.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                _DateBadge(
                  local,
                  icon: a.running
                      ? Icons.directions_run
                      : Icons.directions_bike,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.name, style: text.titleMedium),
                      const SizedBox(height: 4),
                      Wrap(
                        children: [
                          stat(
                            a.distanceM == null
                                ? '–'
                                : formatDistance(a.distanceM!, unit),
                            'Distance',
                          ),
                          stat(formatDuration(a.durationS), 'Time'),
                          stat(speed.value, speed.label),
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The day, filled in soft green, with the sport in a badge: no ring, since
/// there's no plan to finish.
class _DateBadge extends StatelessWidget {
  const _DateBadge(this.local, {required this.icon});

  final DateTime local;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 52,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _SessionTile._weekdays[local.weekday - 1].toUpperCase(),
                    style: text.labelSmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                      fontSize: 10,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    '${local.day}',
                    style: text.titleMedium?.copyWith(
                      height: 1.1,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: -4,
            bottom: -4,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 2),
              ),
              child: Icon(icon, size: 13, color: scheme.onPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Why a session isn't on the server yet: an icon and a word, with more in a
/// tooltip.
class _UploadMark extends StatelessWidget {
  const _UploadMark({
    required this.icon,
    required this.label,
    required this.color,
    required this.tooltip,
  });

  final IconData icon;
  final String label;
  final Color color;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    triggerMode: TooltipTriggerMode.tap,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: color),
        ),
      ],
    ),
  );
}

class _SessionTile extends StatelessWidget {
  const _SessionTile(this.session);

  final SessionSummary session;

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final pending =
        Theme.of(context).extension<PhaseColors>()?.pendingUpload ??
        DeadBugColors.pendingUpload;
    final early =
        Theme.of(context).extension<PhaseColors>()?.endedEarly ??
        DeadBugColors.endedEarly;
    final local = session.startedAt.toLocal();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.go('/history/${session.id}'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Row(
                children: [
                  Semantics(
                    label: session.finishedAll
                        ? 'Finished'
                        : '${(session.fractionDone * 100).floor()}% done',
                    child: SizedBox.square(
                      dimension: 52,
                      child: CustomPaint(
                        painter: RingPainter(
                          session.fractionDone,
                          color: session.finishedAll ? scheme.primary : early,
                          track: scheme.outlineVariant,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              _weekdays[local.weekday - 1].toUpperCase(),
                              style: text.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                                fontSize: 10,
                                height: 1.1,
                              ),
                            ),
                            Text(
                              '${local.day}',
                              style: text.titleMedium?.copyWith(height: 1.1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(session.name, style: text.titleMedium),
                        Text(
                          session.detailLabel,
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (session.refused case final refusal?)
                    _UploadMark(
                      icon: Icons.cloud_off_outlined,
                      label: 'Not saved',
                      color: scheme.error,
                      tooltip: refusal.explanation,
                    )
                  else if (session.pendingUpload)
                    _UploadMark(
                      icon: Icons.cloud_upload_outlined,
                      label: 'Not uploaded',
                      color: pending,
                      tooltip: 'Not uploaded yet',
                    ),
                  Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A calendar dot: solid for a finished workout, filled like a pie for one
/// ended early.
class _PiePainter extends CustomPainter {
  _PiePainter(this.fraction, this.color);

  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final fill = Paint()..color = color;
    if (fraction >= 1) {
      canvas.drawCircle(rect.center, size.width / 2, fill);
      return;
    }
    canvas.drawCircle(
      rect.center,
      size.width / 2 - 0.6,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawArc(rect, -pi / 2, 2 * pi * fraction, true, fill);
  }

  @override
  bool shouldRepaint(_PiePainter old) =>
      old.fraction != fraction || old.color != color;
}
