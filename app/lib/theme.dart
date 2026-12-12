/// Dead Bug's look: design direction D ("calm + trends").
///
/// A warm off-white ground, white cards with soft corners, one green accent
/// and Manrope throughout. During a workout the whole screen takes a phase
/// colour so it can be read from across the room: dark means work (a hold,
/// or getting ready for one), light means a pause (rest, switching sides).
/// Those colours live in [PhaseColors], a theme extension:
///
/// ```dart
/// final phases = Theme.of(context).extension<PhaseColors>()!;
/// final background = phases.screenFor(timer.phase?.kind, timerPaused: timer.isPaused);
/// ```
library;

import 'package:flutter/material.dart';

import 'timer/workout_timer.dart' show PhaseKind;

/// The palette, for the rare widget that needs a colour the scheme lacks.
abstract final class DeadBugColors {
  /// Progress lines by what was lifted. Neighbours stay apart for
  /// colour-blind eyes.
  static const resistanceLines = {
    'dumbbell': Color(0xFF257DE0),
    'kettlebell': Color(0xFFF47230),
    'plate': Color(0xFF00B894),
    'medicine_ball': Color(0xFFF2A600),
    'weight': Color(0xFFEE7FAC),
  };
  static const resistanceLinesDark = {
    'dumbbell': Color(0xFF338CED),
    'kettlebell': Color(0xFFE76624),
    'plate': Color(0xFF00A888),
    'medicine_ball': Color(0xFFD28E05),
    'weight': Color(0xFFE24D8B),
  };

  static const seed = Color(0xFF2E7D6B);
  static const ground = Color(0xFFF5F4EF);
  static const card = Color(0xFFFFFFFF);
  static const ink = Color(0xFF1C1E1D);
  static const muted = Color(0xFF5E625F);
  static const line = Color(0xFFE3E1DA);
  static const softAccent = Color(0xFFE1EFEB);

  /// The accent for small text on [ground]: [seed] is just under 4.5:1 there.
  static const accentText = Color(0xFF24685A);

  /// The countdown panel on a light (pause) screen.
  static const restPanel = Color(0xFFDCEBE6);
  static const getReady = Color(0xFFA15C17);
  static const paused = Color(0xFF4D5652);

  /// "Not uploaded yet" text: dark enough for 4.5:1 on white and on [ground].
  static const pendingUpload = Color(0xFF8A5A12);

  /// A workout ended early, in History: at least 3:1 on white, as a graphic.
  static const endedEarly = Color(0xFFB7791F);
}

/// Workout phase colours. Dark backgrounds take [onPhase] text.
@immutable
class PhaseColors extends ThemeExtension<PhaseColors> {
  const PhaseColors({
    required this.hold,
    required this.getReady,
    required this.paused,
    required this.onPhase,
    required this.restPanel,
    required this.pendingUpload,
    required this.endedEarly,
  });

  static const light = PhaseColors(
    hold: DeadBugColors.seed,
    getReady: DeadBugColors.getReady,
    paused: DeadBugColors.paused,
    onPhase: Colors.white,
    restPanel: DeadBugColors.restPanel,
    pendingUpload: DeadBugColors.pendingUpload,
    endedEarly: DeadBugColors.endedEarly,
  );

  static const dark = PhaseColors(
    hold: Color(0xFF24685A),
    getReady: Color(0xFF8E5013),
    paused: Color(0xFF3E4542),
    onPhase: Colors.white,
    restPanel: Color(0xFF243330),
    pendingUpload: Color(0xFFE8B66B),
    endedEarly: Color(0xFFE0A84F),
  );

  final Color hold;
  final Color getReady;
  final Color paused;
  final Color onPhase;
  final Color restPanel;
  final Color pendingUpload;
  final Color endedEarly;

  /// The full-screen colour for a phase, or null for the normal light screen
  /// (no timer running, or a rest). Switching sides looks like getting ready.
  Color? screenFor(PhaseKind? kind, {bool timerPaused = false}) =>
      switch (kind) {
        PhaseKind.hold ||
        PhaseKind.getReady ||
        PhaseKind.switchSides when timerPaused => paused,
        PhaseKind.hold => hold,
        PhaseKind.getReady || PhaseKind.switchSides => getReady,
        _ => null,
      };

