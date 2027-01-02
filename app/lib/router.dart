import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'activities/activity_screen.dart';
import 'activities/add_activity_screen.dart';
import 'auth/auth.dart';
import 'auth/sign_in_screen.dart';
import 'bands/bands.dart';
import 'bands/bands_screen.dart';
import 'editor/workout_editor_screen.dart';
import 'errors/error_log_screen.dart';
import 'history/edit_past_session_screen.dart';
import 'history/history_screen.dart';
import 'history/past_session_screen.dart';
import 'loops/add_loop_screen.dart';
import 'loops/loop_screen.dart';
import 'loops/loops_screen.dart';
import 'plan/plan_screen.dart';
import 'plan/reminders.dart';
import 'plan/run_plan_screen.dart';
import 'plan/template_screen.dart';
import 'progress/exercise_progress_screen.dart';
import 'progress/progress_screen.dart';
import 'progress/rep_max_widgets.dart';
import 'screens/app_tabs.dart';
import 'screens/common.dart';
import 'screens/exercise_edit_screen.dart';
import 'screens/exercise_screen.dart';
import 'sessions/session_screen.dart';
import 'screens/exercises_screen.dart';
import 'screens/workout_screen.dart';
import 'screens/timer_settings_screen.dart';
import 'screens/workouts_screen.dart';
import 'weights/weight_settings_screen.dart';

/// Where to send someone at [location]: to sign in when signed out, and away
/// from sign-in once signed in.
///
/// Except when the sign-in was [lost] (Firebase dropped it: a security event
/// on the account, or the browser's storage cleared) during a workout: the
/// workout stays on screen. It's kept on this device, uploads wait, and the
/// screen says to sign in after. Signing out on purpose, or a browser that
/// hasn't signed in, still goes to sign-in from a workout's address.
String? signInRedirect(String location, bool signedIn, {bool lost = false}) {
  final atSignIn = location == '/sign-in';
  if (!signedIn) {
    final keepWorkout = lost && location.startsWith('/session/');
    return atSignIn || keepWorkout ? null : '/sign-in';
  }
  return atSignIn ? '/plan' : null;
}

final router = GoRouter(
  initialLocation: '/plan',
  refreshListenable: authChanges,
  redirect: (context, state) =>
      signInRedirect(state.matchedLocation, signedIn, lost: signInLost),
  routes: [
    GoRoute(
      path: '/sign-in',
      builder: (context, state) => const PageColumn(child: SignInScreen()),
    ),
    // Reached from the Workouts menu and the exercise editor.
    GoRoute(
      path: '/bands',
      builder: (context, state) => const PageColumn(child: BandsScreen()),
    ),
    GoRoute(
      path: '/errors',
      builder: (context, state) => const PageColumn(child: ErrorLogScreen()),
    ),
    GoRoute(
      path: '/session/:id',
      builder: (context, state) =>
          PageColumn(child: SessionScreen(id: state.pathParameters['id']!)),
    ),
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => _TabsScaffold(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/plan',
              builder: (context, state) => const PlanScreen(),
              routes: [
                GoRoute(
                  path: 'template',
                  builder: (context, state) => const TemplateScreen(),
                ),
                GoRoute(
                  path: 'loops',
                  builder: (context, state) => const LoopsScreen(),
                  routes: [
                    // Before ':id', which would otherwise take "new".
                    GoRoute(
                      path: 'new',
                      builder: (context, state) => const AddLoopScreen(),
                    ),
                    GoRoute(
                      path: ':id',
                      builder: (context, state) =>
                          LoopScreen(id: state.pathParameters['id']!),
                    ),
                  ],
                ),
                GoRoute(
                  path: 'running',
                  builder: (context, state) => const RunPlansScreen(),
                  routes: [
                    GoRoute(
                      path: ':id',
                      builder: (context, state) => RunPlanEditorScreen(
                        id: state.pathParameters['id']!,
                        copyOf: state.uri.queryParameters['copy'],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/workouts',
              builder: (context, state) => const WorkoutsScreen(),
              routes: [
                GoRoute(
                  path: 'new',
                  builder: (context, state) => const WorkoutEditorScreen(),
                ),
                GoRoute(
                  path: 'timers',
                  builder: (context, state) => const TimerSettingsScreen(),
                ),
                GoRoute(
                  path: 'weights',
                  builder: (context, state) => const WeightSettingsScreen(),
                ),
                // Before ':id', which would otherwise take "blocks".
                GoRoute(
                  path: 'blocks/new',
                  builder: (context, state) => const BlockEditorScreen(),
                ),
                GoRoute(
                  path: 'blocks/:blockId/edit',
                  builder: (context, state) =>
                      BlockEditorScreen(id: state.pathParameters['blockId']!),
                ),
                GoRoute(
                  path: ':id',
                  builder: (context, state) =>
                      WorkoutScreen(id: state.pathParameters['id']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) =>
                          WorkoutEditorScreen(id: state.pathParameters['id']!),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/exercises',
              builder: (context, state) => const ExercisesScreen(),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (context, state) =>
                      ExerciseScreen(id: state.pathParameters['id']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) =>
                          ExerciseEditScreen(id: state.pathParameters['id']!),
                    ),
                    GoRoute(
                      path: 'progress',
                      builder: (context, state) => ExerciseProgressScreen(
                        exerciseId: state.pathParameters['id']!,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/history',
              builder: (context, state) => const HistoryScreen(),
              routes: [
                // Before ':id', which would otherwise take "activities", and
                // ':activityId', which would take "new".
                GoRoute(
                  path: 'activities/new',
                  builder: (context, state) => const AddActivityScreen(),
                ),
                GoRoute(
                  path: 'activities/:activityId',
                  builder: (context, state) =>
                      ActivityScreen(id: state.pathParameters['activityId']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) => AddActivityScreen(
                        id: state.pathParameters['activityId']!,
                      ),
                    ),
                  ],
                ),
                GoRoute(
                  path: ':id',
                  builder: (context, state) =>
                      PastSessionScreen(id: state.pathParameters['id']!),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) => EditPastSessionScreen(
                        id: state.pathParameters['id']!,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/progress',
              builder: (context, state) => const ProgressScreen(),
              routes: [
                GoRoute(
                  path: 'rep-maxes',
                  builder: (context, state) => const RepMaxesScreen(),
                ),
                GoRoute(
                  path: ':id',
                  builder: (context, state) => ExerciseProgressScreen(
                    exerciseId: state.pathParameters['id']!,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  ],
);

/// Bottom tabs: Plan, Workouts, Exercises, History and Progress.
class _TabsScaffold extends ConsumerWidget {
  const _TabsScaffold({required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep the morning reminder's days up to date while the app is open.
    ref.watch(reminderSyncProvider);
    // Load your bands early, so a workout has them without signal.
    ref.listen(bandsProvider, (_, _) {});
    return _tabsScaffold();
  }

  Widget _tabsScaffold() => KeyboardOnlyWhileTyping(
    child: AppTabs(
      current: shell.currentIndex,
      onTab: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
      child: shell,
    ),
  );
}
