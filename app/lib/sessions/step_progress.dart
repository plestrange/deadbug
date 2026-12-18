// How far through the workout: the boundary banner, block progress, round dots and the hold ring.
part of 'session_screen.dart';

/// A round or block ended with no rest: a brief notice above the exercise.
class _BoundaryBanner extends StatelessWidget {
  const _BoundaryBanner(this.boundary);

  final Boundary boundary;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primary,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Row(
          children: [
            Icon(
              boundary.isBlock ? Icons.flag_rounded : Icons.replay_rounded,
              color: scheme.onPrimary,
              size: 28,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    boundary.doneLabel,
                    style: text.titleLarge?.copyWith(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    boundary.isBlock
                        ? boundary.nextLabel
                        : '${boundary.roundWord} ${boundary.next.round} of '
                              '${boundary.next.block.rounds}',
                    style: text.titleSmall?.copyWith(color: scheme.onPrimary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The workout's progress, one segment per block, each as wide as its share
/// of the steps. The current block is full strength (its track tinted, so it
/// shows even before anything in it is done), the others muted. When a block
/// is finished its segment swells with a check, then settles.
class _BlockProgress extends StatefulWidget {
  const _BlockProgress({
    required this.steps,
    required this.current,
    required this.color,
    required this.backgroundColor,
    required this.checkColor,
  });

  final List<WorkoutStep> steps;
  final SessionBlock current;
  final Color color;
  final Color backgroundColor;
  final Color checkColor;

  @override
  State<_BlockProgress> createState() => _BlockProgressState();
}

class _BlockProgressState extends State<_BlockProgress>
    with SingleTickerProviderStateMixin {
  static const _height = 14.0;
  static const _swell = 24.0;

  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// Which blocks were finished last time we looked, and which one is
  /// celebrating now.
  Set<SessionBlock> _finished = {};
  SessionBlock? _celebrating;

  // Steps run block by block, so consecutive runs are the blocks.
  List<List<WorkoutStep>> get _segments {
    final segments = <List<WorkoutStep>>[];
    for (final step in widget.steps) {
      if (segments.isEmpty ||
          !identical(segments.last.first.block, step.block)) {
        segments.add([]);
      }
      segments.last.add(step);
    }
    return segments;
  }

  Set<SessionBlock> _finishedNow() => {
    for (final segment in _segments)
      if (segment.every((s) => s.isDone)) segment.first.block,
  };

  @override
  void initState() {
    super.initState();
    _finished = _finishedNow();
  }

  @override
  void didUpdateWidget(_BlockProgress old) {
    super.didUpdateWidget(old);
    // The steps are the session's own, changed in place, so compare against
    // what we saw last time rather than the old widget.
    final now = _finishedNow();
    final newly = now.difference(_finished);
    _finished = now;
    if (newly.isNotEmpty) {
      _celebrating = newly.last;
      _pulse.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final segments = _segments;
    if (segments.isEmpty) segments.add([]);
    final current = widget.current;
    final color = widget.color;
    final tinted = Color.alphaBlend(
      color.withValues(alpha: 0.22),
      widget.backgroundColor,
    );
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        // Up quickly, hold, then back down.
        final t = _pulse.value;
        final swell = !_pulse.isAnimating
            ? 0.0
            : t < 0.2
            ? Curves.easeOut.transform(t / 0.2)
            : t < 0.65
            ? 1.0
            : 1 - Curves.easeIn.transform((t - 0.65) / 0.35);
        return SizedBox(
          height: _height,
          child: Row(
            children: [
              for (final (i, segment) in segments.indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  flex: segment.isEmpty ? 1 : segment.length,
                  child: Builder(
                    builder: (context) {
                      final block = segment.firstOrNull?.block;
                      final isCurrent =
                          block != null && identical(block, current);
                      final celebrating =
                          block != null &&
                          identical(block, _celebrating) &&
                          swell > 0;
                      final h = celebrating
                          ? _height + (_swell - _height) * swell
                          : _height;
                      final bar = LinearProgressIndicator(
                        value: segment.isEmpty
                            ? 0
                            : segment.where((s) => s.isDone).length /
                                  segment.length,
                        minHeight: h,
                        borderRadius: BorderRadius.circular(h / 2),
                        color: isCurrent || celebrating
                            ? color
                            : color.withValues(alpha: 0.45),
                        backgroundColor: isCurrent
                            ? tinted
                            : widget.backgroundColor,
                      );
                      if (!celebrating) return bar;
                      // Grows past the row's height without moving anything.
                      return OverflowBox(
                        maxHeight: _swell,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            bar,
                            Opacity(
                              opacity: swell,
                              child: Icon(
                                Icons.check_rounded,
                                size: 20,
                                color: widget.checkColor,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// A rounded label: the side to work, or a hold's length.
class _Pill extends StatelessWidget {
  const _Pill(this.label, {required this.dark, this.strong = false});

  final String label;
  final bool dark;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final (Color bg, Color fg, Color? border) = switch ((dark, strong)) {
      (true, true) => (Colors.white, DeadBugColors.ink, null),
      (true, false) => (
        Colors.transparent,
        Colors.white,
        Colors.white.withValues(alpha: 0.6),
      ),
      (false, true) => (scheme.secondaryContainer, scheme.onSurface, null),
      (false, false) => (
        scheme.surfaceContainerLowest,
        scheme.onSurface,
        scheme.outlineVariant,
      ),
    };
    // A strong pill (which side to work) is big enough to read at a glance.
    return Container(
      height: strong ? 52 : 36,
      padding: EdgeInsets.symmetric(horizontal: strong ? 20 : 14),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(strong ? 26 : 18),
        border: border == null ? null : Border.all(color: border, width: 1.5),
      ),
      child: Text(
        label,
        style: (strong ? text.headlineSmall : text.titleSmall)?.copyWith(
          color: fg,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// One dot per round: done, the one coming up (ringed), and still to come.
class _RoundDots extends StatelessWidget {
  const _RoundDots({required this.rounds, required this.next});

  final int rounds;
  final int next;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 5,
      runSpacing: 4,
      children: [
        for (var r = 1; r <= rounds; r++)
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: r < next ? scheme.primary : scheme.surfaceContainerLowest,
              border: Border.all(
                color: r <= next ? scheme.primary : scheme.outlineVariant,
                width: r == next ? 3 : 1.5,
              ),
            ),
          ),
      ],
    );
  }
}

/// A running hold: a ring that empties as the time runs down.
class _HoldRing extends StatelessWidget {
  const _HoldRing({
    required this.timer,
    required this.phase,
    required this.color,
  });

  final WorkoutTimer timer;
  final Phase phase;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final left = timer.remaining;
    final fraction = phase.totalS == 0
        ? 0.0
        : (left.inMilliseconds / (phase.totalS * 1000)).clamp(0.0, 1.0);
    return Semantics(
      label: '${left.inSeconds} seconds left of ${phase.totalS}',
      child: SizedBox.square(
        dimension: 240,
        child: CustomPaint(
          painter: _RingPainter(fraction, color),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _clock(left),
                  style: text.displayLarge?.copyWith(
                    fontSize: 80,
                    height: 1,
                    color: color,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  timer.isPaused
                      ? 'left · timer stopped'
                      : 'of ${_clock(Duration(seconds: phase.totalS))}',
                  style: text.titleSmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction, this.color);

  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 14.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      rect,
      0,
      2 * pi,
      false,
      Paint()
        ..color = color.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    canvas.drawArc(
      rect,
      -pi / 2,
      2 * pi * fraction,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color;
}