  @override
  PhaseColors copyWith({
    Color? hold,
    Color? getReady,
    Color? paused,
    Color? onPhase,
    Color? restPanel,
    Color? pendingUpload,
    Color? endedEarly,
  }) => PhaseColors(
    hold: hold ?? this.hold,
    getReady: getReady ?? this.getReady,
    paused: paused ?? this.paused,
    onPhase: onPhase ?? this.onPhase,
    restPanel: restPanel ?? this.restPanel,
    pendingUpload: pendingUpload ?? this.pendingUpload,
    endedEarly: endedEarly ?? this.endedEarly,
  );

  @override
  PhaseColors lerp(PhaseColors? other, double t) {
    if (other == null) return this;
    return PhaseColors(
      hold: Color.lerp(hold, other.hold, t)!,
      getReady: Color.lerp(getReady, other.getReady, t)!,
      paused: Color.lerp(paused, other.paused, t)!,
      onPhase: Color.lerp(onPhase, other.onPhase, t)!,
      restPanel: Color.lerp(restPanel, other.restPanel, t)!,
      pendingUpload: Color.lerp(pendingUpload, other.pendingUpload, t)!,
      endedEarly: Color.lerp(endedEarly, other.endedEarly, t)!,
    );
  }
}

ThemeData buildLightTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: DeadBugColors.seed).copyWith(
    primary: DeadBugColors.seed,
    onPrimary: Colors.white,
    primaryContainer: DeadBugColors.softAccent,
    onPrimaryContainer: DeadBugColors.ink,
    secondaryContainer: DeadBugColors.softAccent,
    onSecondaryContainer: DeadBugColors.ink,
    surface: DeadBugColors.ground,
    onSurface: DeadBugColors.ink,
    onSurfaceVariant: DeadBugColors.muted,
    surfaceContainerLowest: DeadBugColors.card,
    surfaceContainerLow: DeadBugColors.card,
    surfaceContainer: DeadBugColors.card,
    surfaceContainerHigh: const Color(0xFFEFEEE8),
    surfaceContainerHighest: const Color(0xFFE9E8E1),
    outline: const Color(0xFF8C908D),
    outlineVariant: DeadBugColors.line,
  );
  return _build(scheme, PhaseColors.light);
}

ThemeData buildDarkTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: DeadBugColors.seed,
        brightness: Brightness.dark,
      ).copyWith(
        surface: const Color(0xFF131514),
        surfaceContainerLowest: const Color(0xFF1B1E1C),
        surfaceContainerLow: const Color(0xFF1B1E1C),
        surfaceContainer: const Color(0xFF1F2220),
        outlineVariant: const Color(0xFF353A37),
      );
  return _build(scheme, PhaseColors.dark);
}

ThemeData _build(ColorScheme scheme, PhaseColors phases) {
  final base = ThemeData(colorScheme: scheme, fontFamily: 'Manrope');
  final t = base.textTheme;
  const tabular = [FontFeature.tabularFigures()];
  final text = t.copyWith(
    displayLarge: t.displayLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -1.5,
      fontFeatures: tabular,
    ),
    displayMedium: t.displayMedium?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -1,
      fontFeatures: tabular,
    ),
    displaySmall: t.displaySmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.8,
    ),
    headlineLarge: t.headlineLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
    ),
    headlineMedium: t.headlineMedium?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
    ),
    headlineSmall: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
    titleLarge: t.titleLarge?.copyWith(fontWeight: FontWeight.w800),
    titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
    labelLarge: t.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    labelMedium: t.labelMedium?.copyWith(fontWeight: FontWeight.w600),
  );

  final rounded16 = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );
  final buttonText = text.labelLarge?.copyWith(fontSize: 16);

  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [phases],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.headlineSmall?.copyWith(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurfaceVariant,
      selectedColor: scheme.onSurface,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: rounded16,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: rounded16,
        textStyle: buttonText,
        foregroundColor: scheme.onSurface,
        backgroundColor: scheme.surfaceContainerLowest,
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        textStyle: text.labelLarge,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 2,
      highlightElevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      extendedTextStyle: buttonText,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: scheme.secondaryContainer,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelMedium?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w600,
          color: states.contains(WidgetState.selected)
              ? scheme.onSurface
              : scheme.onSurfaceVariant,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      selectedColor: scheme.secondaryContainer,
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelStyle: text.labelLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLowest),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
      constraints: const BoxConstraints(minHeight: 48),
      hintStyle: WidgetStatePropertyAll(
        text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: scheme.outline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.outlineVariant,
      linearMinHeight: 6,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
  );
}
