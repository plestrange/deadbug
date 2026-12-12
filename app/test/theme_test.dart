import 'package:deadbug/theme.dart';
import 'package:deadbug/timer/workout_timer.dart' show PhaseKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  for (final (name, theme) in [
    ('light', buildLightTheme()),
    ('dark', buildDarkTheme()),
  ]) {
    group('$name theme', () {
      final scheme = theme.colorScheme;
      final phases = theme.extension<PhaseColors>()!;

      test('uses Manrope', () {
        expect(theme.textTheme.bodyLarge?.fontFamily, 'Manrope');
      });

      test('body and secondary text are readable', () {
        expect(contrast(scheme.onSurface, scheme.surface), greaterThan(4.5));
        expect(
          contrast(scheme.onSurfaceVariant, scheme.surface),
          greaterThan(4.5),
        );
        expect(contrast(scheme.onPrimary, scheme.primary), greaterThan(4.5));
      });

      test('phase screens are readable from a distance', () {
        for (final c in [phases.hold, phases.getReady, phases.paused]) {
          expect(contrast(phases.onPhase, c), greaterThan(4.5));
        }
        expect(
          contrast(phases.pendingUpload, scheme.surface),
          greaterThan(4.5),
        );
      });
    });
  }

  test('a phase picks its screen colour', () {
    const p = PhaseColors.light;
    expect(p.screenFor(PhaseKind.hold), p.hold);
    expect(p.screenFor(PhaseKind.getReady), p.getReady);
    expect(p.screenFor(PhaseKind.hold, timerPaused: true), p.paused);
    expect(p.screenFor(PhaseKind.rest), isNull);
    // Switching sides looks like getting ready.
    expect(p.screenFor(PhaseKind.switchSides), p.getReady);
    expect(p.screenFor(PhaseKind.switchSides, timerPaused: true), p.paused);
    expect(p.screenFor(null), isNull);
  });
}
