/// Seconds on an exercise: a hold on its own (a plank), or with reps, a
/// hold in each rep (bird dogs held 10 s each).
library;

/// A target: "30 s hold", or with reps, "hold each rep 10 s".
String holdTarget(int seconds, {required bool withReps}) =>
    withReps ? 'hold each rep $seconds s' : '$seconds s hold';

/// What was done: "30 s", or with reps, "(10 s each)" after "3 reps".
String holdDone(int seconds, {required bool withReps}) =>
    withReps ? '($seconds s each)' : '$seconds s';

/// The seconds field's name: "Seconds", or with reps, "Hold each rep".
String holdField({required bool withReps}) =>
    withReps ? 'Hold each rep' : 'Seconds';
