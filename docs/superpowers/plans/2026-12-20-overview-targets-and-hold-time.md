# Targets in the Overview, and changing a hold: plan

**Spec:** `docs/superpowers/specs/2026-12-20-overview-targets-and-hold-time-design.md`

App only (Flutter, `app/`). Test first; `flutter analyze` and `flutter test` clean at the end.

## Constraints

- Changes apply to today's session only, never the saved workout.
- The Overview, the Next block list and the exercise screen take their load from the same function.

## 1. What an exercise starts at

- [x] `flow.dart`: split `Values prefill(WorkoutStep)` into `Values prefillFor(SessionExercise)`. With reps, a hold carries on from the last set; a timed hold still starts at its target.
- [x] `session_screen.dart`: `Values _startingValues(Session, SessionExercise, Bands)`, the prefill in your unit and with the lightest band if none. `_currentValues` uses it.
- [x] `flow_test.dart`: a per-rep hold carries on; a timed hold cut short doesn't.

## 2. The target line

- [x] `rest_panels.dart`: `String _targetLine(SessionExercise, Values, Bands)`, used by `_NextBlock` and `_Overview`.
- [x] `_Overview` takes `String Function(SessionExercise) targetOf`; skipped and swapped-out exercises show none.
- [x] `session_screen_test.dart`: target weight, last time's weight, weight used today, unlogged change, band, skipped.

## 3. The hold control

- [x] `_StepView` takes `ValueChanged<int> onHoldTime`, which sets `targetDurationS` (at least 1) and saves.
- [x] Shown before Start, in rests, in a block rest, while switching sides, and in a paused count-in; not while holding.
- [x] Tests: each state, saved to the session, used by the timer, minimum of 1, clearing ignored.

## Review focus

- The rest runs out while the number is being typed: the new time still applies to the next hold that starts.
- Changing between the sides of a hold: the logged side keeps its time.
